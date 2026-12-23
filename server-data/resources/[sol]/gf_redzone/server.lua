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
    manche = 0,
    ordre = 0,       -- position de l’inscription, indépendante de la route moteur
    players = {},    -- [uid] = participation confirmée
    contacts = {},   -- [route] = participation ou entrée en attente du registre
    map = nil,       -- map en cours { name, center{x,y,z}, radius, spawns{} }
    mapIndex = 0,
    endsAt = 0,
    spawnCursor = 0,
    classement = nil, -- tri partagé par le HUD, le tableau et le podium
}

-- Tableau des scores : qui le reçoit et quand (tableau.lua).
local tableau = GFRedzoneTableau.nouveau(Config.Scoreboard)
local V, P = GfVisites, GfParticipants

local function now() return os.time() end

local function eachPlayer(fn)
    for _, p in pairs(S.players) do
        if P.presente(p.route, p.visite) then fn(p.route) end
    end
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

local A = V.redzone(S, sendMap, announce)

-- ---------------------------------------------------------------- Zone
local function distToZone(src, ped)
    ped = ped or GetPlayerPed(src)
    if not ped or ped == 0 or not S.map then return math.huge end
    -- L'entité peut disparaître entre les deux lectures. Un échantillon
    -- absent ne doit pas arrêter la mesure des autres joueurs.
    local ok, p = pcall(GetEntityCoords, ped)
    if not ok or (type(p) ~= 'vector3' and type(p) ~= 'table')
        or type(p.x) ~= 'number' or type(p.y) ~= 'number' then return math.huge end
    local distance = #(vector2(p.x, p.y) - S.centre) - S.map.radius
    return distance < math.huge and distance or math.huge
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
    for _, p in pairs(S.players) do
        local d = A.active(p) and distToZone(p.route) or math.huge
        local e = p.vitesse
        if d == math.huge then
            p.vitesse = nil
        elseif not e then
            p.vitesse = { dist = d, at = maintenant, vitesse = 0.0 }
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
local function enJeu(p)
    return S.phase == 'live' and A.active(p) and not p.attente and not p.ordreApparition
end

local function allowDamage(sender, victim)
    -- Le cœur contrôle déjà le délai d'un tir parti juste avant la mort.
    -- Une nouvelle apparition en cours termine en revanche cette fenêtre.
    local tireur = S.contacts[sender]
    if S.phase ~= 'live' or not A.active(tireur) or tireur.ordreApparition then return false end
    local ped = GetPlayerPed(sender)
    if ped == 0 or GetVehiclePedIsIn(ped, false) ~= 0 then return false end
    -- Même règle que le client (regles.lua) : la tolérance ne porte que sur le
    -- tireur ; la victime doit être dedans, avec une marge qui suit sa vitesse.
    if not GFRedzoneRegles.tireurDansZone(distToZone(sender, ped), GFRedzoneRegles.MARGE_TIREUR_SERVEUR) then return false end
    local joueur = S.contacts[victim]
    if not enJeu(joueur) then return false end
    local v = joueur.vitesse
    return GFRedzoneRegles.victimeTouchable(distToZone(victim), v and v.vitesse or 0.0)
end

local function canChangeWeapons(src)
    local p = S.contacts[src]
    if not enJeu(p) then return false end
    -- Même marge que celle du tireur : hors de la zone, on peut changer d'armes.
    local ped = GetPlayerPed(src)
    local distance = distToZone(src, ped)
    return distance < math.huge and distance > GFRedzoneRegles.MARGE_TIREUR_SERVEUR
end

exports('CanChangeWeapons', canChangeWeapons)

AddEventHandler('gf_inventory:selectionChanged', function(src)
    local p = S.contacts[src]
    if not A.active(p) then return end
    local vie, visite = p.vie, p.visite
    local function memeVie()
        return p.vie == vie and p.visite == visite and S.contacts[src] == p
    end
    if core:GetMode(src) ~= 'redzone' or not memeVie() or not A.active(p) then return end
    if not canChangeWeapons(src) then
        core:Notify(src, 'Équipement enregistré : il sera appliqué à ta prochaine apparition.')
        return
    end
    -- Le joueur peut franchir la limite pendant la lecture du casier.
    core:UpdateWeapons(src, nil, function() return memeVie() and canChangeWeapons(src) end)
end)

-- Appelé par gf_core pour chaque tir : on ne peut toucher / être touché que dans la zone
exports('AllowDamage', allowDamage)

local function abandonner(raison)
    if S.phase ~= 'live' then return end
    S.phase = 'idle'
    TriggerEvent('gf:matchAborted', { mode = 'redzone', map = S.map.name, raison = raison })
end

local function classementChange()
    S.classement = nil
    GFRedzoneTableau.changer(tableau)
end

