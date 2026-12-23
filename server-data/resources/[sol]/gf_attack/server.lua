-- =============================================================================
--  gf_attack - SERVEUR (exécution des effets rendus par rules.lua)
--
--  AttackRules décide des règles. Ce module exécute ses effets côté FiveM.
-- =============================================================================

local core = exports.gf_core

local ADMIN_REQUIS = 'Réservé aux administrateurs. Ouvre la console (F8) et tape whoami pour voir ton identifiant.'
-- SEUL point de conversion des secondes (Config) vers les millisecondes (règles).
local CONFIG_MANCHES = {
    PlayersToStart = Config.PlayersToStart,
    MaxPlayers = Config.MaxPlayers,
    WinRounds = Config.WinRounds,
    SwapSidesEveryRound = Config.SwapSidesEveryRound,
    SelectTimeMs = Config.SelectTime * 1000,
    PlacementTimeMs = Config.PlacementTime * 1000,
    RoundTimeMs = Config.RoundTime * 1000,
    MaxPauseMs = Config.MaxPauseEnabled and (Config.MaxPauseTime or 0) * 1000 or 0,
    EndDelayMs = Config.EndDelay * 1000,
    MatchEndDelayMs = Config.MatchEndDelay * 1000,
}
local PHASES = { waiting = 'En attente de joueurs', select = 'Choix des armes', place = 'Placement', live = 'Combat', ended = 'Fin de manche' }
local parties = {}
local V, L = GfAttackVisites, GfAttackVisites.livraisons
local function nouvellePartie(bucket)
local etat = AttackRules.nouveau(CONFIG_MANCHES, math.random)

local partie = { bucket = bucket, reservations = {}, etat = etat, etape = {} }
local bilan = GfAttackBilan.nouveau(etat, bucket)
local classementSale = false
-- Cap (heading GTA) pour regarder du point (x,y) vers (tx,ty)
local function headingTo(x, y, tx, ty)
    return (math.deg(math.atan(-(tx - x), ty - y)) + 360.0) % 360.0
end
-- Une map = { name, points{ {x,y,z} }, attackSpawn{x,y,z,h}, defenseSpawn{x,y,z,h} }
-- On y ajoute center (centre) et radius (rayon englobant) pour l'affichage.
local function finalizeMap(m)
    local x, y, z = 0.0, 0.0, 0.0
    for _, p in ipairs(m.points) do x, y, z = x + p.x, y + p.y, z + p.z end
    local n = #m.points
    local c = { x = x / n, y = y / n, z = z / n }
    local r = 0.0
    for _, p in ipairs(m.points) do
        local d = math.sqrt((p.x - c.x) ^ 2 + (p.y - c.y) ^ 2)
        if d > r then r = d end
    end
    m.center, m.radius = c, r
    return m
