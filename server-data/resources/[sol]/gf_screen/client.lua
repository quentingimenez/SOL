-- =============================================================================
--  gf_screen - CLIENT
--  Simple relais entre la page NUI et le réseau : capture côté joueur regardé,
--  visionneuse côté administrateur. Le serveur seul décide des deux directions.
--  Seule la visionneuse prend le focus. La capture reste invisible.
-- =============================================================================

local flux = GFScreenFlux
local capture, vue
-- Une fermeture ne peut pas annuler un événement déjà confié à FiveM.
-- Le délai entre départs et le coût des lots sans accusé sont partagés
-- par toutes les captures, y compris celles qui viennent de s'arrêter.
local prochainEnvoi, enVol = 0, 0
local arretees = {}

-- FiveM transmet le callback NUI comme référence de fonction : une table avec
-- un métaméthode __call, pas une fonction Lua. Tester seulement type(cb)
-- laissait chaque réponse sans effet.
local function estAppelable(valeur)
    if type(valeur) == 'function' then return true end
    local meta = getmetatable(valeur)
    return type(meta) == 'table' and rawget(meta, '__call') ~= nil
end

--- Un callback vient du viewport : s'il n'est pas appelable, FiveM l'ignore.
--- Ne pas lever d'erreur, ne pas répondre deux fois — y compris sur un refus.
local function repondre(cb, reponse)
    if not estAppelable(cb) then return end
    cb(reponse)
end

--- Un nombre doit être fini : NaN et infinis sont rejetés.
local function nombreFini(valeur)
    if type(valeur) ~= 'number' then return false end
    if valeur ~= valeur then return false end
    return valeur ~= math.huge and valeur ~= -math.huge
end

--- Bornes génériques pour les champs numériques du HUD.
local function borner(valeur, min, max)
    return math.max(min, math.min(max, valeur))
end

--- Noms d'armes du catalogue, en cache paresseux : un échec d'export n'est pas
--- bloquant et sera retenté à la frame suivante.
local nomsArmes = nil

local function chargerNomsArmes()
    if nomsArmes then return end
    local liste
    local ok = pcall(function()
        liste = exports.gf_core:GetWeaponThumbList()
    end)
    -- Échec d'export : ne pas figer un cache vide, réessayer à la frame suivante.
    if not ok or type(liste) ~= 'table' then return end
    local cache = {}
    for _, entree in pairs(liste) do
        if type(entree) == 'table' and type(entree.id) == 'string' and type(entree.label) == 'string' then
            local hash = joaat(entree.id)
            cache[hash] = entree.label
            cache[hash & 0xFFFFFFFF] = entree.label -- hash non signé aussi utilisé ailleurs
        end
    end
    -- Une liste vide légitime fige un cache vide (aucun retry nécessaire).
    nomsArmes = cache
end

--- Construit les métadonnées HUD jointes à l'image, avec les bornes du contrat.
local function construireMeta(ped, w, h)
    local hp = 0
    if not IsEntityDead(ped) then
        hp = math.floor((GetEntityHealth(ped) - 100) / math.max(GetEntityMaxHealth(ped) - 100, 1) * 100 + 0.5)
    end
    hp = borner(hp, 0, 100)

    local armour = borner(GetPedArmour(ped), 0, 100)

    local hash = GetSelectedPedWeapon(ped)
    local unarmed = joaat('WEAPON_UNARMED')
    local weapon = ''
    if hash ~= 0 and hash ~= unarmed and (hash & 0xFFFFFFFF) ~= (unarmed & 0xFFFFFFFF) then
        chargerNomsArmes()
        -- Export en échec : nomsArmes reste nil, valeur neutre sans indexer nil.
        if nomsArmes then
            weapon = nomsArmes[hash] or nomsArmes[hash & 0xFFFFFFFF] or '?'
        else
            weapon = '?'
        end
        if #weapon > 32 then weapon = weapon:sub(1, 32) end
    end

    local clip, compte = GetAmmoInClip(ped, hash)
    if not nombreFini(clip) then clip = compte end
    if not nombreFini(clip) then clip = 0 end
    clip = borner(clip, 0, 9999)
    local ammo = GetAmmoInPedWeapon(ped, hash)
    if not nombreFini(ammo) then ammo = 0 end
    ammo = borner(ammo, 0, 9999)

    local mode = LocalPlayer.state.gf_mode or ''
    if type(mode) ~= 'string' then mode = '' end
    if #mode > 16 then mode = mode:sub(1, 16) end

    local veh = GetVehiclePedIsIn(ped, false)
    local vehicle = veh ~= 0
    local speed = GetEntitySpeed(vehicle and veh or ped) * 3.6
    if not nombreFini(speed) then speed = 0 end
    speed = borner(speed, 0, 999)

    return {
        hp = hp, armour = armour, weapon = weapon, clip = clip, ammo = ammo,
        mode = mode, vehicle = vehicle, speed = speed, w = w, h = h,
    }
end

