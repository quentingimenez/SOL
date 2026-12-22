-- =============================================================================
--  gf_attack - CLIENT
--   - zone toujours en ROUGE : murs en jeu + forme exacte sur la carte
--   - zone fermée aux attaquants pendant le choix des armes et le placement
--   - dégâts pour les défenseurs qui sortent de la zone pendant le combat
--   - spectateur sur ses alliés après la mort (clic gauche / clic droit)
-- =============================================================================

local zone = nil
local blips = {}
local pin
local walls = {}

local RED = { 255, 40, 40 }   -- couleur de la zone (en jeu)
local BLIP_RED = 1            -- couleur de la zone (carte)

-- Le point (x, y) est-il à l'intérieur du contour ?
local function insideZone(x, y)
    local poly = zone and zone.points
    if not poly or #poly < 3 then return true end
    local inside = false
    local j = #poly
    for i = 1, #poly do
        local a, b = poly[i], poly[j]
        if ((a.y > y) ~= (b.y > y)) and (x < (b.x - a.x) * (y - a.y) / (b.y - a.y) + a.x) then
            inside = not inside
        end
        j = i
    end
    return inside
end

-- ---------------------------------------------------------------- Carte
local function removeBlips()
    for _, b in ipairs(blips) do RemoveBlip(b) end
    blips, pin = {}, nil
end

-- Distance entre le point (px, py) et le segment [a, b]
local function segDist(px, py, a, b)
    local dx, dy = b.x - a.x, b.y - a.y
    local l = dx * dx + dy * dy
    local t = l > 0 and ((px - a.x) * dx + (py - a.y) * dy) / l or 0
    t = math.max(0, math.min(1, t))
    local x, y = a.x + dx * t - px, a.y + dy * t - py
    return math.sqrt(x * x + y * y)
end

local function edgeDist(pts, x, y)
    local m = math.huge
    for i = 1, #pts do m = math.min(m, segDist(x, y, pts[i], pts[i % #pts + 1])) end
    return m
end