local function goIdle()
    abandonner('vide')
    S.phase = 'idle'
    S.endsAt = 0
    S.map, S.finale, S.centre, S.classement = nil, nil, nil, nil
    TriggerEvent('gf:phase', { mode = 'redzone', phase = 'idle' }) -- journal local de la phase
end

local function retirer(p, remplacement)
    local src, v = p.route, p.visite
    if S.contacts[src] ~= p then return end
    S.contacts[src] = nil
    if not v then return end
    A.annuler(p)
    S.players[v.uid] = nil
    classementChange()
    GFRedzoneTableau.oublier(tableau, v.compte)
    for i, ligne in ipairs(S.finale or {}) do
        if ligne.p == p then table.remove(S.finale, i) break end
    end
    if remplacement then
        TriggerEvent('gf:participationRetiree', { mode = 'redzone', joueur = v })
    elseif P.presente(src, v) and GetPlayerName(src) then TriggerClientEvent('gf_redzone:clear', src) end
    if not next(S.players) then goIdle() end
end

-- Le classement suit le compte. La correspondance avec les adresses de
-- transport est reconstruite pour le seul envoi en cours.
local function destinataires()
    local routes = {}
    for _, p in pairs(S.players) do
        local v, src = p.visite, p.route
        local statut = P.statut(src, v)
        if statut == false then
            retirer(p, true)
        else
            local visible = statut == true
            if visible then routes[v.compte] = src end
            if p.visible ~= visible then
                GFRedzoneTableau.oublier(tableau, v.compte)
                p.visible = visible
                classementChange()
            end
        end
    end
    return routes
end