-- Un seul lot local en attente. L'ordre d'arrêt rend aussi son callback
-- immédiatement, même si la minuterie de départ n'est pas encore échue.
local function terminerAttente(c, ok)
    local lot = c.attente
    c.attente = nil
    if not lot then return end
    local resultat = { ok = ok }
    if ok and c.applique ~= c.init.bitrate then
        c.applique = c.init.bitrate
        resultat.bitrate = c.applique
    end
    repondre(lot.cb, resultat)
end

local function expedier(c, lot)
    if capture ~= c or c.attente ~= lot then return end
    local now = GetGameTimer()
    if now >= lot.echeance then return terminerAttente(c, false) end
    if now < prochainEnvoi then
        SetTimeout(math.min(prochainEnvoi, lot.echeance) - now, function() expedier(c, lot) end)
        return
    end
    if enVol + lot.cout > Config.MaxInFlight then
        -- Un accusé réveille l'envoi avant la limite. Jamais de boucle par image.
        if not lot.attendAck then
            lot.attendAck = true
            SetTimeout(lot.echeance - now, function() expedier(c, lot) end)
        end
        return
    end

    prochainEnvoi = now + flux.dureeMs(lot.cout, c.bps)
    c.seq = c.seq + 1
    c.couts[c.seq] = { cout = lot.cout, finPrevue = prochainEnvoi }
    enVol = enVol + lot.cout
    local complement = flux.complement(lot.octets)
    TriggerLatentServerEvent('gf_screen:frame', c.bps, {
        session = c.init.session, revision = c.init.revision, seq = c.seq,
        frames = lot.frames, meta = lot.meta,
        complement = complement > 0 and string.rep('\0', complement) or nil,
    })
    terminerAttente(c, true)
end

local function correspond(c, d)
    return c and type(d) == 'table' and d.session == c.init.session and d.revision == c.init.revision
end

-- Ultra conserve la résolution et la cadence. Un retard supérieur à
-- 200 ms en plus de la durée du lot ralentit l'encodeur par paliers.
-- Remonter prudemment après dix secondes sans nouveau retard.
local function ajusterDebit(c, finPrevue)
    local now = GetGameTimer()
    if now - finPrevue > 200 then
        c.prochaineHausse = now + 10000
        if now >= c.prochaineBaisse then
            local plancher = math.min(c.plafond, Config.Presets.haute.bitrate)
            c.init.bitrate = math.max(plancher, c.init.bitrate - 200000)
            c.prochaineBaisse = now + 2000
        end
    elseif now >= c.prochaineHausse then
        c.init.bitrate = math.min(c.plafond, c.init.bitrate + 200000)
        c.prochaineHausse = now + 10000
    end
end

local function reveiller()
    local c = capture
    if c and c.attente and c.attente.attendAck then expedier(c, c.attente) end
end

local function arreterCapture()
    local c = capture
    if not c then return end
    capture = nil
    terminerAttente(c, false)
    if not next(c.couts) then return end

    -- Un accusé déjà en chemin peut encore rendre du crédit. Le serveur
    -- ignore les lots reçus après fermeture. Pour ceux-là, conserver le
    -- coût jusqu'à deux secondes après la fin prévue du dernier envoi.
    arretees[c] = true
    local reste = math.max(0, prochainEnvoi - GetGameTimer())
    SetTimeout(reste + Config.DrainMs, function()
        if not arretees[c] then return end
        arretees[c] = nil
        for _, credit in pairs(c.couts) do enVol = enVol - credit.cout end
        reveiller()
    end)
end

local function retrouver(d)
    if correspond(capture, d) then return capture end
    for c in pairs(arretees) do
        if correspond(c, d) then return c end
    end
end

RegisterNetEvent('gf_screen:ack', function(d)
    if source ~= 65535 then return end
    local c = retrouver(d)
    if not c or not flux.sequence(d.seq) then return end
    local credit = c.couts[d.seq]
    if not credit then return end
    c.couts[d.seq] = nil
    enVol = enVol - credit.cout
    if c == capture then ajusterDebit(c, credit.finPrevue)
    elseif not next(c.couts) then arretees[c] = nil end
    reveiller()
end)

RegisterNUICallback('ready', function(_, cb)
    if capture then SendNUIMessage(capture.init) end
    if vue then SendNUIMessage(vue.init) end
    repondre(cb, { ok = true })
end)

RegisterNUICallback('frame', function(data, cb)
    local c = capture
    if not correspond(c, data) or c.attente
        or not flux.entier(data.w, 320, c.init.width) or data.w % 320 ~= 0
        or not flux.entier(data.h, 1, 4096) then return repondre(cb, { ok = false }) end
    local frames, octets = flux.valider(data.frames, flux.decoder)
    if not frames then return repondre(cb, { ok = false }) end
    c.attente = {
        frames = frames, meta = construireMeta(PlayerPedId(), data.w, data.h),
        cout = flux.fragments(octets), octets = octets, cb = cb,
        echeance = GetGameTimer() + Config.MaxWaitMs,
    }
    expedier(c, c.attente)
end)

