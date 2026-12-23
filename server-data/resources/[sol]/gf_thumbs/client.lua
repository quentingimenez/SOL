-- =============================================================================
--  gf_thumbs - CLIENT
--
--  1) API pour les autres ressources :
--       exports.gf_thumbs:Get(kind, ids) -> { [id] = url de l'image }
--     (bloquant, à appeler dans un thread ; résultat mis en cache)
--     Photo présente au démarrage de la ressource : fichier téléchargé avec elle
--     (cache du jeu, une seule fois), url https://cfx-nui-gf_thumbs/... sans
--     aller-retour serveur. Photo prise depuis : data URL demandée au serveur.
--
--  2) Studio photo : pose l'objet au milieu
--     d'une boîte verte, cadre la caméra selon la taille du modèle, la page
--     NUI capture l'image du jeu, détoure le vert et recadre, puis la photo
--     est envoyée au serveur. Lancé :
--       - automatiquement quand un admin arrive au lobby : photos manquantes des
--         familles « auto » (aucune action à faire après l'ajout d'un modèle) ;
--       - à la main : /thumbs <famille> [id] (refaire une photo).
-- =============================================================================

-- ---------------------------------------------------------------- API (cache)
local cache = {}     -- [kind] = { [id] = dataURL | false }
local pending = {}   -- [reqId] = promise
local nextReq = 0
local requestBusy = false
local activeKind, updated

RegisterNetEvent('gf_thumbs:data', function(reqId, kind, result)
    local p = pending[reqId]
    pending[reqId] = nil
    if type(result) ~= 'table' then result = {} end
    if p then p:resolve({ kind = kind, result = result }) end
end)

-- Photos refaites pendant la session : la copie locale est périmée.
local refaites = {}

RegisterNetEvent('gf_thumbs:updated', function(kind, id)
    if cache[kind] then cache[kind][id] = nil end
    -- Une réponse déjà en route ne doit pas repeupler le cache avec l'ancienne photo.
    if activeKind == kind then updated[id] = true end
    refaites[kind] = refaites[kind] or {}
    refaites[kind][id] = true
end)

-- Fichier livré avec la ressource (files { 'thumbs/**/*.png' }) : affiché
-- directement depuis le cache du jeu.
local LOCAL_URL = 'https://cfx-nui-' .. GetCurrentResourceName() .. '/%s/%s/%s.png'
local function urlLocale(kind, id, index)
    -- Liste publiée par le serveur (index.lua) : aucune lecture de fichier.
    local livree = ThumbsIndex.livree(index, kind, id)
    if livree == false then return nil end
    if livree == nil then
        local chemin = ('%s/%s/%s.png'):format(Config.Folder, kind, id)
        if not ThumbsIndex.pngValide(LoadResourceFile(GetCurrentResourceName(), chemin)) then return nil end
    end
    return LOCAL_URL:format(Config.Folder, kind, id)
end

