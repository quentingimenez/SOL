-- =============================================================================
--  gf_redzone - SERVEUR
--  Phases :  idle    → personne dans le mode
--            live    → partie en cours (Config.GameDuration)
--            ended   → classement final, puis nouvelle partie sur la map suivante
-- =============================================================================

local core = exports.gf_core

local ADMIN_REQUIS = 'Réservé aux administrateurs. Ouvre la console (F8) et tape whoami pour voir ton identifiant.'

local S = {
    phase = 'idle',
    players = {},    -- [src] = { kills, deaths, streak, best }
    map = nil,       -- map en cours { name, center{x,y,z}, radius, spawns{} }
    mapIndex = 0,
    endsAt = 0,
    spawnCursor = 0,
    classement = nil, -- tri partagé par le HUD, le tableau et le podium
    vitesses = {},   -- [src] = { dist, at, vitesse } : vitesse radiale estimée (m/s)
}

-- Tableau des scores : qui le reçoit et quand (tableau.lua).
local tableau = GFRedzoneTableau.nouveau(Config.Scoreboard)
local demandesTableau, refusTableau = {}, {} -- [src] = horodatages, gérés par RateLimit

local function now() return os.time() end

local function eachPlayer(fn)
    for src in pairs(S.players) do fn(src) end
end

local function announce(src, title, sub, ms)
    TriggerClientEvent('gf_ui:announce', src, { title = title, subtitle = sub, duration = ms or 3000 })
end

local function headingTo(x, y, tx, ty)
    return (math.deg(math.atan(-(tx - x), ty - y)) + 360.0) % 360.0
end