RegisterNetEvent('gf_screen:captureStart', function(d)
    if source ~= 65535 then return end
    if type(d) ~= 'table' or not flux.identifiant(d.session) or not flux.identifiant(d.revision)
        or not flux.entier(d.bps, 1, Config.UploadBps) then return end
    local preset = Config.Presets[d.preset]
    if not preset then return end
    if capture and capture.init.session == d.session and capture.init.revision >= d.revision then return end
    arreterCapture()
    -- Garder trois bits sur huit pour les pointes et les en-têtes.
    local plafond = math.min(preset.bitrate, d.bps * 5)
    capture = {
        applique = plafond, plafond = plafond, prochaineBaisse = 0, prochaineHausse = GetGameTimer() + 10000,
        bps = d.bps, seq = 0, couts = {},
        init = {
            type = 'captureStart', session = d.session, revision = d.revision,
            width = preset.width, fps = preset.fps, batch = Config.Batch, maxChars = Config.MaxFrameChars,
            maxWaitMs = Config.MaxWaitMs,
            bitrate = plafond,
        },
    }
    SendNUIMessage(capture.init)
end)

RegisterNetEvent('gf_screen:captureStop', function(session)
    if source ~= 65535 then return end
    if not capture or capture.init.session ~= session then return end
    arreterCapture()
    SendNUIMessage({ type = 'captureStop' })
end)

RegisterNetEvent('gf_screen:cle', function(d)
    if source ~= 65535 then return end
    if not correspond(capture, d) then return end
    SendNUIMessage({ type = 'cle', session = d.session, revision = d.revision })
end)

local function fermerVue(session)
    if not vue or vue.init.session ~= session then return end
    vue = nil
    SetNuiFocus(false, false)
    SetNuiFocusKeepInput(false)
    SendNUIMessage({ type = 'viewStop', session = session })
    -- Le lobby peut reprendre le focus quand le dernier calque disparaît.
    exports.gf_ui:PopLayer(GetCurrentResourceName())
end

-- La passerelle de développement ouvre un aperçu sans capture ni données.
local function vuePermise()
    return source == 65535 or (GetInvokingResource and GetInvokingResource() == 'gf_testbridge')
end

RegisterNetEvent('gf_screen:viewStart', function(d)
    if not vuePermise() then return end
    if type(d) ~= 'table' or not flux.identifiant(d.session) or not Config.Presets[d.preset] then return end
    if type(d.name) ~= 'string' or #d.name > 64 then return end
    if vue and vue.init.session == d.session then return end
    if not vue then
        exports.gf_ui:PushLayer(GetCurrentResourceName())
        SetNuiFocus(true, true)
        SetNuiFocusKeepInput(false)
    end
    vue = {
        revision = 0,
        init = { type = 'viewStart', name = d.name, preset = d.preset, session = d.session },
    }
    SendNUIMessage(vue.init)
end)

RegisterNetEvent('gf_screen:viewStop', function(session)
    if vuePermise() then fermerVue(session) end
end)

-- Le menu et la NUI peuvent recevoir le même appui sur Échap.
-- La seconde fermeture ne doit rien expédier, même après une réouverture.
local function quitterVue(session)
    if not vue or vue.init.session ~= session then return false end
    fermerVue(session)
    TriggerServerEvent('gf_screen:quitter', session)
    return true
end

exports('FermerVue', function()
    return quitterVue(vue and vue.init.session)
end)

local function vueCourante(d)
    return vue ~= nil and type(d) == 'table' and d.session == vue.init.session
end

RegisterNUICallback('quitter', function(d, cb)
    repondre(cb, { ok = type(d) == 'table' and quitterVue(d.session) })
end)

RegisterNUICallback('panneau', function(d, cb)
    if not vueCourante(d) then return repondre(cb, { ok = false }) end
    ExecuteCommand('admin')
    repondre(cb, { ok = true })
end)

RegisterNUICallback('cle', function(d, cb)
    if not vueCourante(d) or d.revision ~= vue.revision or vue.revision == 0 then
        return repondre(cb, { ok = false })
    end
    TriggerServerEvent('gf_screen:cle', d.session, d.revision)
    repondre(cb, { ok = true })
end)

RegisterNetEvent('gf_screen:frame', function(d)
    if source ~= 65535 then return end
    if not vue or type(d) ~= 'table' or d.session ~= vue.init.session
        or not flux.identifiant(d.revision) or d.revision < vue.revision
        or not flux.sequence(d.seq) or not Config.Presets[d.preset] then return end
    local frames = flux.valider(d.frames)
    if not frames then return end
    for _, f in ipairs(frames) do f.data = flux.encoder(f.data) end
    vue.revision = d.revision
    SendNUIMessage({
        type = 'frame', session = d.session, revision = d.revision, seq = d.seq,
        frames = frames, meta = d.meta, preset = d.preset,
    })
end)

local function fermerVues()
    if capture then
        arreterCapture()
        SendNUIMessage({ type = 'captureStop' })
    end
    if vue then fermerVue(vue.init.session) end
end
RegisterNetEvent('gf_screen:fermerVues', function()
    if source == 65535 then fermerVues() end
end)
AddEventHandler('onResourceStop', function(resourceName)
    if resourceName == GetCurrentResourceName() then fermerVues() end
end)