-- Une lecture du state bag désérialise la liste entière. La lire au premier
-- défaut du cache seulement et la libérer avant toute attente réseau.
local function chercher(kind, ids, photos, out, cacheSeul)
    local index, indexLu, demandes
    local recentes = refaites[kind]
    local missing = {}
    for _, id in ipairs(ids) do
        local v = photos[id]
        if v == nil and not (demandes and demandes[id]) then
            if not cacheSeul and not (recentes and recentes[id]) and type(id) == 'string' and id:match('^[%w_]+$') then
                if not indexLu then
                    index = GlobalState.gf_thumbs_fichiers
                    indexLu = true
                end
                v = urlLocale(kind, id, index)
            end
            if v then
                photos[id] = v
            else
                demandes = demandes or {}
                demandes[id] = true
                missing[#missing + 1] = id
            end
        end
        if v then out[id] = v end
    end
    return missing
end

local function get(kind, ids)
    if type(kind) ~= 'string' or type(ids) ~= 'table' then return {}, false end
    local debut = GetGameTimer()
    cache[kind] = cache[kind] or {}
    local photos, out = cache[kind], {}
    local missing = chercher(kind, ids, photos, out)
    if #missing > 0 and requestBusy then
        repeat Wait(50) until not requestBusy
        -- Une photo locale a pu changer aussi. Relire le cache de tout le
        -- menu, sans consulter l’index ni les fichiers une seconde fois.
        out = {}
        missing = chercher(kind, ids, photos, out, true)
    end
    if #missing == 0 then return out, true end
    local complete = true
    requestBusy = true
    -- Des petits lots évitent les délais dépassés pour les catalogues volumineux.
    for start = 1, #missing, 8 do
        local batch = {}
        for i = start, math.min(start + 7, #missing) do batch[#batch + 1] = missing[i] end
        -- Le serveur limite les requêtes ; sérialiser aussi les différents menus.
        Wait(300)
        nextReq = nextReq + 1
        local p = promise.new()
        pending[nextReq] = p
        activeKind, updated = kind, {}
        TriggerServerEvent('gf_thumbs:request', nextReq, kind, batch)
        local reqId = nextReq
        SetTimeout(30000, function()
            if pending[reqId] then pending[reqId] = nil p:resolve({ timeout = true }) end
        end)
        local reply = Citizen.Await(p)
        if reply.timeout then
            complete = false
        else
            local res = reply.result or {}
            for _, id in ipairs(batch) do
                if updated[id] then
                    complete = false
                else
                    photos[id] = res[id] or false
                    if res[id] then out[id] = res[id] end
                end
            end
        end
        activeKind, updated = nil, nil
    end
    requestBusy = false
    -- Une photo locale ou obtenue dans un lot précédent peut aussi avoir
    -- changé pendant l'attente de la dernière réponse.
    for _, id in ipairs(ids) do
        if photos[id] == nil then
            out[id], complete = nil, false
        end
    end
    -- Repère de lenteur (journal client) : photos demandées au serveur.
    local duree = GetGameTimer() - debut
    if duree > 500 then
        print(('[gf_thumbs] %s : %d photos demandées au serveur en %d ms'):format(kind, #missing, duree))
    end
    return out, complete
end
exports('Get', get)

-- ---------------------------------------------------------------- Studio
local capturing = false

-- Protection contre les modèles cassés : un marqueur est posé avant chaque photo
-- et retiré après. S'il est encore là au démarrage, ce modèle a fait planter le
-- jeu : il est mis de côté (plus de photo automatique) et signalé au serveur.
-- La mise de côté vaut pour une version du modèle (fournie par la liste, ex. taille
-- du .yft) : si le fichier change, la photo est retentée toute seule.
local crashMarker = CrashMarker.new('gf_thumbs:inflight', 'gf_thumbs:badv:', { get = GetResourceKvpString, set = SetResourceKvp, del = DeleteResourceKvp })
local function isBad(kind, id, version)
    return crashMarker:isBad(('%s/%s'):format(kind, id), version)
end
local ref = crashMarker:recover()
if ref then
    print(('^1[gf_thumbs] %s a fait planter le jeu pendant sa photo : ignoré tant que le modèle ne change pas^0'):format(ref))
    TriggerServerEvent('gf_thumbs:broken', ref)
end
local captureWaiter = nil -- promesse de la photo en cours
local captureId = 0

-- Réponse de la page NUI après capture (enregistré une seule fois)
RegisterNUICallback('captured', function(data, cb)
    cb({})
    local p = captureWaiter
    if not p or type(data) ~= 'table' or data.requestId ~= captureId then return end
    captureWaiter = nil
    p:resolve(data)
end)

local function waitLoaded(check, ms)
    local t = GetGameTimer() + (ms or 10000)
    while not check() and GetGameTimer() < t do Wait(0) end
    return check()
end

-- Comment poser chaque type d'objet. spawn(id, pos) -> entité ; view = côté de la caméra.
local Subjects = {
    vehicle = {
        spawn = function(id, pos)
            local hash = joaat(id)
            if not IsModelInCdimage(hash) then return nil end
            RequestModel(hash)
            if not waitLoaded(function() return HasModelLoaded(hash) end) then
                SetModelAsNoLongerNeeded(hash)
                return nil
            end
            local veh = CreateVehicle(hash, pos.x, pos.y, pos.z, 0.0, false, false)
            SetModelAsNoLongerNeeded(hash)
            if veh == 0 then return nil end
            SetVehicleDirtLevel(veh, 0.0)
            SetVehicleLights(veh, 2)
            -- Custom du véhicule de base, si gf_vehicles en a une pour ce modèle
            if GetResourceState('gf_vehicles') == 'started' then exports.gf_vehicles:ApplyCustom(veh) end
            return veh
        end,
        -- trois quarts avant gauche, légèrement au-dessus
        view = vector3(-0.85, 1.0, 0.32),
    },
    weapon = {
        spawn = function(id, pos)
            local hash = joaat(id)
            if not IsWeaponValid(hash) then return nil end
            RequestWeaponAsset(hash, 31, 0)
            if not waitLoaded(function() return HasWeaponAssetLoaded(hash) end) then
                RemoveWeaponAsset(hash)
                return nil
            end
            local obj = CreateWeaponObject(hash, 0, pos.x, pos.y, pos.z, true, 1.0, 0)
            if obj == 0 then
                RemoveWeaponAsset(hash)
                return nil
            end
            return obj
        end,
        -- Sans libération, chaque arme photographiée reste en mémoire de streaming :
        -- une série de photos sature le streaming (sol et textures de la carte disparaissent).
        release = function(id) RemoveWeaponAsset(joaat(id)) end,
        view = 'side', -- de profil, perpendiculaire à l'axe le plus long
    },
}

-- Boîte verte autour du studio (DrawPoly : couleur unie, non éclairée)
local function drawBox(c, s)
    local k = Config.KeyColor
    local p = {
        vector3(c.x - s, c.y - s, c.z - s), vector3(c.x + s, c.y - s, c.z - s),
        vector3(c.x + s, c.y + s, c.z - s), vector3(c.x - s, c.y + s, c.z - s),
        vector3(c.x - s, c.y - s, c.z + s), vector3(c.x + s, c.y - s, c.z + s),
        vector3(c.x + s, c.y + s, c.z + s), vector3(c.x - s, c.y + s, c.z + s),
    }
    local faces = { {1, 2, 3, 4}, {5, 6, 7, 8}, {1, 2, 6, 5}, {2, 3, 7, 6}, {3, 4, 8, 7}, {4, 1, 5, 8} }
    for _, f in ipairs(faces) do
        local a, b, cc, d = p[f[1]], p[f[2]], p[f[3]], p[f[4]]
        -- les deux sens pour être visible de l'intérieur quel que soit le tri des faces
        local function tri(u, v, w)
            DrawPoly(u.x, u.y, u.z, v.x, v.y, v.z, w.x, w.y, w.z, k.r, k.g, k.b, 255)
        end
        tri(a, b, cc) tri(a, cc, d) tri(cc, b, a) tri(d, cc, a)
    end
end

-- Place la caméra pour que tout l'objet tienne dans l'image
local function frame(cam, ent, view)
    local minV, maxV = GetModelDimensions(GetEntityModel(ent))
    local size = maxV - minV
    local centerLocal = (minV + maxV) / 2
    local center = GetOffsetFromEntityInWorldCoords(ent, centerLocal.x, centerLocal.y, centerLocal.z)
    local dir
    if view == 'side' then
        -- regarder le long de l'axe horizontal le plus fin
        dir = size.x >= size.y and vector3(0.0, -1.0, 0.04) or vector3(-1.0, 0.0, 0.04)
    else
        dir = view
    end
    local len = math.sqrt(dir.x * dir.x + dir.y * dir.y + dir.z * dir.z)
    dir = dir / len
    local radius = math.sqrt(size.x * size.x + size.y * size.y + size.z * size.z) / 2
    local dist = radius / math.sin(math.rad(Config.Fov / 2)) * 0.92
    local camPos = center + dir * dist
    SetCamCoord(cam, camPos.x, camPos.y, camPos.z)
    PointCamAtCoord(cam, center.x, center.y, center.z)
    return center, radius, camPos
end

-- Éclairage du studio : une lumière principale côté caméra, une seconde au-dessus
-- et en arrière de l'objet pour détacher les armes sombres du fond.
local function lightStudio(center, camPos, radius)
    DrawLightWithRange(camPos.x, camPos.y, camPos.z + 1.0, 255, 255, 255, radius * 6.0, 3.0)
    local back = center + (center - camPos) * 0.6
    DrawLightWithRange(back.x, back.y, back.z + radius * 2.0, 255, 255, 255, radius * 6.0, 1.5)
end

-- plate : prend d'abord le décor seul (arme cachée) ; la page de capture isole
-- ensuite l'arme par différence quand le fond vert du studio n'est pas affiché.
local function shoot(kind, id, version, automatic, plate)
    local def = Config.Kinds[kind]
    local subject = Subjects[def.subject]
    local s = Config.Studio
    local pos = vector3(s.x, s.y, s.z)
    crashMarker:begin(('%s/%s'):format(kind, id), version)
    local ent = subject.spawn(id, pos)
    if not ent then
        print(('[gf_thumbs] %s/%s : modèle introuvable, ignoré'):format(kind, id))
        return false
    end
    FreezeEntityPosition(ent, true)
    SetEntityCollision(ent, false, false)
    SetEntityCoordsNoOffset(ent, pos.x, pos.y, pos.z, false, false, false)
    SetEntityHeading(ent, 0.0)

    local cam = CreateCam('DEFAULT_SCRIPTED_CAMERA', true)
    SetCamFov(cam, Config.Fov)
    local center, radius, camPos = frame(cam, ent, subject.view)
    RenderScriptCams(true, false, 0, true, true)

    -- quelques images pour laisser le modèle et les textures (HD) se charger
    local boxSize = math.max(8.0, radius * 6.0)
    local untilT = GetGameTimer() + 1500 -- textures HD : 900 ms ne suffisaient pas toujours
    while GetGameTimer() < untilT do
        drawBox(center, boxSize)
        lightStudio(center, camPos, radius)
        HideHudAndRadarThisFrame()
        Wait(0)
    end

    -- Zone de l'objet à l'écran (coins de sa boîte 3D projetés) : le recadrage
    -- ne cherche que là, aucun élément d'interface ne peut entrer dans la photo.
    local minV, maxV = GetModelDimensions(GetEntityModel(ent))
    local x0, y0, x1, y1 = 1.0, 1.0, 0.0, 0.0
    for _, cx in ipairs({ minV.x, maxV.x }) do
        for _, cy in ipairs({ minV.y, maxV.y }) do
            for _, cz in ipairs({ minV.z, maxV.z }) do
                local w = GetOffsetFromEntityInWorldCoords(ent, cx, cy, cz)
                local _, sx, sy = GetScreenCoordFromWorldCoord(w.x, w.y, w.z)
                x0, y0 = math.min(x0, sx), math.min(y0, sy)
                x1, y1 = math.max(x1, sx), math.max(y1, sy)
            end
        end
    end
    local m = 0.03
    local region = { x0 = math.max(0.0, x0 - m), y0 = math.max(0.0, y0 - m), x1 = math.min(1.0, x1 + m), y1 = math.min(1.0, y1 + m) }

    local active = true
    CreateThread(function()
        while active do
            drawBox(center, boxSize)
            lightStudio(center, camPos, radius)
            HideHudAndRadarThisFrame()
            HideHudComponentThisFrame(14) -- réticule
            DisableAllControlActions(0)
            Wait(0)
        end
    end)
    local function nui(message)
        local waiter = promise.new()
        captureId = captureId + 1
        message.requestId = captureId
        captureWaiter = waiter
        SendNUIMessage(message)
        SetTimeout(10000, function()
            if captureWaiter == waiter then captureWaiter = nil waiter:resolve({ error = 'délai dépassé' }) end
        end)
        return Citizen.Await(waiter)
    end
    local plateId
    if plate then
        SetEntityVisible(ent, false, false)
        Wait(100)
        local fond = nui({ type = 'plate' })
        if fond and fond.plate then plateId = fond.requestId end
        SetEntityVisible(ent, true, false)
        Wait(300)
    end
    local data = nui({ type = 'capture', kind = kind, id = id, width = def.width, height = def.height,
        key = Config.KeyColor, region = region, plate = plateId ~= nil, plateId = plateId })
    active = false

    DestroyCam(cam, false)
    SetEntityAsMissionEntity(ent, true, true)
    DeleteEntity(ent)
    if subject.release then subject.release(id) end

    if type(data) == 'table' and type(data.url) == 'string' then
        TriggerLatentServerEvent('gf_thumbs:save', 200000, kind, id, data.url, automatic == true)
        return true
    end
    print(('[gf_thumbs] %s/%s : capture échouée%s [rayon %.2f m, caméra à %.2f m, fond %.1f m]'):format(kind, id,
        data and data.error and (' (' .. data.error .. ')') or '', radius, #(camPos - center), boxSize))
    return false, true -- image refusée : une nouvelle prise peut réussir
end

-- Liste des identifiants d'une famille, fournie par la ressource concernée
local function listOf(kind)
    local prov = Config.Kinds[kind].provider
    if GetResourceState(prov.resource) ~= 'started' then return {} end
    local ok, list = pcall(function() return exports[prov.resource][prov.export]() end)
    return ok and type(list) == 'table' and list or {}
end

-- Prend une série de photos : jobs = { { kind = ..., id = ... }, ... }.
-- La caméra en cours (celle du lobby, par ex.) est rétablie à la fin ; un
-- message s'affiche dans la page NUI (jamais capturée, contrairement au texte du jeu).
local function runBatch(jobs, why)
    if capturing or #jobs == 0 then return end
    capturing = true
    local prevCam = GetRenderingCam()
    local s = Config.Studio
    SetFocusPosAndVel(s.x, s.y, s.z, 0.0, 0.0, 0.0)
    SetWeatherTypeNowPersist('EXTRASUNNY')
    DisplayRadar(false)
    ClearPrints()
    ClearAllHelpMessages()

    local ok = 0
    for i, job in ipairs(jobs) do
        if why == 'automatique' and LocalPlayer.state.gf_mode ~= 'lobby' then break end
        SendNUIMessage({ type = 'progress', text = ('Préparation des photos des menus… %d/%d'):format(i, #jobs) })
        print(('[gf_thumbs] Photo %d/%d : %s/%s (%s)'):format(i, #jobs, job.kind, job.id, why))
        -- Une image ratée (fond du studio absent, objet pas encore affiché) est
        -- refusée par la page de capture : on retente deux fois.
        local done = false
        for attempt = 1, 3 do
            local retry
            done, retry = shoot(job.kind, job.id, job.version, why == 'automatique', attempt > 1)
            if done or not retry then break end
        end
        if done then
            ok = ok + 1
            crashMarker:clear(('%s/%s'):format(job.kind, job.id)) -- refait avec succès : plus « cassé »
        end
        crashMarker:finish()
        Wait(300)
    end

    SendNUIMessage({ type = 'progress' })
    ClearFocus()
    ClearWeatherTypePersist()
    DisplayRadar(true)
    if prevCam ~= -1 and DoesCamExist(prevCam) then
        SetCamActive(prevCam, true)
        RenderScriptCams(true, false, 0, true, true)
    else
        RenderScriptCams(false, false, 0, true, true)
    end
    capturing = false
    print(('[gf_thumbs] %d/%d photo(s) envoyée(s) au serveur'):format(ok, #jobs))
end

-- /thumbs <famille> [id] : refaire des photos à la main
RegisterNetEvent('gf_thumbs:capture', function(kind, onlyId)
    if not Config.Kinds[kind] then return end
    local jobs = {}
    for _, item in ipairs(listOf(kind)) do
        if not onlyId or item.id == onlyId then jobs[#jobs + 1] = { kind = kind, id = item.id } end
    end
    if #jobs == 0 then
        return print(('[gf_thumbs] Rien à photographier pour %s%s'):format(kind, onlyId and ('/' .. onlyId) or ''))
    end
    runBatch(jobs, 'manuel')
end)

-- Automatique : le serveur a confirmé qu'on est admin ; on photographie ce qui manque
local scanning = false
RegisterNetEvent('gf_thumbs:autoCapture', function()
    if scanning or capturing or LocalPlayer.state.gf_mode ~= 'lobby' then return end
    scanning = true
    local kinds = {}
    for kind in pairs(Config.Kinds) do
        if kind ~= 'weapons' then kinds[#kinds + 1] = kind end
    end
    table.sort(kinds)
    if Config.Kinds.weapons then table.insert(kinds, 1, 'weapons') end
    for _, kind in ipairs(kinds) do
        if LocalPlayer.state.gf_mode ~= 'lobby' then break end
        local def, jobs = Config.Kinds[kind], {}
        if def.auto then
            local items, ids = listOf(kind), {}
            for _, item in ipairs(items) do ids[#ids + 1] = item.id end
            if #ids > 0 then
                local have, complete = get(kind, ids)
                if complete then
                    for _, item in ipairs(items) do
                        if not have[item.id] and not isBad(kind, item.id, item.version) then
                            jobs[#jobs + 1] = { kind = kind, id = item.id, version = item.version }
                        end
                    end
                else
                    print(('[gf_thumbs] Photos %s indisponibles : capture automatique reportée'):format(kind))
                end
            end
        end
        if kind == 'weapons' then
            table.sort(jobs, function(a, b)
                if (a.version ~= nil) ~= (b.version ~= nil) then return a.version ~= nil end
                return a.id < b.id
            end)
        end
        if #jobs > 0 and LocalPlayer.state.gf_mode == 'lobby' then runBatch(jobs, 'automatique') end
    end
    scanning = false
end)

-- Chaque retour au lobby peut relancer une capture interrompue ou pas encore lancée.
local lobbyGeneration = 0
local function planAutoCapture()
    if not Config.AutoCapture then return end
    lobbyGeneration = lobbyGeneration + 1
    local generation = lobbyGeneration
    local function essayer()
        if generation ~= lobbyGeneration or LocalPlayer.state.gf_mode ~= 'lobby' then return end
        if NetworkIsPlayerActive(PlayerId()) then TriggerServerEvent('gf_thumbs:lobbyReady') end
        SetTimeout(Config.AutoCaptureRetryMs or 30000, essayer)
    end
    SetTimeout(Config.AutoCaptureDelay, essayer)
end

RegisterNetEvent('gf_core:modeChanged', function(mode)
    if mode == 'lobby' then planAutoCapture()
    else lobbyGeneration = lobbyGeneration + 1 end
end)

CreateThread(function()
    if not Config.AutoCapture then return end
    while LocalPlayer.state.gf_mode ~= 'lobby' or not NetworkIsPlayerActive(PlayerId()) do Wait(1000) end
    planAutoCapture()
end)

-- Préchargement des photos d'armes en arrière-plan : le casier et le catalogue
-- admin affichent toutes leurs photos d'un coup, après les avoir toutes reçues.
-- Sans préchargement, la première ouverture attendait tout le téléchargement.
CreateThread(function()
    while not NetworkIsPlayerActive(PlayerId()) do Wait(1000) end
    for _ = 1, 10 do
        Wait(5000)
        local ids = {}
        for _, item in ipairs(listOf('weapons')) do ids[#ids + 1] = item.id end
        if #ids > 0 then
            get('weapons', ids)
            return
        end
    end
end)