-- ---------------------------------------------------------------- Maps
-- Zone de secours (config_serveur.lua) -> même format qu'une map de l'éditeur
local function fallbackMap(z)
    local c = { x = z.center.x, y = z.center.y, z = z.center.z }
    local spawns, garages = {}, {}
    for i = 0, 3 do
        local a = i * math.pi / 2
        local d = z.radius + 60.0
        local x, y = c.x + math.sin(a) * d, c.y + math.cos(a) * d
        local h = headingTo(x, y, c.x, c.y)
        spawns[#spawns + 1] = { x = x, y = y, z = c.z, h = h }
        -- point véhicule à 8 m à côté de l'apparition
        local hr = math.rad(h)
        garages[#garages + 1] = { x = x + math.cos(hr) * 8.0, y = y + math.sin(hr) * 8.0, z = c.z, h = h }
    end
    return { name = z.name, center = c, radius = z.radius, spawns = spawns, garages = garages }
end

local function mapList()
    -- Seulement les maps cochées "en jeu" dans /editor
    local ok, maps = pcall(function() return exports.gf_maps:GetActiveMaps('redzone') end)
    if ok and type(maps) == 'table' and #maps > 0 then
        for _, m in ipairs(maps) do
            -- maps créées avant l'ajout des points véhicule : on réutilise les apparitions
            if not m.garages or #m.garages == 0 then m.garages = m.spawns end
        end
        return maps
    end
    local list = {}
    for _, z in ipairs(Config.Zones) do list[#list + 1] = fallbackMap(z) end
    return list
end

local function nextMap()
    local list = mapList()
    S.mapIndex = S.mapIndex % #list + 1
    S.map = list[S.mapIndex]
    S.centre = vector2(S.map.center.x, S.map.center.y)
end

local function sendMap(src)
    local m = S.map
    if not m then return end
    TriggerClientEvent('gf_redzone:map', src, {
        name = m.name,
        center = m.center,
        radius = m.radius,
        spawns = m.spawns,
        garages = m.garages,
        vehicle = Config.Vehicle,
    })
end

-- ---------------------------------------------------------------- Zone
local function distToZone(src, ped)
    ped = ped or GetPlayerPed(src)
    if ped == 0 or not S.map then return math.huge end
    local p = GetEntityCoords(ped)
    return #(vector2(p.x, p.y) - S.centre) - S.map.radius
end

local function insideZone(src, margin)
    return distToZone(src) <= (margin or 0.0)
end

-- Vitesse radiale (m/s) de chaque joueur, positive quand il s'éloigne du
-- centre. La position du serveur est un échantillon en retard : c'est cette
-- vitesse qui dit si un joueur est en train de sortir de la zone (regles.lua,
-- franchissement). Un saut de position (apparition, téléportation) ne doit pas
-- passer pour un sprint : la vitesse est lissée et bornée par VITESSE_MAX
-- (regles.lua), assez haute pour couvrir un véhicule qui sort de la zone.
local VITESSE_MAX = GFRedzoneRegles.VITESSE_MAX
local function echantillonnerVitesses()
    local maintenant = GetGameTimer()
    for src in pairs(S.players) do
        local d = distToZone(src)
        local e = S.vitesses[src]
        if d == math.huge then
            S.vitesses[src] = nil
        elseif not e then
            S.vitesses[src] = { dist = d, at = maintenant, vitesse = 0.0 }
        elseif maintenant > e.at then
            local v = (d - e.dist) / ((maintenant - e.at) / 1000.0)
            v = math.max(-VITESSE_MAX, math.min(VITESSE_MAX, e.vitesse * 0.4 + v * 0.6))
            e.vitesse, e.dist, e.at = v, d, maintenant
        end
    end
end

CreateThread(function()
    while true do
        Wait(100)
        if S.phase == 'live' then echantillonnerVitesses() end
    end
end)

-- Règle de dégâts du mode (tirs uniquement dans la zone, hors véhicule).
-- Exposée à gf_core via le registre des modes (mode.lua).
local function allowDamage(sender, victim)
    if S.phase ~= 'live' then return false end
    local ped = GetPlayerPed(sender)
    if ped == 0 or GetVehiclePedIsIn(ped, false) ~= 0 then return false end
    -- Même règle que le client (regles.lua) : la tolérance ne porte que sur le
    -- tireur ; la victime doit être dedans, avec une marge qui suit sa vitesse.
    if not GFRedzoneRegles.tireurDansZone(distToZone(sender, ped), GFRedzoneRegles.MARGE_TIREUR_SERVEUR) then return false end
    local v = S.vitesses[victim]
    return GFRedzoneRegles.victimeTouchable(distToZone(victim), v and v.vitesse or 0.0)
end

local function canChangeWeapons(src)
    if not S.players[src] or not S.map then return false end
    -- Même marge que celle du tireur : hors de la zone, on peut changer d'armes.
    local ped = GetPlayerPed(src)
    return ped ~= 0 and distToZone(src, ped) > GFRedzoneRegles.MARGE_TIREUR_SERVEUR
end

exports('CanChangeWeapons', canChangeWeapons)

AddEventHandler('gf_inventory:selectionChanged', function(src)
    if core:GetMode(src) ~= 'redzone' then return end
    if not canChangeWeapons(src) then
        core:Notify(src, 'Équipement enregistré : il sera appliqué à ta prochaine apparition.')
        return
    end
    -- Sans liste, le cœur lit les emplacements et vérifie lui-même les droits.
    exports.gf_core:UpdateWeapons(src)
end)

-- Appelé par gf_core pour chaque tir : on ne peut toucher / être touché que dans la zone
exports('AllowDamage', allowDamage)

-- ---------------------------------------------------------------- Apparition
local function spawnPlayer(src)
    if not S.players[src] or not S.map then return end
    local spawns = S.map.spawns
    S.spawnCursor = S.spawnCursor % #spawns + 1
    local sp = spawns[S.spawnCursor]
    S.vitesses[src] = nil -- nouveau ped : l'ancien échantillon ne vaut plus rien

    -- Apparition à pied, légèrement dispersée pour ne pas s'empiler
    local x = sp.x + (math.random() * 2 - 1) * 2.5
    local y = sp.y + (math.random() * 2 - 1) * 2.5

    -- Sans choix enregistré, conserver l'équipement de départ de la Redzone.
    local equipped = core:GetEquippedWeapons(src)
    local options = {
        x = x, y = y, z = sp.z, heading = sp.h or 0.0,
        protected = S.phase ~= 'live',
    }
    if #equipped > 0 then
        options.weapons = core:BuildWeaponList(core:ResolveSelection(src, equipped), src)
        options.armour = core:GetSelectionSettings().armour
    else
        options.loadout = 'redzone'
    end
    core:Spawn(src, options)
end

local function kd(p)
    return p.deaths > 0 and (math.floor(p.kills / p.deaths * 100 + 0.5) / 100) or p.kills
end

local function classementChange()
    S.classement = nil
    GFRedzoneTableau.changer(tableau)
end

local function ranking()
    if S.classement then return S.classement end
    local list = {}
    for src, p in pairs(S.players) do list[#list + 1] = { src = src, p = p } end
    table.sort(list, function(a, b)
        if a.p.kills ~= b.p.kills then return a.p.kills > b.p.kills end
        return a.p.deaths < b.p.deaths
    end)
    S.classement = list
    return list
end

-- ---------------------------------------------------------------- Déroulement
local function startGame()
    nextMap()
    S.phase = 'live'
    S.endsAt = now() + Config.GameDuration
    S.spawnCursor = 0
    -- Nouveau match : aucune vitesse échantillonnée ne vaut pour celui-ci.
    S.vitesses = {}
    -- Journal local : début de match et entrée en phase live (S.map est connue).
    -- Effectif présent au coup d'envoi, avant la remise à zéro des statistiques.
    local joueurs = {}
    for src in pairs(S.players) do
        joueurs[#joueurs + 1] = { src = src }
    end
    TriggerEvent('gf:matchStarted', {
        mode = 'redzone', map = S.map.name, joueurs = joueurs,
    })
    TriggerEvent('gf:phase', { mode = 'redzone', phase = 'live' })
    for src, p in pairs(S.players) do
        p.kills, p.deaths, p.streak, p.best = 0, 0, 0, 0
        sendMap(src)
        spawnPlayer(src)
        announce(src, 'Redzone', S.map.name .. ' · nouvelle partie', 4000)
    end
    classementChange()
    GFRedzoneTableau.sansAttendre(tableau)
end

local function endGame()
    S.phase = 'ended'
    S.endsAt = now() + Config.EndDelay
    TriggerEvent('gf:phase', { mode = 'redzone', phase = 'ended' }) -- journal local de la phase

    local r = ranking()
    local podium = {}
    for i = 1, math.min(3, #r) do
        podium[#podium + 1] = ('%d. %s (%d)'):format(i, GetPlayerName(r[i].src) or '?', r[i].p.kills)
    end
    local winner = r[1] and GetPlayerName(r[1].src) or '—'

    -- Statistiques persistantes (gf_stats) : vainqueur = premier du classement.
    local participants, topSrc = {}, r[1] and r[1].src
    for src in pairs(S.players) do
        participants[#participants + 1] = { src = src, won = src == topSrc }
    end
    TriggerEvent('gf:matchEnded', {
        mode = 'redzone',
        map = S.map and S.map.name or nil,
        participants = participants,
    })

    local victoire, textePodium = ('Victoire de %s !'):format(winner), table.concat(podium, '   ')
    eachPlayer(function(src)
        core:SetProtected(src, true)
        announce(src, victoire, textePodium, 8000)
        TriggerClientEvent('gf_ui:scoreboard_show', src, Config.EndDelay * 1000)
    end)
    -- Journal local : après gf:matchEnded, dans l'ordre du classement calculé.
    local rows = {}
    for _, e in ipairs(r) do
        rows[#rows + 1] = { name = GetPlayerName(e.src) or '?', kills = e.p.kills, deaths = e.p.deaths }
    end
    TriggerEvent('gf:matchResults', { mode = 'redzone', rows = rows })
    -- Renvoyer le tableau complet à tous, sans retrier les mêmes scores.
    GFRedzoneTableau.changer(tableau)
    GFRedzoneTableau.sansAttendre(tableau)
end

local function goIdle()
    S.phase = 'idle'
    S.endsAt = 0
    S.map, S.centre, S.classement = nil, nil, nil
    S.vitesses = {}
    TriggerEvent('gf:phase', { mode = 'redzone', phase = 'idle' }) -- journal local de la phase
end

-- ---------------------------------------------------------------- HUD & classement
local BADGE = { text = 'CHACUN POUR SOI', color = '#ff4d5e' }
local function sendHud()
    local remaining = math.max(S.endsAt - now(), 0)
    local classement = ranking()
    local title = 'Redzone · ' .. S.map.name
    for i, e in ipairs(classement) do
        if not e.left then
            -- Seul le chrono évolue tant que le classement reste valide.
            local p = e.p
            e.subtitle = ('Classement : %s / %d'):format(i == 1 and '1er' or (i .. 'e'), #classement)
            e.left = { label = 'Kills', value = p.kills, sub = ('Série : %d'):format(p.streak), color = '#3dff57' }
            e.right = { label = 'Morts', value = p.deaths, sub = ('K/D : %s'):format(kd(p)), color = '#bfc9c2' }
        end
        TriggerClientEvent('gf_ui:hud', e.src, {
            title = title, subtitle = S.phase == 'live' and e.subtitle or 'Nouvelle partie dans',
            timer = remaining, badge = BADGE, left = e.left, right = e.right,
        })
    end
end

local function readScoreboard()
    local rows, srcs = {}, {}
    for i, e in ipairs(ranking()) do
        local p = e.p
        rows[i] = { cells = { '#' .. i, GetPlayerName(e.src) or '?', p.kills, p.deaths, kd(p), p.best } }
        srcs[i] = e.src
    end
    return {
        title = 'Redzone · ' .. (S.map and S.map.name or 'Classement'),
        columns = { 'Rang', 'Joueur', 'Kills', 'Morts', 'K/D', 'Meilleure série' },
        rows = rows,
        srcs = srcs,
    }
end

-- joueurs : S.players, ou le seul joueur qui vient d'ouvrir son tableau.
local function sendScoreboard(joueurs)
    local envois = GFRedzoneTableau.envois(tableau, joueurs, GetGameTimer(), S.phase == 'ended', readScoreboard)
    for _, e in ipairs(envois) do TriggerClientEvent('gf_ui:scoreboard', e.src, e.data) end
end

local function refuserTableau(src, raison)
    if not RateLimit.autoriser(refusTableau, src, 1, 60000, GetGameTimer()) then return end
    print(('[gf_redzone] scoreboard refusé pour %s (id %d) : %s'):format(GetPlayerName(src) or '?', src, raison))
end

-- Le joueur ouvre ou ferme son tableau (touche du classement de gf_ui).
RegisterNetEvent('gf_redzone:scoreboard', function(ouvert)
    local src = source
    if type(ouvert) ~= 'boolean' then return refuserTableau(src, 'argument') end
    if not S.players[src] then return end
    -- Fermer ne coûte rien et arrête les envois complets : jamais refusé.
    local limite = Config.ScoreboardRateLimit
    if ouvert and not RateLimit.autoriser(demandesTableau, src, limite.max, limite.window, GetGameTimer()) then
        return refuserTableau(src, 'débit')
    end
    GFRedzoneTableau.ouvrir(tableau, src, ouvert)
    if ouvert then sendScoreboard({ [src] = true }) end
end)

AddEventHandler('playerDropped', function()
    local src = source
    RateLimit.oublier(demandesTableau, src)
    RateLimit.oublier(refusTableau, src)
end)

CreateThread(function()
    while true do
        Wait(1000)
        if S.phase == 'live' and now() >= S.endsAt then
            endGame()
        elseif S.phase == 'ended' and now() >= S.endsAt then
            if next(S.players) then startGame() else goIdle() end
        end
        if S.phase ~= 'idle' then
            sendHud()
            sendScoreboard(S.players)
        end
    end
end)

-- ---------------------------------------------------------------- Événements gf_core
AddEventHandler('gf:modeJoined', function(src, mode)
    if mode ~= 'redzone' then return end
    S.players[src] = { kills = 0, deaths = 0, streak = 0, best = 0 }
    classementChange()

    if S.phase == 'idle' then
        startGame()
        return
    end
    sendMap(src)
    spawnPlayer(src)
    announce(src, 'Redzone', (S.map and S.map.name or '') .. ' · rejoins la zone !', 3000)
    core:Notify(src, 'Prends ta voiture au point véhicule (E), roule jusqu\'à la zone rouge, F pour sortir. On ne peut tirer que DANS la zone. Console (F8) : lobby pour quitter.')
end)

AddEventHandler('gf:modeLeft', function(src, mode)
    if mode ~= 'redzone' or not S.players[src] then return end
    S.players[src] = nil
    S.vitesses[src] = nil
    classementChange()
    GFRedzoneTableau.oublier(tableau, src)
    if GetPlayerName(src) then TriggerClientEvent('gf_redzone:clear', src) end
    if next(S.players) == nil then goIdle() end
end)

AddEventHandler('gf:playerKilled', function(victim, killer, weapon, mode, depart)
    if mode ~= 'redzone' then return end
    local v = S.players[victim]
    if not v then return end

    v.deaths = v.deaths + 1
    v.streak = 0

    local k = killer and S.players[killer]
    local credited = false
    if k and S.phase == 'live' and insideZone(killer, Config.KillZoneMargin) then
        credited = true
        k.kills = k.kills + 1
        k.streak = k.streak + 1
        if k.streak > k.best then k.best = k.streak end
        if Config.HealOnKill then
            TriggerClientEvent('gf_redzone:heal', killer)
            TriggerEvent('gf:healGranted', killer)
        end
        for _, n in ipairs(Config.StreakAnnounces) do
            if k.streak == n then
                local serie = ('%s : %d kills d\'affilée !'):format(GetPlayerName(killer), n)
                eachPlayer(function(src)
                    announce(src, serie, nil, 3000)
                end)
            end
        end
    end
    TriggerEvent('gf:modeKill', { mode = 'redzone', victim = victim, killer = credited and killer or false })
    classementChange()
    -- Départ voulu : le joueur quitte la redzone, aucune réapparition programmée (SEC-21).
    if depart then return end

    SetTimeout(Config.RespawnDelay * 1000, function()
        if not S.players[victim] then return end
        -- La killcam peut prolonger l'attente après coup (clip vidéo reçu en
        -- retard) : on relit RemainingMs jusqu'à zéro au lieu d'armer un seul
        -- délai, sinon la victime réapparaît pendant la lecture.
        if GetResourceState('gf_killcam') == 'started' then
            local limite = GetGameTimer() + 30000
            while S.players[victim] and GetGameTimer() < limite do
                local ok, reste = pcall(function()
                    return exports.gf_killcam:RemainingMs(victim)
                end)
                if not ok or type(reste) ~= 'number' or reste <= 0 then break end
                Wait(100)
            end
            if not S.players[victim] then return end
        end
        spawnPlayer(victim)
    end)
end)

AddEventHandler('onResourceStop', function(res)
    if res == 'gf_core' then
        S.players = {}
        S.vitesses = {}
        goIdle()
    end
end)

AddEventHandler('onResourceStart', function(res)
    if res ~= GetCurrentResourceName() then return end
    for _, id in ipairs(GetPlayers()) do
        local src = tonumber(id)
        if core:GetMode(src) == 'redzone' then core:SetMode(src, 'lobby') end
    end
end)

-- ---------------------------------------------------------------- Commandes admin
-- /endgame : termine la partie en cours (classement puis map suivante)
RegisterCommand('endgame', function(src)
    if not core:Peut(src, 'partie') then
        core:Notify(src, ADMIN_REQUIS)
        return
    end
    if S.phase == 'live' then
        endGame()
        if GetResourceState('gf_admin') == 'started' then
            pcall(function() exports.gf_admin:LogAction(src, 'endgame', nil, 'mode=redzone') end)
        end
    end
end, false)

-- /nextmap : passe directement à la map suivante
RegisterCommand('nextmap', function(src)
    if not core:Peut(src, 'partie') then
        core:Notify(src, ADMIN_REQUIS)
        return
    end
    if next(S.players) then
        startGame()
        if GetResourceState('gf_admin') == 'started' then
            pcall(function() exports.gf_admin:LogAction(src, 'nextmap', nil, 'mode=redzone') end)
        end
    end
end, false)