end
-- Zone de secours (config_serveur.lua, cercle) -> polygone à 16 côtés
local function fallbackMap(z)
    local c = z.center
    local points = {}
    for i = 0, 15 do
        local a = i / 16 * 2 * math.pi
        points[#points + 1] = { x = c.x + math.cos(a) * z.radius, y = c.y + math.sin(a) * z.radius, z = c.z }
    end
    local rad = math.rad(z.attackFrom or 0)
    local d = z.radius + Config.AttackSpawnDistance
    local ax, ay = c.x + math.sin(rad) * d, c.y + math.cos(rad) * d
    return {
        name = z.name,
        points = points,
        attackSpawn = { x = ax, y = ay, z = c.z, h = headingTo(ax, ay, c.x, c.y) },
        defenseSpawn = { x = c.x, y = c.y, z = c.z, h = 0.0 },
    }
end
local function mapList()
    local ok, maps = pcall(function() return exports.gf_maps:GetActiveMaps('attack') end)
    if ok and type(maps) == 'table' and #maps > 0 then return maps end
    local list = {}
    for _, z in ipairs(Config.Zones) do list[#list + 1] = fallbackMap(z) end
    return list
end

local currentMap = nil
local zoneIndex = 1
local function loadMap(index)
    local list = mapList()
    zoneIndex = ((index - 1) % #list) + 1
    currentMap = finalizeMap(list[zoneIndex])
end
-- Identifiant stable d'une carte pour le vote du lobby : les maps de gf_maps
-- ont un id, les zones de secours de config_serveur.lua n'en ont pas (secours_N).
local function choiceId(m, i)
    if type(m) == 'table' and type(m.id) == 'string' and m.id ~= '' then return m.id end
    return 'secours_' .. i
end

-- Une partie publique reçoit directement la carte votée dans SetNextMap.
if bucket == Config.Bucket then loadMap(zoneIndex) end
local function zone() return currentMap end
-- Même contour que celui utilisé par le client pour les limites de la zone.
local function attackerInZone()
    for uid, team in pairs(etat.equipes) do
        if team == etat.attaquants and etat.vivants[uid] then
            local ped = GetPlayerPed(etat.stats[uid].place.route)
            if ped ~= 0 then
                local pos = GetEntityCoords(ped)
                if AttackChrono.dansContour(zone().points, pos.x, pos.y) then return true end
            end
        end
    end
    return false
end
-- Affichage du camp adverse : purement dérivé de etat.attaquants.
local function defenders()
    return etat.attaquants == 'A' and 'B' or 'A'
end
local function eachPlayer(fn)
    if V.parcourir(etat, fn) then classementSale = true end
end
local function announce(src, title, sub, ms)
    TriggerClientEvent('gf_ui:announce', src, { title = title, subtitle = sub, duration = ms or 4000 })
end
local function announceAll(title, sub, ms)
    eachPlayer(function(src) announce(src, title, sub, ms) end)
end
-- Rang du joueur dans son équipe (1, 2, 3...) pour ranger les voitures
local function slotOf(uid)
    local t, rang = etat.equipes[uid], 1
    for s, tm in pairs(etat.equipes) do if tm == t and etat.stats[s].ordre < etat.stats[uid].ordre then rang = rang + 1 end end
    return rang
end
-- Position d'apparition de l'équipe, en formation, tournée vers la zone.
--  - en voiture : rangées de Config.VehicleColumns voitures côte à côte,
--    serrées mais sans se chevaucher, les rangées suivantes derrière ;
--  - à pied : un groupe compact (1 joueur au centre, puis des anneaux de 6,
--    12, 18... joueurs autour), chacun à sa place.
local function spawnPos(uid, inVehicle)
    local z = zone()
    local sp = AttackRules.roleEquipe(etat, etat.equipes[uid]) == 'defense' and z.defenseSpawn or z.attackSpawn
    local h = math.rad(headingTo(sp.x, sp.y, z.center.x, z.center.y))
    local fx, fy = -math.sin(h), math.cos(h)   -- vers l'avant (la zone)
    local rx, ry = math.cos(h), math.sin(h)    -- vers le côté
    local i = slotOf(uid) - 1
    local side, back = 0.0, 0.0

    if inVehicle then
        local cols = Config.VehicleColumns
        local col, row = i % cols, math.floor(i / cols)
        side = (col - (cols - 1) / 2) * Config.VehicleSideSpacing
        back = row * Config.VehicleRowSpacing
    elseif i > 0 then
        local ring, idx, ringSize = 1, i - 1, 6
        while idx >= ringSize do
            idx, ring = idx - ringSize, ring + 1
            ringSize = 6 * ring
        end
        local a = idx / ringSize * 2 * math.pi
        side = math.cos(a) * ring * Config.FootSpacing
        back = math.sin(a) * ring * Config.FootSpacing
    end

    local x = sp.x + rx * side - fx * back
    local y = sp.y + ry * side - fy * back
    return x, y, sp.z, math.deg(h) % 360.0
end
-- opts : vehicle (bool), freeze, protected, weapons (bool : armes choisies)
local function spawnRole(p, opts, actuelle)
    local uid, src = p.visite.uid, p.route
    local inVehicle = opts.vehicle and AttackRules.roleDe(etat, uid) == 'attack'
    local x, y, z, h = spawnPos(uid, inVehicle)
    local weapons
    if opts.weapons then
        local choix = core:ResolveSelection(src, p.choix)
        if not actuelle() then return false end
        weapons = core:BuildWeaponList(choix, src)
        if not actuelle() then return false end
    end
    L.apparition(p, {
        x = x, y = y, z = z, heading = h,
        -- Seuls les attaquants ont une voiture. Les défenseurs sont à pied.
        vehicle = inVehicle and Config.Vehicle or nil,
        weapons = weapons, armour = weapons and core:GetSelectionSettings().armour or nil,
        freeze = opts.freeze, protected = opts.protected,
    })
end
local function toSpectator(p, actuelle)
    local c = zone().center
    -- keepVehicle : la voiture du joueur mort reste dans la manche
    L.apparition(p, { x = c.x, y = c.y, z = c.z + 45.0, heading = 0.0, spectator = true, keepVehicle = true })
    if not actuelle() then return end
    TriggerEvent('gf:spectating', p.route, true) -- après l'apparition, qui remet le joueur en jeu pour gf_audit
    TriggerClientEvent('gf_attack:spectate', p.route, true)
end
local function sendZone(src)
    local z = zone()
    TriggerClientEvent('gf_attack:zone', src, {
        name = z.name,
        points = z.points,
        center = z.center,
        radius = z.radius,
        defenders = defenders(),
        phase = etat.phase,
        damage = Config.OutOfZoneDamage,
        colors = { A = Config.Teams.A.color, B = Config.Teams.B.color },
    })
end
local function sendZoneAll() eachPlayer(sendZone) end
local function sendHud()
    local remaining = etat.echeance > 0 and math.max(math.ceil((etat.echeance - GetGameTimer()) / 1000), 0) or nil
    local totals, alive = { A = 0, B = 0 }, { A = 0, B = 0 }
    for uid, t in pairs(etat.equipes) do
        totals[t] = totals[t] + 1
        if etat.vivants[uid] then alive[t] = alive[t] + 1 end
    end
    local function side(t)
        local role = AttackRules.roleEquipe(etat, t) == 'attack' and 'Attaque' or 'Défense'
        return {
            label = ('%s · %s'):format(Config.Teams[t].label, role),
            value = etat.score[t],
            sub = ('%d / %d en vie'):format(alive[t], totals[t]),
            color = Config.Teams[t].color,
        }
    end
    local left, right = side('A'), side('B')
    local subtitle = ('%s  •  %s  •  Premier à %d manches gagnées'):format(zone().name, PHASES[etat.phase], Config.WinRounds)
    if etat.phase == 'live' and etat.chronoEnPause then
        subtitle = subtitle .. '  •  Chrono en pause'
    end
    if etat.phase == 'waiting' then
        subtitle = ('%s  •  En attente : %d / %d joueurs'):format(
            zone().name, totals.A + totals.B, Config.PlayersToStart)
    end

    -- Une vue par équipe et statut pour ce tic, sans partage entre parties.
    local title = etat.manche > 0 and ('Attaque de zone · Manche %d'):format(etat.manche) or 'Attaque de zone'
    local views = {}
    eachPlayer(function(src, t, _, uid)
        local dead = etat.phase == 'live' and etat.vivants[uid] == false
        local key = dead and t .. '-' or t
        if not views[key] then
            local label = AttackRules.roleEquipe(etat, t) == 'attack' and 'TU ATTAQUES' or 'TU DÉFENDS'
            views[key] = { title = title, subtitle = subtitle, timer = remaining, left = left, right = right,
                badge = { text = label .. (dead and ' · ÉLIMINÉ' or ''), color = Config.Teams[t].color } }
        end
        TriggerClientEvent('gf_ui:hud', src, views[key])
    end)
end
-- Chaque partie a son propre bucket. Une voiture
-- abandonnée peut ne plus être suivie par gf_core ou avoir changé de propriétaire.
local function nettoyerVehicules()
    eachPlayer(function(src) core:DeleteVehicle(src, bucket) end)
    for _, veh in ipairs(GetAllVehicles()) do
        if DoesEntityExist(veh) and GetEntityRoutingBucket(veh) == bucket then
            DeleteEntity(veh)
        end
    end
end
-- Le serveur interprète les effets rendus par AttackRules, dans leur ordre.
local executer
local function appliquer(e, p, actuelle, victime, tueur)
    local src = p and p.route
    if e.type == 'phase' then
        -- Journal local des phases : la première manche marque le début du match.
        if e.phase == 'select' and etat.manche == 1 then
            V.liberer(partie)
            GfAttackBilan.debut(bilan, zone().name)
        end
        TriggerEvent('gf:phase', { mode = 'attack', instance = bucket, forced = bilan.essai, phase = e.phase, manche = etat.manche })
        sendZoneAll()
    elseif e.type == 'equipe' then
        -- La radio lit l'équipe de gf_core après sa mise à jour côté serveur.
        core:SetTeam(src, e.equipe)
        TriggerEvent('gf_attack:radioTeam', src, e.equipe, bucket)
    elseif e.type == 'vivant' then
        if GetPlayerName(src) then
            Player(src).state:set('gf_alive', e.vivant and true or false, true)
        end
    elseif e.type == 'apparition' then
        if e.mode == 'select' then
            return spawnRole(p, { vehicle = true, freeze = true, protected = true }, actuelle)
        elseif e.mode == 'place' then
            return spawnRole(p, { vehicle = true, weapons = true, protected = true }, actuelle)
        elseif e.mode == 'combat' then
            return spawnRole(p, { weapons = true, protected = false }, actuelle)
        elseif e.mode == 'attente' then
            return spawnRole(p, { protected = true }, actuelle)
        end
    elseif e.type == 'spectateur' then
        toSpectator(p, actuelle)
    elseif e.type == 'menuArmes' then
        return L.menu(p, actuelle)
    elseif e.type == 'fermerMenuArmes' then
        TriggerClientEvent('gf_ui:loadout_close', src)
    elseif e.type == 'objets' then
        L.objets(p, e.action)
    elseif e.type == 'armes' then
        return L.armer(p, actuelle)
    elseif e.type == 'degeler' then
        core:Freeze(src, false)
    elseif e.type == 'protection' then
        if not e.protege and p.placement == p.vie and etat.phase == 'live' then
            -- La lecture du casier pour le retour en préparation est
            -- encore en cours. Repartir des règles du combat, sans gel.
            executer({
                { type = 'apparition', mode = 'combat', uid = e.uid },
                { type = 'objets', action = 'reset', uid = e.uid },
                { type = 'zone', uid = e.uid },
            })
        else
            core:SetProtected(src, e.protege)
        end
    elseif e.type == 'notifier' then
        if e.modele == 'rejoint' then
            core:Notify(src, ("Tu rejoins l'%s. Ouvre la console (F8) et tape lobby pour quitter."):format(Config.Teams[e.equipe].label))
        elseif e.modele == 'equilibrage' then
            -- Une escouade entière est déplacée : le message s'adresse au groupe.
            if e.escouade then
                core:Notify(src, ("Équilibrage : ton escouade passe dans l'%s"):format(Config.Teams[e.equipe].label))
            else
                core:Notify(src, ("Équilibrage : tu passes dans l'%s"):format(Config.Teams[e.equipe].label))
            end
        end
    elseif e.type == 'annonce' then
        if e.modele == 'debutManche' then
            local roleText = e.role == 'attack'
                and ('Tu ATTAQUES : ' .. zone().name) or ('Tu DÉFENDS : ' .. zone().name)
            if e.changementDeCamp then
                announce(src, 'CHANGEMENT DE CAMP', ('Manche %d  ·  %s'):format(e.manche, roleText), e.dureeMs)
            else
                announce(src, ('Manche %d'):format(e.manche), roleText, e.dureeMs)
            end
        elseif e.modele == 'debutMancheTest' then
            announceAll(('Manche %d (test)'):format(e.manche),
                'Une équipe est vide : la manche se termine au chrono', e.dureeMs)
        elseif e.modele == 'placement' then
            announce(src, 'Placement', e.role == 'attack'
                and ('Zone fermée pendant %d s : prépare ton attaque'):format(e.secondes)
                or ('%d s pour te placer dans la zone'):format(e.secondes), e.dureeMs)
        elseif e.modele == 'go' then
            announceAll('GO !', 'La zone est ouverte : à l\'attaque !', e.dureeMs)
        elseif e.modele == 'elimine' then
            announce(src, 'Éliminé', 'Tu regardes tes alliés (clic gauche / droit pour changer)', e.dureeMs)
        elseif e.modele == 'mancheEnCours' then
            announce(src, 'Manche en cours', 'Tu joueras dès la prochaine manche', e.dureeMs)
        end
        -- Pas de modèle 'matchArrete' : c'est l'effet matchArrete qui parle.
    elseif e.type == 'nettoyerVehicules' then
        nettoyerVehicules()
    elseif e.type == 'finManche' then
        nettoyerVehicules()
        -- Journal local de la fin de manche (même en cas de fin de match).
        TriggerEvent('gf:roundEnded', {
            mode = 'attack', instance = bucket, forced = bilan.essai, manche = etat.manche, gagnant = e.gagnant, raison = e.raison,
            score = { A = e.score.A, B = e.score.B }, map = zone().name,
        })
        if not e.matchOver then
            local scoreText = ('%s %d - %d %s'):format(
                Config.Teams.A.label, e.score.A, e.score.B, Config.Teams.B.label)
            eachPlayer(function(id, equipe)
                announce(id, equipe == e.gagnant and 'MANCHE GAGNÉE' or 'MANCHE PERDUE',
                    e.raison .. '  ·  ' .. scoreText, e.dureeMs)
            end)
        end
    elseif e.type == 'finMatch' then
        GfAttackBilan.fin(bilan, e, zone().name)
    elseif e.type == 'retourLobby' or e.type == 'nettoyerJoueur' then
        TriggerEvent('gf_attack:radioTeam', src, nil)
        local retour = e.type == 'retourLobby'
        if retour then
            L.objets(p, 'clear')
            TriggerClientEvent('gf_ui:match_results', src, nil)
        end
        if GetPlayerName(src) then
            core:SetTeam(src, nil)
            Player(src).state:set('gf_alive', nil, true)
            TriggerClientEvent('gf_ui:loadout_close', src)
            TriggerClientEvent('gf_attack:clear', src)
        end
        if retour then
            V.retirer(p)
            core:SetMode(src, 'lobby')
        end
    elseif e.type == 'chargerCarte' then
        if e.mode == 'recharger' and bucket == Config.Bucket then
            loadMap(zoneIndex)
        elseif e.mode == 'suivante' then
            loadMap(zoneIndex + 1)
        end
    elseif e.type == 'effacerResultats' then
        TriggerClientEvent('gf_ui:match_results', src, nil)
    elseif e.type == 'recompenseKevlar' then
        L.recompenser(p)
    elseif e.type == 'statistiquesKill' and victime then
        -- Le transfert précède le premier tick de la sélection.
        local demande, st = partie.lancement, etat.stats[e.victime]
        local reserve = demande and st and demande.groupe[e.victime] == st.place
        TriggerEvent('gf:modeKill', { mode = 'attack', instance = bucket, victim = victime,
            forced = etat.essai == true or partie.force == true or reserve == true, killer = e.tueur and tueur or false })
    elseif e.type == 'spectateurDiffere' then
        V.differer(etat, p, e.delaiMs, function(uid)
            if not etat.vivants[uid] then executer({{type = 'spectateur', uid = uid}}) end
        end)
    elseif e.type == 'placementDiffere' then
        V.differer(etat, p, e.delaiMs, function(uid)
            if etat.phase == 'live' and etat.vivants[uid] then
                executer({{type = 'apparition', mode = 'combat', uid = uid}})
            else
                executer(AttackRules.placer(etat, uid))
            end
        end)
    elseif e.type == 'zone' then
        sendZone(src)
    elseif e.type == 'classement' then
        classementSale = true
    elseif e.type == 'matchArrete' then
        nettoyerVehicules()
        announceAll('Match arrêté', 'Par un administrateur', 4000)
        V.annuler(partie)
        GfAttackBilan.abandon(bilan, 'administration')
    end
end
executer = function(effets, victime, tueur)
    L.executer(partie, effets, appliquer, victime, tueur)
end
function partie.tick()
        if not V.actualiser(etat, true) or partie.etape.envoi then return end
        if partie.lancement then
            if partie.lancement.pret then partie.lancement.demarrer() end
            return
        end
        if next(partie.reservations) then return end
        local t = GetGameTimer()
        if partie.force and etat.phase == 'waiting' then
            partie.force = false
            executer(AttackRules.debutTest(etat, t))
        elseif bucket ~= Config.Bucket and etat.phase == 'waiting' and AttackRules.nombreJoueurs(etat) < Config.PlayersToStart then
            local retour = {}
            eachPlayer(function(id) retour[#retour+1] = id end)
            for _, id in ipairs(retour) do core:SetMode(id, 'lobby') end
            return
        end
        local dansZone = etat.phase == 'live' and attackerInZone() or false
        executer(AttackRules.tic(etat, t, dansZone))
        sendHud()
        if classementSale then
            classementSale = false
            GfAttackBilan.tableau(etat, eachPlayer)
        end
end
function partie.join(p)
    local uid = p.visite.uid
    if bucket ~= Config.Bucket then SetPlayerRoutingBucket(p.route, bucket) end
    local effets = AttackRules.arrivee(etat, uid, p.visite.nom)
    etat.stats[uid].place = p
    executer(effets)
end
function partie.leave(p, remplace, differerVictoire)
    if not remplace then V.actualiser(etat) end
    if not V.occupe(p) or not etat.equipes[p.visite.uid] then return end
    if AttackRules.nombreJoueurs(etat) == 1 then
        V.liberer(partie)
        GfAttackBilan.abandon(bilan, 'vide')
        etat.essai = false
    end
    executer(V.depart(p, remplace, differerVictoire))
    V.retirer(p)
    if not next(etat.equipes) then partie.etape = {} end
end
function partie.kill(victim, killer, depart)
    V.actualiser(etat)
    if not V.occupe(victim) or etat.phase == 'ended' then return end
    if not V.occupe(killer) or killer.partie ~= partie then killer = nil end
    executer(V.mort(etat, victim, killer, depart))
end
function partie.CanJoin()
    return not partie.lancement and AttackRules.estOuvert(etat) and V.restantes(partie) > 0
end
function partie.RegisterSquads(escouades, force, cle)
    return V.reserver(partie, escouades, force, cle)
end
function partie.GetMapChoices(avecZone)
    local choices = {}
    for i, m in ipairs(mapList()) do
        choices[#choices + 1] = {
            id = choiceId(m, i), center = avecZone and finalizeMap(m).center, points = avecZone and m.points,
            name = tostring(m.name or ('Zone ' .. i)),
        }
    end
    return choices
end
function partie.SetNextMap(id)
    if type(id) ~= 'string' or etat.phase ~= 'waiting' then return false end
    for i, m in ipairs(mapList()) do
        if choiceId(m, i) == id then
            zoneIndex, currentMap = i, finalizeMap(m)
            if next(etat.equipes) ~= nil then
                executer(AttackRules.allerEnAttente(etat))
            end
            return true
        end
    end
    return false
end
local function reply(src, msg)
    if src == 0 then print('[gf_attack] ' .. msg) else core:Notify(src, msg) end
end
local function autorise(src, action, cible)
    if GetResourceState('gf_db') ~= 'started' then return end
    local v, t = V.lire(src), cible and V.lire(cible)
    local place, etape = V.contact(cible or src), partie.etape
    local function present()
        return GetResourceState('gf_db') == 'started'
            and (src == 0 or V.presente(src, v)) and (not cible or V.presente(cible, t))
    end
    local accord = core:Peut(src, action, cible)
    if not present() or V.contact(cible or src) ~= place or partie.etape ~= etape then return end
    if not accord then core:Notify(src, ADMIN_REQUIS) return end
    return present
end
local function journaliser(src, action, cible, details)
    if GetResourceState('gf_admin') == 'started' then
        pcall(function() exports.gf_admin:LogAction(src, action, cible, details) end)
    end
end
local function entrerAdmin(src)
    if src > 0 and not V.contact(src) and V.restantes(partie) > 0 then
        core:SetMode(src, 'attack', 'volontaire')
    end
end
local function startTestRound(src)
    if GetResourceState('gf_db') ~= 'started' then return false, 'Annuaire indisponible.' end
    local okSession, compte, jeton, uid = pcall(function() return exports.gf_db:Session(src) end)
    if not okSession then return false, 'Annuaire indisponible.' end
    if src ~= 0 and not uid then return false, 'Joueur absent.' end
    if not AttackRules.estOuvert(etat) then return false, 'Un match est déjà en cours.' end
    if partie.lancement then return false, 'Une demande est déjà en cours.' end
    local lancement, etape = V.demande(), partie.etape
    local places = V.restantes(partie)
    local lances = 0
    if places > 0 and GetResourceState('gf_lobby') == 'started' then
        local ok, n, confirmation = pcall(function() return exports.gf_lobby:ForceLaunchQueue(places, uid or 0, lancement.cle) end)
        if not ok then return false, 'File du lobby indisponible.' end
        if partie.etape ~= etape or partie.lancement or (src ~= 0 and not V.presente(src, { compte = compte, jeton = jeton })) then
            return false, 'La demande a changé.'
        end
        if confirmation then
            if n > 0 then return true end
            return false, n < 0 and 'Une confirmation est déjà en cours.' or 'Rejoins le lobby avec ton escouade pour lancer le vote.'
        end
        lances = (type(n) == 'number' and n > 0) and n or 0
    end
    if lances > 0 then
        partie.lancement = lancement
        function lancement.demarrer()
            if not V.transferes(etat, partie, lancement) then return end
            if src ~= 0 and not lancement.groupe[uid]
                and V.presente(src, { compte = compte, jeton = jeton }) then entrerAdmin(src) end
            if next(etat.equipes) ~= nil then
                executer(AttackRules.debutTest(etat, GetGameTimer()))
            end
        end
        SetTimeout(2500, function()
            lancement.pret = true
            lancement.demarrer()
        end)
        return true, ('Lancement forcé : %d joueur(s) de la file rejoignent la partie.'):format(lances)
    end
    entrerAdmin(src)
    if next(etat.equipes) == nil then return false, 'Aucun joueur dans le mode Attaque.' end
    executer(AttackRules.debutTest(etat, GetGameTimer()))
    return true
end
partie.StartTestRound = startTestRound
function partie.startround(src)
    local present = autorise(src, 'partie')
    if not present then return end
    local ok, msg = startTestRound(src)
    if not present() then return end
    if msg then reply(src, msg) end
    if ok then journaliser(src, 'startround', nil, 'mode=attack') end
end
function partie.endmatch(src)
    local present = autorise(src, 'partie')
    if not present then return end
    -- Les effets font les remises à zéro, l'annonce et les apparitions.
    executer(AttackRules.finMatch(etat))
    if bucket ~= Config.Bucket then eachPlayer(function(id) core:SetMode(id, 'lobby') end) end
    if present() then journaliser(src, 'endmatch', nil, 'mode=attack') end
end
function partie.nextzone(src)
    local present = autorise(src, 'partie')
    if not present then return end
    if etat.phase ~= 'waiting' then return reply(src, 'Utilise /endmatch avant de changer de zone.') end
    loadMap(zoneIndex + 1)
    executer(AttackRules.allerEnAttente(etat))
    if not present() then return end
    reply(src, 'Zone : ' .. zone().name)
    journaliser(src, 'nextzone', nil, 'zone=' .. zone().name)
end
function partie.setteam(src, args, target)
    local present = autorise(src, 'setteam', target)
    if not present then return end
    local p = V.contact(target)
    if not V.actualiser(etat) or etat.matchOver then return end
    local t = (args[2] or ''):upper()
    if (t ~= 'A' and t ~= 'B') or not V.active(p) or p.partie ~= partie then
        return reply(src, 'Utilisation : /setteam [uid] [A|B] (le joueur doit être dans le mode Attaque)')
    end
    executer(AttackRules.changerEquipe(etat, p.visite.uid, t, GetGameTimer()))
    if present() then journaliser(src, 'setteam', target, 'equipe=' .. t) end
end
function partie.updated(kind)
    if kind ~= 'attack' then return end
    if etat.phase == 'waiting' then
        loadMap(zoneIndex)
        executer(AttackRules.allerEnAttente(etat))
    end
end
function partie.reset()
    partie.lancement, partie.reservations, partie.etape = nil, {}, {}
    GfAttackBilan.abandon(bilan, 'arrêt')
    AttackRules.reinitialiser(etat)
end
function partie.vide() return not next(etat.equipes) and not next(partie.reservations) end
return partie
end
-- Le mode de test conserve son instance historique. Les files publiques
-- réservent un espace distinct sous les buckets du lobby (1000 et suivants).
local principale = nouvellePartie(Config.Bucket)
local function pour(src)
    local p = V.contact(src)
    return p and p.partie or principale
end

exports('PrepareMatch', function(groupes, carte, force)
    local bucket = 101
    while parties[bucket] do bucket = bucket + 1 end
    if bucket >= 1000 then return false end
    local partie = nouvellePartie(bucket)
    local function preparer()
        return partie.SetNextMap(carte) and not parties[bucket]
    end
    if not V.reserver(partie, groupes, force, nil, preparer) then return false end
    SetRoutingBucketPopulationEnabled(bucket, false)
    partie.force = force == true
    parties[bucket] = partie
    return true
end)

CreateThread(function()
    while true do
        Wait(1000)
        V.expirer()
        if principale.lancement or not principale.vide() then principale.tick() end
        for bucket, partie in pairs(parties) do
            if partie.vide() then parties[bucket] = nil else partie.tick() end
        end
    end
end)
RegisterNetEvent('gf_attack:useItem', function(item) L.utiliser(V.contact(source), item) end)
RegisterNetEvent('gf:loadoutChosen', function(ids) L.choix(V.contact(source), ids) end)
AddEventHandler('gf:spawned', function(src) L.apparu(V.contact(src)) end)
AddEventHandler('gf_db:sessionRouverte', V.reouvrir)
AddEventHandler('playerDropped', function() V.deconnexion(tonumber(source)) end)
AddEventHandler('gf:modeJoined', function(src, mode)
    if mode == 'attack' then V.entrer(principale, src) end
end)
AddEventHandler('gf:modeLeft', function(src, mode)
    local p = V.contact(src)
    if mode == 'attack' and V.occupe(p) then p.partie.leave(p) end
end)
AddEventHandler('gf:playerKilled', function(victim, killer, _, mode, depart)
    local p = V.contact(victim)
    if mode == 'attack' and V.occupe(p) then p.partie.kill(p, V.contact(killer), depart) end
end)
AddEventHandler('gf_maps:updated', principale.updated)
AddEventHandler('onResourceStop', function(res)
    if res == 'gf_core' or res == GetCurrentResourceName() then
        principale.reset()
        for _, p in pairs(parties) do p.reset() end
        parties = {}
        V.vider()
    end
end)
exports('CanJoin', principale.CanJoin)
exports('GetMapChoices', principale.GetMapChoices)
exports('SetNextMap', principale.SetNextMap)
exports('RegisterSquads', principale.RegisterSquads)
exports('StartTestRound', function(uid)
    if GetResourceState('gf_db') ~= 'started' then return false end
    if not uid or uid == 0 then return principale.StartTestRound(0) end
    local ok, src = pcall(function() return exports.gf_db:Route(uid) end)
    if ok and src then return principale.StartTestRound(src) end
    return false, 'Joueur absent.'
end)
RegisterCommand('startround', principale.startround, false)
RegisterCommand('nextzone', principale.nextzone, false)
RegisterCommand('endmatch', function(src) pour(src).endmatch(src) end, false)
RegisterCommand('setteam', function(src, args)
    if GetResourceState('gf_db') ~= 'started' then return end
    local ok, target = pcall(function() return exports.gf_db:Route(tonumber(args[1])) end)
    if ok then pour(target).setteam(src, args, target) end
end, false)
AddEventHandler('onResourceStart', function(res)
    if res ~= GetCurrentResourceName() then return end
    for _, id in ipairs(GetPlayers()) do
        local src = tonumber(id)
        if core:GetMode(src) == 'attack' then core:SetMode(src, 'lobby') end
    end
end)
