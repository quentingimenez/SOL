-- =============================================================================
--  gf_lobby - LANCEMENT
--  Lancement d'une escouade et des escouades retenues par le seuil de la file.
-- =============================================================================

local Etat = GfLobbyEtat
local Fichier = GfLobbyFichier
local Players = Etat.Players
local Parties = Etat.Parties
local Votes = Etat.Votes
local Queue = Etat.Queue
local findParty = Etat.findParty
local findMode = Etat.findMode
local isModeAvailable = Etat.isModeAvailable
local notify = Etat.notify
local sendState = Etat.sendState
local broadcastParty = Etat.broadcastParty
local log = Etat.log
local mapChoices = Fichier.mapChoices
local isEligible = Fichier.isEligible
local joinQueue = Fichier.joinQueue
local queueMin = Fichier.queueMin
local queueMax = Fichier.queueMax
local broadcastQueueState = Fichier.broadcastQueueState
local changementFile = Fichier.changementFile

-- True pendant le lancement d'un match issu de la file : le thread ne reprend
-- pas de nouvelle sélection tant que le SetTimeout n'est pas terminé.
local launchPending = false

-- Lancement effectif des escouades retenues au seuil. `picked` est une copie
-- de la file au moment du seuil : les escouades disparues avant le SetTimeout
-- sont ignorées sans bloquer le retour au lobby.
local function launchQueuedSquads(picked, mode, carte, force)
    if launchPending then return end
    launchPending = true

    local total = 0
    local affected = {}
    for _, squad in ipairs(picked) do
        total = total + #squad.members
        affected[#affected + 1] = squad
        local party = Parties[squad.partyId]
        if party then
            party.selectedMode = mode.id
            party.launching = true
        end
        for _, member in ipairs(squad.members) do
            TriggerClientEvent('gf_lobby:launching', member, {
                mode = mode.id,
                label = mode.label,
            })
        end
    end

    log(('lancement file %s : %d joueur(s), %d escouade(s), seuil=%d'):format(
        mode.id, total, #affected, queueMin(mode.id)
    ))

    local function transferer()
        if mode.id == 'domination' or mode.id == 'attack' then
            local escouades = {}
            for _, squad in ipairs(affected) do
                if Parties[squad.partyId] then
                    local membres = {}
                    for _, member in ipairs(squad.members) do
                        if isEligible(member) then
                            membres[#membres + 1] = member
                        end
                    end
                    escouades[#escouades + 1] = membres
                end
            end

            if carte then
                local ok, reserve = pcall(function()
                    if mode.id == 'domination' then
                        return GetResourceState('gf_domination') == 'started'
                            and exports.gf_domination:PrepareMatch(escouades, carte, force)
                    end
                    return exports.gf_attack:PrepareMatch(escouades, carte, force)
                end)
                if not ok or not reserve then
                    for _, squad in ipairs(affected) do
                        Parties[squad.partyId].launching = false
                        broadcastParty(squad.partyId)
                        for _, id in ipairs(squad.members) do
                            sendState(id)
                            notify(id, 'Carte indisponible. Recherche relancée.', 'error')
                        end
                    end
                    launchPending = false
                    return
                end
            else
            -- Vote de carte : tous les membres éligibles des escouades lancées
            -- participent, y compris ceux qui n'ont pas voté eux-mêmes.
            local voters = {}
            for _, membres in ipairs(escouades) do
                for _, member in ipairs(membres) do
                    voters[#voters + 1] = member
                end
            end
            local choices = mapChoices()
            local winner, counts = LobbyQueue.tally(Votes, voters, choices, function(n)
                return math.random(n)
            end)
            if winner then
                local name = '?'
                for _, choice in ipairs(choices) do
                    if choice.id == winner then name = choice.name break end
                end
                local okMap, applied = pcall(function()
                    return exports.gf_attack:SetNextMap(winner)
                end)
                if not okMap or applied == false then
                    log(('avertissement : carte %s (%d vote(s)) refusée par gf_attack, rotation actuelle conservée'):format(name, counts[winner] or 0))
                else
                    log(('carte choisie : %s (%d vote(s))'):format(name, counts[winner] or 0))
                end
                for _, member in ipairs(voters) do
                    notify(member, ('Carte choisie : %s (%d vote(s)).'):format(name, counts[winner] or 0), 'info')
                end
            end

            -- Les votes sont consommés par ce lancement, y compris pour les
            -- membres qui n'étaient pas votants.
            for _, squad in ipairs(affected) do
                for _, member in ipairs(squad.members) do
                    Votes[member] = nil
                end
            end

            local ok, result = pcall(function()
                return exports.gf_attack:RegisterSquads(escouades)
            end)
            if not ok or result == false then
                log('avertissement : enregistrement des escouades auprès de gf_attack impossible, lancement poursuivi')
            end
            end
        end

        for _, squad in ipairs(affected) do
            local current = Parties[squad.partyId]
            if current then
                local expected = #squad.members
                local launched = 0
                for _, member in ipairs(squad.members) do
                    if isEligible(member) then
                        local okMode, currentMode = pcall(function()
                            return exports.gf_core:GetMode(member)
                        end)
                        local already = okMode and currentMode == mode.id
                        local ok, result = false, false
                        if not already then
                            ok, result = pcall(function()
                                return exports.gf_core:SetMode(member, mode.id)
                            end)
                        end
                        if already or (ok and result ~= false) then
                            launched = launched + 1
                        end
                    end
                end

                -- Un départ consomme la recherche, mais conserve l'escouade.
                -- Si personne n'a pu entrer, le groupe garde sa priorité.
                if launched > 0 then LobbyQueue.leave(Queue, squad.partyId) end
                current.launching = false
                broadcastParty(squad.partyId)
                if launched < expected and GetPlayerName(current.leader) then
                    if launched == 0 then
                        notify(current.leader, 'Impossible de lancer la partie.', 'error')
                    else
                        notify(current.leader, ('Partie lancée pour %d/%d joueurs.'):format(launched, expected), 'error')
                    end
                end
            end
        end
        launchPending = false
        broadcastQueueState()
    end
    if carte then transferer() else SetTimeout(700, transferer) end
end

-- Message de refus si ces joueurs ne tiennent pas tous dans le mode, sinon nil.
-- Si gf_core ne répond pas, personne n'entre : une escouade ne part pas à moitié.
local function refusDePlaces(mode, joueurs)
    local ok, refus = pcall(function()
        return exports.gf_core:CheckModePlaces(mode.id, joueurs)
    end)
    if ok then return refus end
    log(('places de %s non vérifiées : %s'):format(mode.id, tostring(refus)))
    return ('%s indisponible pour le moment.'):format(mode.label)
end

local function launchParty(src, modeId)
    local player = Players[src]
    local party = findParty(src)
    if not player or not party or party.leader ~= src then
        notify(src, 'Seul le chef peut lancer la partie.', 'error')
        return
    end
    if party.launching then
        notify(src, 'La partie est déjà en cours de lancement.', 'info')
        return
    end

    local mode = findMode(modeId)
    if not mode or not isModeAvailable(mode) then
        notify(src, 'Ce mode n’est pas disponible.', 'error')
        return
    end

    local now = GetGameTimer()
    if now - player.lastMode < Config.Party.modeCooldown * 1000 then
        notify(src, 'Patiente avant de lancer la partie.', 'info')
        return
    end

    -- Attaque de zone : inscription de l'escouade dans la file d'attente.
    if mode.id == 'attack' or mode.id == 'domination' then
        joinQueue(src, mode, party)
        return
    end

    -- Autres modes (Redzone) : lancement direct de l'escouade.
    local members = {}
    for _, member in ipairs(party.members) do members[#members + 1] = member end
    if #members == 0 then
        notify(src, 'Ton escouade est vide.', 'error')
        return
    end

    for _, member in ipairs(members) do
        local memberPlayer = Players[member]
        if not memberPlayer or not memberPlayer.inLobby then
            notify(src, "Tous les membres doivent être dans le lobby.", 'error')
            return
        end
        if not memberPlayer.character then
            notify(src, 'Tous les membres doivent avoir créé leur personnage.', 'error')
            return
        end
    end

    local requiredPlayers = mode.minPlayers or 1
    if #members < requiredPlayers then
        notify(src, ('Il faut au moins %d joueurs pour lancer %s.'):format(requiredPlayers, mode.label), 'error')
        return
    end

    player.lastMode = now
    party.selectedMode = mode.id
    party.launching = true

    for _, member in ipairs(members) do
        TriggerClientEvent('gf_lobby:launching', member, {
            mode = mode.id,
            label = mode.label,
        })
    end

    local partyId = party.id
    log(('launchParty %s -> %s, %d membre(s), minPlayers=%d'):format(src, mode.id, #members, requiredPlayers))

    local function resetLaunching()
        local current = Parties[partyId]
        if not current or not current.launching then return false end
        current.launching = false
        broadcastParty(partyId)
        return true
    end

    SetTimeout(700, function()
        local current = Parties[partyId]
        if not current then return end
        if not current.launching then return end

        -- Escouade entière ou pas du tout : sans place pour tous les membres
        -- encore là, personne n'entre. Aucun Wait d'ici aux SetMode.
        local partants = {}
        for _, member in ipairs(members) do
            local memberPlayer = Players[member]
            if memberPlayer and memberPlayer.inLobby and memberPlayer.partyId == partyId then
                partants[#partants + 1] = member
            end
        end
        local refus = refusDePlaces(mode, partants)
        if refus then
            log(('launchParty %s refusé : %s'):format(src, refus))
            resetLaunching()
            for _, member in ipairs(partants) do notify(member, refus, 'error') end
            return
        end

        -- L'escouade part : elle quitte la file d'Attaque.
        if LobbyQueue.leave(Queue, partyId) then
            for _, member in ipairs(members) do Votes[member] = nil end
            changementFile(members)
        end

        local launched = 0
        for _, member in ipairs(members) do
            local memberPlayer = Players[member]
            if memberPlayer and memberPlayer.inLobby and memberPlayer.partyId == partyId then
                local okMode, currentMode = pcall(function()
                    return exports.gf_core:GetMode(member)
                end)
                local already = okMode and currentMode == mode.id
                local ok, result = false, false
                if not already then
                    ok, result = pcall(function()
                        return exports.gf_core:SetMode(member, mode.id)
                    end)
                end
                if already or (ok and result ~= false) then
                    launched = launched + 1
                    -- gf_core:modeChanged ferme déjà l'UI côté client ; ne pas
                    -- envoyer de close explicite ici (le state doit rester
                    -- cohérent jusqu'à la replication de gf_core).
                end
            end
        end

        log(('launchParty %s : %d/%d lancé(s)'):format(src, launched, #members))
        if launched == #members then
            -- L'escouade est conservée : libérer le drapeau et rafraîchir l'UI.
            current.launching = false
            broadcastParty(partyId)
            return
        end
        if launched < #members then
            -- Échec total ou partiel : restore launching et state AVANT toute
            -- notification pour que le chef voit un bouton JOUER utilisable.
            resetLaunching()
            for _, member in ipairs(members) do
                local memberPlayer = Players[member]
                if memberPlayer and memberPlayer.inLobby then
                    sendState(member)
                end
            end
            local leader = current.leader
            if GetPlayerName(leader) then
                if launched == 0 then
                    notify(leader, 'Impossible de lancer la partie.', 'error')
                else
                    notify(leader, ('Partie lancée pour %d/%d joueurs.'):format(launched, #members), 'error')
                end
            end
        end
    end)
end
-- Une confirmation en cours, indépendamment des matchs déjà en jeu.
local sessions, numero, historique = {}, 0, {}
local function sessionPour(id)
    local party = findParty(id)
    local entree = party and Queue.entries[party.id]
    return entree and sessions[entree.mode]
end
local function proposer(mode)
    local liste = {}
    for _, m in ipairs(mapChoices(mode)) do liste[#liste+1] = m end
    for i = #liste, 2, -1 do
        local j = math.random(i)
        liste[i], liste[j] = liste[j], liste[i]
    end
    table.sort(liste, function(a,b) return (historique[a.id] or 0) < (historique[b.id] or 0) end)
    while #liste > 9 do table.remove(liste) end
    for _, m in ipairs(liste) do historique[m.id] = numero end
    return liste
end

local function envoyer(s)
    local prets, compte = 0, {}
    for _, id in ipairs(s.ids) do
        if s.prets[id] then prets = prets + 1 end
        local choix = Votes[id]
        if choix then compte[choix] = (compte[choix] or 0) + 1 end
    end
    for _, id in ipairs(s.ids) do
        TriggerClientEvent('gf_lobby:matchPrompt', id, {
            mode = s.mode, token = s.token, phase = s.phase, ms = math.max(0, s.fin - GetGameTimer()),
            total = #s.ids, ready = prets, accepted = s.prets[id] == true,
            maps = not s.cartesEnvoyees and s.cartes or nil, counts = compte, mine = Votes[id],
        })
    end
    s.cartesEnvoyees = s.cartes ~= nil
    s.sale = false
end

local function terminer(s, afk)
    sessions[s.mode] = nil
    for _, id in ipairs(s.ids) do
        Votes[id] = nil
        local exclu = afk and not s.prets[id]
        local party = findParty(id)
        if exclu and party and party.id == s.groupe[id] then
            if #party.members > 1 then GfLobbyEscouade.leaveParty(id)
            else LobbyQueue.leave(Queue, party.id) end
        end
        if isEligible(id) then
            TriggerClientEvent('gf_lobby:matchPrompt', id, {mode = s.mode, phase = exclu and 'afk' or 'retry'})
        end
    end
    broadcastQueueState()
end

local function votePossible(id, payload)
    if Config.Matchmaking.readySeconds == 0 then return true end
    local s = sessionPour(id)
    if not s or s.phase ~= 'vote' or not s.prets[id] or GetGameTimer() >= s.fin
        or type(payload) ~= 'table' or payload.token ~= s.token then return false end
    for _, m in ipairs(s.cartes) do
        if payload.id == false or m.id == payload.id then s.sale = true return true end
    end
    return false
end

RegisterNetEvent('gf_lobby:acceptMatch', function(token)
    local s, id = sessionPour(source), source
    if not s or s.token ~= token or s.phase ~= 'found' or not s.groupe[id]
        or s.prets[id] or not isEligible(id) or GetGameTimer() >= s.fin then return end
    s.prets[id], s.sale = true, true
end)

local function actualiser(mode, force)
    local now = GetGameTimer()
    local s = sessions[mode.id]
    force = force or (s and s.force)
    local ready = LobbyQueue.ready(Queue, Parties, isEligible, mode.id)
    if force and force.partyId then
        for i, g in ipairs(ready) do
            if g.partyId == force.partyId then table.insert(ready, 1, table.remove(ready, i)) break end
        end
    end
    local groupes = LobbyQueue.pick(ready, force and 1 or queueMin(mode.id), force and force.max or queueMax(mode.id))
    if not groupes then
        if s then terminer(s, false) end
        return
    end
    if not s then
        numero = numero + 1
        s = { mode = mode.id, token = numero, force = force, phase = 'found', fin = now + Config.Matchmaking.readySeconds * 1000,
            ids = {}, groupe = {}, prets = {}, groupes = {} }
        sessions[mode.id] = s
    end
    local presents = {}
    for _, g in ipairs(groupes) do
        for _, id in ipairs(g.members) do presents[id] = g.partyId end
    end
    for _, id in ipairs(s.ids) do
        if presents[id] ~= s.groupe[id] then return terminer(s, false) end
    end
    if s.phase == 'found' then
        if now < s.fin then
            s.groupes = groupes
            for _, g in ipairs(groupes) do
                for _, id in ipairs(g.members) do
                    if not s.groupe[id] then
                        s.ids[#s.ids+1], s.groupe[id], s.sale = id, g.partyId, true
                        Votes[id] = nil
                        s.fin = math.max(s.fin, now + 4000)
                    end
                end
            end
        end
        for _, id in ipairs(s.ids) do
            if not s.prets[id] then
                if now >= s.fin then return terminer(s, true) end
                if s.sale then envoyer(s) end
                return
            end
        end
        if force and now < s.fin then
            if s.sale then envoyer(s) end
            return
        end
        s.cartes = proposer(mode.id)
        if #s.cartes == 0 then return terminer(s, false) end
        s.phase, s.fin, s.sale = 'vote', now + Config.Matchmaking.voteSeconds * 1000, true
    elseif now >= s.fin then
        for _, groupe in ipairs(s.groupes) do
            if #Parties[groupe.partyId].members ~= #groupe.members then return terminer(s, false) end
        end
        local gagnant = LobbyQueue.tally(Votes, s.ids, s.cartes, math.random)
        gagnant = gagnant or s.cartes[math.random(#s.cartes)].id
        sessions[s.mode] = nil
        local nom
        for _, m in ipairs(s.cartes) do if m.id == gagnant then nom = m.name end end
        for _, id in ipairs(s.ids) do
            Votes[id] = nil
            TriggerClientEvent('gf_lobby:matchPrompt', id, {phase = 'start', winner = gagnant})
        end
        launchQueuedSquads(s.groupes, { id = mode.id, label = mode.label .. ' · ' .. nom }, gagnant, s.force ~= nil)
        return
    end
    if s.sale then envoyer(s) end
end

-- Vérification du seuil pour les escouades encore en attente.
CreateThread(function()
    while true do
        Wait(500)
        -- Une session en cours doit encore être annulée si le dernier inscrit part.
        local actif = not launchPending and (next(Queue.entries) or next(sessions))
        if actif and Config.Matchmaking.readySeconds > 0 then
            for _, nom in ipairs({'attack','domination'}) do
                local mode = findMode(nom)
                if mode and isModeAvailable(mode) then
                    if not launchPending then actualiser(mode) end
                elseif sessions[nom] then terminer(sessions[nom],false) end
            end
        elseif actif then
            local dom = findMode('domination')
            if dom and isModeAvailable(dom) then
                local ready = LobbyQueue.ready(Queue, Parties, isEligible, dom.id)
                local picked = LobbyQueue.pick(ready, queueMin(dom.id), queueMax(dom.id))
                if picked then launchQueuedSquads(picked,dom,'nuketown') end
            end
            local blocked = false
            if GetResourceState('gf_attack') == 'started' then
                local ok, canJoin = pcall(function() return exports.gf_attack:CanJoin() end)
                blocked = ok and canJoin == false
            end
            if not blocked then
                local mode = findMode('attack')
                if mode and isModeAvailable(mode) then
                    local ready = LobbyQueue.ready(Queue, Parties, isEligible, mode.id)
                    local picked = LobbyQueue.pick(ready, queueMin(), queueMax())
                    if picked then launchQueuedSquads(picked, mode) end
                end
            end
        end
    end
end)

-- Lancement forcé par un administrateur (/startround) : fait entrer toute la
-- file d'attente du lobby, sans seuil, dans la limite des places demandées.
-- Renvoie le nombre de joueurs lancés, 0 si rien n'est prêt ou si la limite
-- est invalide, -1 si un lancement est déjà en cours ou si le mode est absent.
exports('ForceLaunchQueue', function(maxPlayers, admin)
    local confirmer = Config.Matchmaking.readySeconds > 0 and admin ~= nil
    local partyAdmin = admin and admin > 0 and findParty(admin)
    local entree = partyAdmin and Queue.entries[partyAdmin.id]
    local nom = entree and entree.mode or 'attack'
    if launchPending or sessions[nom] then return -1, confirmer end
    local mode = findMode(nom)
    if not mode or not isModeAvailable(mode) then return -1, confirmer end

    local limite = tonumber(maxPlayers)
    limite = limite and math.floor(limite) or nil
    if not limite or limite < 1 then return 0 end

    if confirmer then
        local party = admin > 0 and findParty(admin)
        if admin > 0 then
            if not party or party.launching or #party.members > limite then return 0, true end
            for _, id in ipairs(party.members) do
                if not isEligible(id) then return 0, true end
            end
            LobbyQueue.join(Queue, party.id, mode.id)
            changementFile(party.members)
        end
        actualiser(mode, { max = math.min(queueMax(nom), limite), partyId = party and party.id })
        return sessions[nom] and #sessions[nom].ids or 0, true
    end
    local ready = LobbyQueue.ready(Queue, Parties, isEligible, mode.id)
    local picked = LobbyQueue.pick(ready, 1, math.min(queueMax(nom), limite))
    if not picked then return 0 end

    launchQueuedSquads(picked, mode, nom == 'domination' and 'nuketown' or nil, true)

    local total = 0
    for _, squad in ipairs(picked) do
        total = total + #squad.members
    end
    log(('lancement forcé par un admin : %d joueur(s), %d escouade(s)'):format(total, #picked))
    return total
end)

GfLobbyLancement = {
    votePossible = votePossible,
    launchQueuedSquads = launchQueuedSquads,
    launchParty = launchParty,
}