-- GTA ne sait pas afficher un polygone sur la carte. Les rectangles (blips de
-- zone) restent alignés avec l'écran quand la minicarte tourne : la forme se
-- déforme et laisse des trous. Les CERCLES, eux, ne changent pas en tournant :
-- on remplit donc la zone avec des cercles qui ne débordent jamais du contour
-- (grille en nid d'abeille + cercles plus petits le long des bords), puis on
-- trace le contour avec de petits cercles opaques.
local function createBlips()
    removeBlips()
    if not zone then return end
    local c = zone.center
    local pts = zone.points

    local function circle(x, y, r, alpha)
        local b = AddBlipForRadius(x, y, c.z, r)
        SetBlipColour(b, BLIP_RED)
        SetBlipAlpha(b, alpha)
        blips[#blips + 1] = b
    end

    local minX, maxX, minY, maxY = math.huge, -math.huge, math.huge, -math.huge
    for _, p in ipairs(pts) do
        minX, maxX = math.min(minX, p.x), math.max(maxX, p.x)
        minY, maxY = math.min(minY, p.y), math.max(maxY, p.y)
    end
    local d = math.max(8.0, math.max(maxX - minX, maxY - minY) / 14.0)
    local r = d * 0.62
    local fill = {}

    local function covered(x, y)
        for _, f in ipairs(fill) do
            if (f[1] - x) ^ 2 + (f[2] - y) ^ 2 <= f[3] * f[3] then return true end
        end
        return false
    end

    -- 1) Grille en nid d'abeille (cercles entièrement dans la zone)
    local j, y = 0, minY
    while y <= maxY do
        local x = minX + (j % 2) * d / 2
        while x <= maxX do
            if insideZone(x, y) and edgeDist(pts, x, y) >= r then fill[#fill + 1] = { x, y, r } end
            x = x + d
        end
        j, y = j + 1, y + d * 0.866
    end

    -- 2) Le long des bords : cercles de plus en plus petits pour boucher les trous
    local area2 = 0.0
    for i = 1, #pts do
        local a, b = pts[i], pts[i % #pts + 1]
        area2 = area2 + a.x * b.y - b.x * a.y
    end
    local sgn = area2 > 0 and 1 or -1   -- sens du contour -> côté intérieur
    for _, rr in ipairs({ r, r / 2, r / 4 }) do
        for i = 1, #pts do
            local a, b = pts[i], pts[i % #pts + 1]
            local len = math.sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2)
            if len > 0.01 then
                local nx, ny = -(b.y - a.y) / len * sgn, (b.x - a.x) / len * sgn
                local n = math.ceil(len / (rr * 0.8))
                for k = 0, n do
                    local t = k / n
                    local px, py = a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t
                    local cx, cy = px + nx * rr, py + ny * rr
                    if insideZone(cx, cy) and edgeDist(pts, cx, cy) >= rr * 0.97
                        and not covered(px + nx * rr * 0.25, py + ny * rr * 0.25) then
                        fill[#fill + 1] = { cx, cy, rr }
                    end
                end
            end
        end
    end
    for _, f in ipairs(fill) do circle(f[1], f[2], f[3], Config.MapFillAlpha) end

    -- 3) Contour : petits cercles opaques
    local ro = math.max(2.0, d / 5.0)
    for i = 1, #pts do
        local a, b = pts[i], pts[i % #pts + 1]
        local len = math.sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2)
        local n = math.max(1, math.ceil(len / (ro * 1.4)))
        for k = 0, n - 1 do
            local t = k / n
            circle(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t, ro, 255)
        end
    end

    pin = AddBlipForCoord(c.x, c.y, c.z)
    SetBlipSprite(pin, 84)
    SetBlipColour(pin, BLIP_RED)
    blips[#blips + 1] = pin
end

-- Seul le repère central dépend de l'équipe. Ne pas refaire le remplissage.
local function updatePin()
    if not pin then return end
    local defending = LocalPlayer.state.gf_team == zone.defenders
    SetBlipRoute(pin, not defending)
    SetBlipRouteColour(pin, BLIP_RED)
    BeginTextCommandSetBlipName('STRING')
    AddTextComponentSubstringPlayerName((defending and 'À défendre : ' or 'À attaquer : ') .. zone.name)
    EndTextCommandSetBlipName(pin)
end

-- ---------------------------------------------------------------- Affichage en jeu
-- Hauteur des textes : au-dessus de la vie et du kevlar de gf_ui (bas de l'écran,
-- au centre, de 85 à 95 % de la hauteur), comme dans gf_redzone.
local TEXTE_Y = 0.73        -- consigne principale
local TEXTE_AIDE_Y = 0.77   -- ligne d'aide, sous la consigne

local function drawText(text, y, r, g, b)
    SetTextFont(4)
    SetTextScale(0.55, 0.55)
    SetTextColour(r or 255, g or 80, b or 80, 255)
    SetTextOutline()
    SetTextCentre(true)
    BeginTextCommandDisplayText('STRING')
    AddTextComponentSubstringPlayerName(text)
    EndTextCommandDisplayText(0.5, y or TEXTE_Y)
end

-- Même contour entre deux phases, même si les rôles sont inversés.
local function sameContour(a, b)
    if not a or #a.points ~= #b.points then return false end
    if a.center.x ~= b.center.x or a.center.y ~= b.center.y or a.center.z ~= b.center.z then return false end
    for i, p in ipairs(a.points) do
        local q = b.points[i]
        if p.x ~= q.x or p.y ~= q.y or p.z ~= q.z then return false end
    end
    return true
end

-- Une sphère par mur, préparée à la réception du contour. La moitié de la
-- diagonale couvre les quatre coins, y compris les murs sur terrain en pente.
local function prepareWalls(points)
    local result = {}
    for i, a in ipairs(points) do
        local b = points[i % #points + 1]
        local z1, z2 = math.min(a.z, b.z) - 5.0, math.max(a.z, b.z) + 25.0
        result[i] = {
            a = a, b = b, z1 = z1, z2 = z2,
            x = (a.x + b.x) / 2, y = (a.y + b.y) / 2, z = (z1 + z2) / 2,
            radius = math.sqrt((b.x - a.x)^2 + (b.y - a.y)^2 + (z2 - z1)^2) / 2 + 0.01,
        }
    end
    return result
end

-- Mur vertical translucide entre deux points du contour (visible des deux côtés)
local function drawWall(wall, alpha)
    local a, b, z1, z2 = wall.a, wall.b, wall.z1, wall.z2
    local r, g, bl = RED[1], RED[2], RED[3]
    DrawPoly(a.x, a.y, z1, b.x, b.y, z1, b.x, b.y, z2, r, g, bl, alpha)
    DrawPoly(b.x, b.y, z2, a.x, a.y, z2, a.x, a.y, z1, r, g, bl, alpha)
    DrawPoly(b.x, b.y, z2, b.x, b.y, z1, a.x, a.y, z1, r, g, bl, alpha)
    DrawPoly(a.x, a.y, z1, a.x, a.y, z2, b.x, b.y, z2, r, g, bl, alpha)
end

-- ---------------------------------------------------------------- Spectateur (alliés)
local spec = { enabled = false, watching = false, target = nil }

-- Relire les équipes et les morts à chaque image. La cible et son rang se
-- déterminent au passage, le tri ne sert qu'au changement de cible par clic.
local allies = {}
local function aliveAllies(myTeam, playerId)
    if not myTeam then return end
    local count, rank, first, found = 0, 1
    local current = spec.target
    for _, pid in ipairs(GetActivePlayers()) do
        if pid ~= playerId then
            local sid = GetPlayerServerId(pid)
            local st = Player(sid).state
            if st.gf_team == myTeam and st.gf_alive then
                count = count + 1
                allies[count] = sid
                if not first or sid < first then first = sid end
                if sid == current then found = true
                elseif current and sid < current then rank = rank + 1 end
            end
        end
    end
    for i = count + 1, #allies do allies[i] = nil end
    if found then return current, rank end
    return first, 1
end

local function stopSpectate()
    if spec.watching then NetworkSetInSpectatorMode(false, PlayerPedId()) end
    spec.enabled, spec.watching, spec.target = false, false, nil
end

RegisterNetEvent('gf_attack:spectate', function(on)
    if on then spec.enabled = true else stopSpectate() end
end)

-- Toute réapparition normale (nouvelle manche...) arrête le mode spectateur.
-- Quitter la vue spectateur du jeu remet l'état du ped mémorisé à son entrée,
-- invisible (gf_core masque le mort) : sans ce rappel, le joueur restait
-- invisible pour les autres toute la manche suivante (docs/pieges-fivem.md § 4).
AddEventHandler('gf_core:spawned', function(info)
    if info and info.spectator then return end
    local regardait = spec.watching
    stopSpectate()
    if regardait then
        local ped = PlayerPedId()
        SetEntityVisible(ped, true, false)
        SetEntityCollision(ped, true, true)
    end
end)

local function spectateFrame(myTeam, playerId)
    local target, idx = aliveAllies(myTeam, playerId)
    if not target then
        if spec.watching then
            NetworkSetInSpectatorMode(false, PlayerPedId())
            spec.watching, spec.target = false, nil
        end
        drawText('Aucun allié en vie', TEXTE_Y, 255, 255, 255)
        return
    end

    DisableControlAction(0, 24, true)
    DisableControlAction(0, 25, true)
    local step = 0
    if IsDisabledControlJustPressed(0, 24) then step = step - 1 end
    if IsDisabledControlJustPressed(0, 25) then step = step + 1 end
    if step ~= 0 then
        table.sort(allies)
        idx = (idx - 1 + step) % #allies + 1
        target = allies[idx]
    end

    local pid = GetPlayerFromServerId(target)
    if pid == -1 then return end
    if target ~= spec.target or not spec.watching then
        NetworkSetInSpectatorMode(true, GetPlayerPed(pid))
        spec.target, spec.watching = target, true
    end
    drawText(('Spectateur : %s  (%d/%d)'):format(GetPlayerName(pid), idx, #allies), TEXTE_Y, 255, 255, 255)
    drawText('Clic gauche / clic droit : changer de joueur', TEXTE_AIDE_Y, 200, 200, 200)
end

-- ---------------------------------------------------------------- Événements
local function clear()
    zone, walls = nil, {}
    removeBlips()
    stopSpectate()
end

RegisterNetEvent('gf_attack:zone', function(z)
    local rebuild = not sameContour(zone, z)
    local changed = rebuild or zone.name ~= z.name or zone.defenders ~= z.defenders
    zone = z
    if rebuild then
        walls = prepareWalls(z.points)
        createBlips()
    end
    if changed then updatePin() end
end)

RegisterNetEvent('gf_attack:clear', clear)

RegisterNetEvent('gf_core:modeChanged', function(mode)
    if mode ~= 'attack' then clear() end
end)

-- L'équipe peut changer (/setteam, équilibrage) : on rafraîchit la carte
AddStateBagChangeHandler('gf_team', ('player:%d'):format(GetPlayerServerId(PlayerId())), function()
    SetTimeout(100, updatePin)
end)

-- Dégâts hors zone (défenseurs uniquement, pendant le combat)
CreateThread(function()
    while true do
        Wait(1000)
        if zone and zone.phase == 'live' and LocalPlayer.state.gf_team == zone.defenders
            and not LocalPlayer.state.gf_protected then
            local ped = PlayerPedId()
            if not IsEntityDead(ped) then
                local p = GetEntityCoords(ped)
                if not insideZone(p.x, p.y) then
                    ApplyDamageToPed(ped, zone.damage or 8, false)
                end
            end
        end
    end
end)

-- Boucle d'affichage (chaque image)
local lastOutside = nil   -- dernière position hors zone (attaquants, placement)

CreateThread(function()
    while true do
        if not zone then
            Wait(500)
        else
            local myTeam = LocalPlayer.state.gf_team
            local ped = PlayerPedId()
            local me = GetEntityCoords(ped)
            local attacking = myTeam and myTeam ~= zone.defenders

            -- Murs rouges proches et au moins partiellement dans le champ.
            for _, wall in ipairs(walls) do
                local dx, dy = me.x - wall.x, me.y - wall.y
                if dx * dx + dy * dy < 350.0 ^ 2 and IsSphereVisible(wall.x, wall.y, wall.z, wall.radius) then
                    drawWall(wall, 70)
                end
            end

            -- Zone fermée aux attaquants avant le combat
            if attacking and (zone.phase == 'select' or zone.phase == 'place') and not spec.enabled then
                local veh = GetVehiclePedIsIn(ped, false)
                local ent = veh ~= 0 and veh or ped
                local pos = veh ~= 0 and GetEntityCoords(veh) or me
                if insideZone(pos.x, pos.y) then
                    if lastOutside then
                        SetEntityCoordsNoOffset(ent, lastOutside.x, lastOutside.y, lastOutside.z, false, false, false)
                        SetEntityVelocity(ent, 0.0, 0.0, 0.0)
                    end
                    drawText('ZONE FERMÉE : attends la fin du placement !')
                else
                    lastOutside = pos
                    if zone.phase == 'place' then
                        drawText('Placement : la zone ouvre bientôt', TEXTE_Y, 255, 255, 255)
                    end
                end
            else
                lastOutside = nil
            end

            -- Avertissement pour les défenseurs hors zone (combat)
            if zone.phase == 'live' and myTeam == zone.defenders and not spec.enabled
                and not insideZone(me.x, me.y) then
                drawText('RETOURNE DANS LA ZONE !')
            end

            -- Flèche au-dessus des coéquipiers
            if myTeam and not spec.enabled then
                local playerId = PlayerId()
                for _, pid in ipairs(GetActivePlayers()) do
                    if pid ~= playerId then
                        local st = Player(GetPlayerServerId(pid)).state
                        if st.gf_team == myTeam then
                            local p2 = GetPlayerPed(pid)
                            if IsEntityVisible(p2) and not IsEntityDead(p2) then
                                local pos = GetEntityCoords(p2)
                                DrawMarker(2, pos.x, pos.y, pos.z + 1.25, 0.0, 0.0, 0.0, 180.0, 0.0, 0.0,
                                    0.25, 0.25, 0.25, 80, 200, 255, 200, false, true, 2, false, nil, nil, false)
                            end
                        end
                    end
                end
            end

            if spec.enabled then spectateFrame(myTeam, PlayerId()) end
            Wait(0)
        end
    end
end)

-- =============================================================================
--  Soins : bandage (touche 3) et kevlar (touche 4)
--  Le serveur tient le nombre d'objets ; le client joue l'animation (on peut
--  marcher, pas tirer) puis applique le soin à la fin.
-- =============================================================================
local items = nil          -- { bandage = n, kevlar = n } ou nil hors du mode
local using = nil          -- { item, endsAt, total } pendant une utilisation
local message = nil        -- { text, untilT } petit message d'information
local showCare

local function info(text)
    message = { text = text, untilT = GetGameTimer() + 1800 }
    showCare()
end

-- Envoie les quantités à l'interface (affichées sous les barres de vie / kevlar)
local function pushItems()
    if not items then return TriggerEvent('gf_ui:items', nil) end
    local list = {}
    for _, id in ipairs({ 'bandage', 'kevlar' }) do
        local def = Config.Items[id]
        list[#list + 1] = { id = id, key = def.key, label = def.label, count = items[id] or 0 }
    end
    TriggerEvent('gf_ui:items', list)
end

RegisterNetEvent('gf_attack:items', function(inv)
    items = inv
    pushItems()
end)

local function tryUse(item)
    if not items or LocalPlayer.state.gf_mode ~= 'attack' or using then return end
    local def = Config.Items[item]
    local ped = PlayerPedId()
    if IsEntityDead(ped) or not LocalPlayer.state.gf_alive then return end
    if zone and zone.phase == 'select' then return end
    if IsPedInAnyVehicle(ped, false) then return info('Descends du véhicule pour te soigner') end
    if (items[item] or 0) <= 0 then return info(('Plus de %s'):format(def.label:lower())) end
    if def.stat == 'health' and GetEntityHealth(ped) >= GetEntityMaxHealth(ped) then
        return info('Vie déjà au maximum')
    end
    if def.stat == 'armour' and GetPedArmour(ped) >= 100 then
        return info('Kevlar déjà au maximum')
    end
    TriggerServerEvent('gf_attack:useItem', item)
end

for item, def in pairs(Config.Items) do
    RegisterCommand('+gf_' .. item, function() tryUse(item) end, false)
    RegisterCommand('-gf_' .. item, function() end, false)
    RegisterKeyMapping('+gf_' .. item, ('SOL PVP : %s'):format(def.label:lower()), 'keyboard', def.key)
end

-- Le serveur a validé : animation puis soin
RegisterNetEvent('gf_attack:applyItem', function(item)
    local def = Config.Items[item]
    if not def or using then return end
    CreateThread(function()
        local ped = PlayerPedId()
        using = { item = item, endsAt = GetGameTimer() + def.duration * 1000, total = def.duration * 1000 }
        showCare()

        RequestAnimDict(def.anim.dict)
        local t = GetGameTimer() + 2000
        while not HasAnimDictLoaded(def.anim.dict) and GetGameTimer() < t do Wait(0) end
        -- 49 = haut du corps seulement + en boucle + on peut se déplacer
        TaskPlayAnim(ped, def.anim.dict, def.anim.name, 8.0, -8.0, -1, 49, 0, false, false, false)

        local ok = true
        while using and GetGameTimer() < using.endsAt do
            ped = PlayerPedId()
            if IsEntityDead(ped) or IsPedInAnyVehicle(ped, false) then ok = false break end
            DisablePlayerFiring(PlayerId(), true)
            DisableControlAction(0, 24, true)   -- tirer
            DisableControlAction(0, 25, true)   -- viser
            DisableControlAction(0, 257, true)
            DisableControlAction(0, 140, true)
            DisableControlAction(0, 141, true)
            DisableControlAction(0, 142, true)
            Wait(0)
        end

        StopAnimTask(ped, def.anim.dict, def.anim.name, 2.0)
        RemoveAnimDict(def.anim.dict)
        if ok and using and not IsEntityDead(ped) then
            if def.stat == 'health' then
                SetEntityHealth(ped, math.min(GetEntityMaxHealth(ped), GetEntityHealth(ped) + def.amount))
            else
                SetPedArmour(ped, math.min(100, GetPedArmour(ped) + def.amount))
            end
        end
        using = nil
    end)
end)

AddEventHandler('gf_core:spawned', function() using = nil end)

local function text(str, x, y, scale, r, g, b, align)
    SetTextFont(4)
    SetTextScale(scale, scale)
    SetTextColour(r, g, b, 255)
    SetTextOutline()
    if align == 'right' then
        SetTextRightJustify(true)
        SetTextWrap(0.0, x)
    else
        SetTextCentre(true)
    end
    BeginTextCommandDisplayText('STRING')
    AddTextComponentSubstringPlayerName(str)
    EndTextCommandDisplayText(x, y)
end

-- Un seul fil d'affichage, seulement pendant un soin ou un message.
-- Les quantités permanentes restent affichées par gf_ui.
local showingCare = false
showCare = function()
    if showingCare then return end
    showingCare = true
    CreateThread(function()
        while using or message do
            local now = GetGameTimer()
            if message and now >= message.untilT then message = nil end
            if items and LocalPlayer.state.gf_mode == 'attack' and LocalPlayer.state.gf_alive then
                if using then
                    local left = math.max(0, using.endsAt - now)
                    local p = 1.0 - left / using.total
                    DrawRect(0.5, 0.80, 0.16, 0.012, 0, 0, 0, 160)
                    DrawRect(0.5 - 0.08 + 0.08 * p, 0.80, 0.16 * p, 0.012, 120, 220, 120, 230)
                    text(('%s… %.1f s'):format(Config.Items[using.item].label, left / 1000), 0.5, 0.765, 0.42, 255, 255, 255)
                end
                if message then text(message.text, 0.5, 0.74, 0.45, 255, 200, 80) end
            end
            Wait(0)
        end
        showingCare = false
    end)
end