local function ranking()
    if S.classement then return S.classement end
    local list = {}
    for _, p in pairs(S.players) do
        if p.visible then list[#list + 1] = { p = p } end
    end
    table.sort(list, GFRedzoneTableau.comparer)
    S.classement = list
    return list
end

-- ---------------------------------------------------------------- Déroulement
local function startGame(autorisee)
    destinataires()
    if not next(S.players) then return end
    local avant, phase = S.manche, S.phase
    local cartes = mapList()
    if avant ~= S.manche or S.phase ~= phase or not next(S.players) or (autorisee and not autorisee()) then return end
    abandonner('rotation')
    S.manche, S.finale = S.manche + 1, nil
    S.mapIndex = S.mapIndex % #cartes + 1
    S.map = cartes[S.mapIndex]
    S.centre = vector2(S.map.center.x, S.map.center.y)
    S.phase = 'live'
    S.endsAt = now() + Config.GameDuration
    S.spawnCursor = 0

    -- Figer les destinataires et remettre les scores à zéro avant qu'un
    -- premier joueur ne suspende la rotation dans le casier.
    local joueurs, ordres = {}, {}
    for _, p in pairs(S.players) do
        local fiche = P.confirmer(p.route, p.visite)
        if fiche then joueurs[#joueurs + 1] = fiche end
        p.kills, p.deaths, p.streak, p.best = 0, 0, 0, 0
        ordres[#ordres + 1] = { p = p, ordre = A.preparer(p, 'rotation') }
    end
    classementChange()
    GFRedzoneTableau.sansAttendre(tableau)
    TriggerEvent('gf:matchStarted', { mode = 'redzone', map = S.map.name, joueurs = joueurs })
    TriggerEvent('gf:phase', { mode = 'redzone', phase = 'live' })
    for _, e in ipairs(ordres) do A.livrer(e.p, e.ordre) end
    return true
end

local function endGame()
    destinataires()
    if not next(S.players) then return end
    S.phase = 'ended'
    for _, p in pairs(S.players) do A.annuler(p) end
    S.endsAt = now() + Config.EndDelay
    TriggerEvent('gf:phase', { mode = 'redzone', phase = 'ended' }) -- journal local de la phase

    local participants, podium, rows = {}, {}, {}
    -- Un seul tri pour la victoire et le tableau final, y compris à égalité.
    S.finale = GFRedzoneTableau.bilan(ranking(), S.players)
    for rang, e in ipairs(S.finale) do
        local p = e.fiche
        p.won = rang == 1
        participants[rang] = p
        if rang <= 3 then podium[rang] = ('%d. %s (%d)'):format(rang, p.nom, e.p.kills) end
        rows[rang] = { name = p.nom, kills = e.p.kills, deaths = e.p.deaths }
    end
    local winner = participants[1] and participants[1].nom or '—'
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
    TriggerEvent('gf:matchResults', { mode = 'redzone', rows = rows })
    -- Renvoyer le tableau complet à tous, sans retrier les mêmes scores.
    GFRedzoneTableau.changer(tableau)
    GFRedzoneTableau.sansAttendre(tableau)
end

-- ---------------------------------------------------------------- HUD & classement
local BADGE = { text = 'CHACUN POUR SOI', color = '#ff4d5e' }
local function sendHud()
    if S.phase == 'idle' then return end
    local remaining = math.max(S.endsAt - now(), 0)
    local classement = ranking()
    local title = 'Redzone · ' .. S.map.name
    for i, e in ipairs(classement) do
        if not e.left then
            -- Seul le chrono évolue tant que le classement reste valide.
            local p = e.p
            e.subtitle = ('Classement : %s / %d'):format(i == 1 and '1er' or (i .. 'e'), #classement)
            e.left = { label = 'Kills', value = p.kills, sub = ('Série : %d'):format(p.streak), color = '#3dff57' }
            e.right = { label = 'Morts', value = p.deaths, sub = ('K/D : %s'):format(GFRedzoneTableau.kd(p)), color = '#bfc9c2' }
        end
        TriggerClientEvent('gf_ui:hud', e.p.route, {
            title = title, subtitle = S.phase == 'live' and e.subtitle or 'Nouvelle partie dans',
            timer = remaining, badge = BADGE, left = e.left, right = e.right,
        })
    end
end

local function readScoreboard() return GFRedzoneTableau.lignes(S.finale or ranking(), S.map) end

-- Les routes sont résolues pour cet envoi uniquement.
local function sendScoreboard(joueurs)
    local envois = GFRedzoneTableau.envois(tableau, joueurs, GetGameTimer(), S.phase == 'ended', readScoreboard)
    for _, e in ipairs(envois) do TriggerClientEvent('gf_ui:scoreboard', joueurs[e.compte], e.data) end
end

local function refuserTableau(v, raison)
    if not RateLimit.autoriser(v, 'refusTableau', 1, 60000, GetGameTimer()) then return end
    print(('[gf_redzone] scoreboard refusé pour %s (UID %s) : %s'):format(GetPlayerName(v.route) or '?', v.uid, raison))
end

-- Le joueur ouvre ou ferme son tableau (touche du classement de gf_ui).
RegisterNetEvent('gf_redzone:scoreboard', function(ouvert)
    local src = tonumber(source)
    -- Une demande peut précéder la confirmation du nouveau jeton.
    -- Garder le compteur de l'ancienne fiche jusqu'à sessionRouverte.
    local p, ancien = S.contacts[src], V.contact(src)
    if p and not A.active(p) then return end
    if ancien and ancien.reprise then
        local visite = P.capturer(src)
        if not visite or (visite.compte == ancien.compte and visite.uid == ancien.uid) then return end
    end
    local v = V.lire(src)
    if not v then return end
    if type(ouvert) ~= 'boolean' then return refuserTableau(v, 'argument') end
    if not p then return end
    -- Fermer ne coûte rien et arrête les envois complets, même après une rafale.
    local limite = Config.ScoreboardRateLimit
    if ouvert and not RateLimit.autoriser(v, 'demandesTableau', limite.max, limite.window, GetGameTimer()) then
        return refuserTableau(v, 'débit')
    end
    if ouvert then destinataires() end
    GFRedzoneTableau.ouvrir(tableau, v.compte, ouvert)
    if ouvert then sendScoreboard({ [v.compte] = src }) end
end)

AddEventHandler('playerDropped', function() V.depart(tonumber(source)) end)

CreateThread(function()
    while true do
        Wait(1000)
        if S.phase == 'live' and now() >= S.endsAt then
            endGame()
        elseif S.phase == 'ended' and now() >= S.endsAt then
            if next(S.players) then startGame() else goIdle() end
        end
        if S.phase ~= 'idle' then
            local routes = destinataires()
            sendHud()
            sendScoreboard(routes)
        end
    end
end)

local function session(src)
    if GetResourceState('gf_db') ~= 'started' then return end
    local ok, compte, jeton = pcall(function() return exports.gf_db:Session(src) end)
    if ok then return compte, jeton end
end

-- ---------------------------------------------------------------- Événements gf_core
local function inscrire(src, visite)
    local autre = S.players[visite.uid]
    if autre then
        if P.statut(autre.route, autre.visite) ~= false then
            return A.attendrePlace(src, visite, inscrire)
        end
        retirer(autre, true)
    end
    S.ordre = S.ordre + 1
    local p = { route = src, visite = visite, ordre = S.ordre, kills = 0, deaths = 0, streak = 0, best = 0 }
    S.players[visite.uid], S.contacts[src] = p, p
    classementChange()
    if S.phase == 'idle' then startGame() else A.livrer(p, A.preparer(p, 'entree')) end
end

AddEventHandler('gf:modeJoined', function(src, mode)
    if mode ~= 'redzone' then return end
    local p = S.contacts[src]
    if p and p.visite then
        if P.statut(src, p.visite) ~= false then return end
        retirer(p, true)
    end
    local visite = P.capturer(src)
    if visite then
        inscrire(src, visite)
    else
        -- Aucune statistique, vie ou arme sans identité. Ne garder que
        -- l'adresse à vérifier après la remise en marche du registre.
        S.contacts[src] = { route = src }
    end
end)

AddEventHandler('gf:modeLeft', function(src, mode)
    local p = S.contacts[src]
    if mode == 'redzone' and p then retirer(p, p.visite and P.statut(src, p.visite) == false) end
end)

AddEventHandler('gf_db:sessionRouverte', function(src, compte, jeton)
    if V.contact(src) then
        local v, avant = V.rouvrir(src, compte, jeton)
        if avant then v.demandesTableau, v.refusTableau = avant.demandesTableau, avant.refusTableau end
    end
    local p = S.contacts[src]
    if not p then return end
    local visite = P.capturer(src)
    if not visite or visite.compte ~= compte or visite.jeton ~= jeton then return end
    if not p.visite then
        local r = p.reservation
        if r and (r.compte ~= compte or r.uid ~= visite.uid) then return end
        if core:GetMode(src) == 'redzone' and S.contacts[src] == p and P.presente(src, visite) then inscrire(src, visite) end
        return
    end
    if p.visite.compte ~= compte or p.visite.uid ~= visite.uid or p.visite.jeton == jeton then return end
    p.visite, p.visible, p.vitesse = visite, nil, nil
    classementChange()
    if p.ordreApparition then
        A.livrer(p, p.ordreApparition)
    elseif p.attente and S.phase == 'live' then
        A.programmerRetour(p)
    elseif S.phase == 'ended' then
        core:SetProtected(src, true)
    end
end)

AddEventHandler('gf:playerKilled', function(victim, killer, weapon, mode, depart)
    if mode ~= 'redzone' or S.phase ~= 'live' then return end
    local v = S.contacts[victim]
    if not v or not v.visite or (v.ordreApparition and v.ordreApparition.ancienneVie) then return end
    local cible = P.confirmer(victim, v.visite)
    if cible == false then return end
    A.annuler(v)

    if cible then
        v.deaths = v.deaths + 1
        v.streak = 0
    end

    local k = S.contacts[killer]
    local credited = false
    local tireur = k and killer ~= victim and P.confirmer(killer, k.visite)
    if cible and tireur and S.phase == 'live' and insideZone(killer, Config.KillZoneMargin) then
        credited = tireur
        k.kills = k.kills + 1
        k.streak = k.streak + 1
        if k.streak > k.best then k.best = k.streak end
        if Config.HealOnKill and A.active(k) then
            TriggerClientEvent('gf_redzone:heal', killer)
            TriggerEvent('gf:healGranted', killer)
        end
        for _, n in ipairs(Config.StreakAnnounces) do
            if k.streak == n then
                local serie = ('%s : %d kills d\'affilée !'):format(tireur.nom, n)
                eachPlayer(function(src)
                    announce(src, serie, nil, 3000)
                end)
            end
        end
    end
    if cible then TriggerEvent('gf:modeKill', { mode = 'redzone', victim = cible, killer = credited }) end
    classementChange()
    -- Départ voulu : le joueur quitte la redzone, aucune réapparition programmée (SEC-21).
    if depart then return end

    A.programmerRetour(v)
end)

AddEventHandler('onResourceStop', function(res)
    if res == 'gf_core' or res == GetCurrentResourceName() then
        abandonner('arrêt')
        S.players, S.contacts = {}, {}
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
local function autorise(src)
    local compte, jeton = session(src)
    if src ~= 0 and not jeton then return end
    local avant, phase = S.manche, S.phase
    local function present()
        if src == 0 then return true end
        local id, visite = session(src)
        return id == compte and visite == jeton
    end
    local accord = core:Peut(src, 'partie')
    if not present() or avant ~= S.manche or S.phase ~= phase then return end
    if not accord then core:Notify(src, ADMIN_REQUIS) return end
    return present
end

-- /endgame : termine la partie en cours (classement puis map suivante)
RegisterCommand('endgame', function(src)
    local present = autorise(src)
    if present and S.phase == 'live' then
        endGame()
        if present() and GetResourceState('gf_admin') == 'started' then
            pcall(function() exports.gf_admin:LogAction(src, 'endgame', nil, 'mode=redzone') end)
        end
    end
end, false)

-- /nextmap : passe directement à la map suivante
RegisterCommand('nextmap', function(src)
    local present = autorise(src)
    if present and startGame(present) and present() and GetResourceState('gf_admin') == 'started' then
        pcall(function() exports.gf_admin:LogAction(src, 'nextmap', nil, 'mode=redzone') end)
    end
end, false)
