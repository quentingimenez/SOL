-- =============================================================================
--  gf_lobby - SERVEUR
--  Autorite du lobby : evenements NUI, cycle de vie et demarrage.
--  Le client ne fournit jamais d'identifiant d'escouade : tout part de source.
-- =============================================================================

local Etat = GfLobbyEtat
local Fichier = GfLobbyFichier
local Escouade = GfLobbyEscouade
local Lancement = GfLobbyLancement
local RESOURCE = Etat.RESOURCE
local Players = Etat.Players
local Invites = Etat.Invites
local Votes = Etat.Votes
local Queue = Etat.Queue

exports('EnRecherche', function(route)
    local party = Etat.findParty(Etat.uid(route))
    return party ~= nil and LobbyQueue.has(Queue, party.id)
end)
local notify = Etat.notify
local ensurePlayer = Etat.ensurePlayer
local findParty = Etat.findParty
local displayNameOf = Etat.displayNameOf
local normalizeCharacter = Etat.normalizeCharacter
local saveCharacter = Etat.saveCharacter
local sendState = Etat.sendState
local broadcastParty = Etat.broadcastParty
local joinLobby = Escouade.joinLobby
local leaveLobby = Escouade.leaveLobby
local removeFromParty = Escouade.removeFromParty
local acceptInvite = Escouade.acceptInvite
local leaveParty = Escouade.leaveParty
local kickMember = Escouade.kickMember
local selectMode = Escouade.selectMode
local invitePayload = Escouade.invitePayload
local clearExpiredInvite = Escouade.clearExpiredInvite
local cancelQueue = Fichier.cancelQueue
local mapChoices = Fichier.mapChoices
local broadcastQueueState = Fichier.broadcastQueueState
local changementFile = Fichier.changementFile
local launchParty = Lancement.launchParty

-- ---------------------------------------------------------------------------
--  Événements NUI → serveur
-- ---------------------------------------------------------------------------

-- Personnage provisoire (base indisponible) : ni création ni retouche, elles
-- écraseraient le vrai personnage.
local TEMPORARY_ERROR = 'Ton personnage n’est pas encore chargé. Réessaie dans un instant.'
-- Réponse seulement après la confirmation de la base : sans elle, rien n'est affiché.
local SAVE_ERROR = 'Enregistrement impossible : la base ne répond pas. Réessaie dans un instant.'
local BUSY_ERROR = 'Patiente : une modification est déjà en cours d’enregistrement.'
local INVALID_ERROR = 'Personnage invalide : genre, seed ou carnation.'

-- Demande refusée tout de suite (characters.lua) : le message dit pourquoi.
local function refusal(reason, invalidText)
    if reason == 'not_ready' then return TEMPORARY_ERROR end
    if reason == 'too_large' or reason == 'encode' or reason == 'unreadable' then return invalidText end
    return SAVE_ERROR
end

RegisterNetEvent('gf_lobby:createCharacter', function(payload)
    local player = ensurePlayer(source)
    local auteur = player and player.uid
    if not player or not player.inLobby then return end
    if player.temporary then
        TriggerClientEvent('gf_lobby:createResult', player.route, { ok = false, error = TEMPORARY_ERROR })
        return
    end
    if player.character then
        TriggerClientEvent('gf_lobby:createResult', player.route, { ok = false, error = 'Tu as déjà un personnage.' })
        return
    end

    local now = GetGameTimer()
    if now - player.lastCreate < 2000 then
        TriggerClientEvent('gf_lobby:createResult', player.route, { ok = false, error = 'Patiente avant de réessayer.' })
        return
    end
    player.lastCreate = now

    -- Plus de champ nom dans l'éditeur : le personnage prend le pseudo FiveM.
    if type(payload) == 'table' then payload.name = Etat.nomPersonnage(auteur) end
    local character = normalizeCharacter(payload)
    if not character then
        TriggerClientEvent('gf_lobby:createResult', player.route, { ok = false, error = INVALID_ERROR })
        return
    end
    if player.saving then
        TriggerClientEvent('gf_lobby:createResult', player.route, { ok = false, error = BUSY_ERROR })
        return
    end

    -- Le personnage n'apparaît qu'une fois la base d'accord.
    player.saving = true
    local accepted, reason = saveCharacter(player, character, function(ok)
        player.saving = false
        if not Etat.actuel(auteur, player) then return end
        if not ok then
            TriggerClientEvent('gf_lobby:createResult', player.route, { ok = false, error = SAVE_ERROR })
            return
        end
        player.character = character

        TriggerClientEvent('gf_lobby:createResult', player.route, { ok = true })
        notify(auteur, 'Personnage créé. Bienvenue dans le lobby.', 'success')
        -- L'escouade d'abord : l'état immédiat du joueur annule alors son envoi groupé.
        if player.partyId then broadcastParty(player.partyId) end
        sendState(auteur)
        broadcastQueueState()
    end)
    if not accepted then
        player.saving = false
        if not Etat.actuel(auteur, player) then return end
        TriggerClientEvent('gf_lobby:createResult', player.route, {
            ok = false,
            error = refusal(reason, INVALID_ERROR),
        })
    end
end)

-- Mise à jour de l'apparence depuis l'éditeur (onglet Personnage). Le nom, le
-- genre et la seed ne bougent pas : seuls l'apparence et la carnation changent.
RegisterNetEvent('gf_lobby:updateAppearance', function(payload)
    local player = ensurePlayer(source)
    local auteur = player and player.uid
    if not player or not player.character or not player.inLobby then return end
    if player.temporary then
        TriggerClientEvent('gf_lobby:appearanceResult', player.route, { ok = false, error = TEMPORARY_ERROR })
        return
    end

    local now = GetGameTimer()
    if now - player.lastAppearance < 1000 then
        TriggerClientEvent('gf_lobby:appearanceResult', player.route, {
            ok = false,
            error = 'Patiente avant de réessayer.',
        })
        return
    end
    player.lastAppearance = now

    if type(payload) ~= 'table'
        or type(GFLobbyAppearanceSchema) ~= 'table'
        or type(GFLobbyAppearanceSchema.normalize) ~= 'function' then
        TriggerClientEvent('gf_lobby:appearanceResult', player.route, {
            ok = false,
            error = 'Apparence invalide.',
        })
        return
    end

    local skin = player.character.skin
    local requestedSkin = tonumber(payload.skin)
    if requestedSkin and requestedSkin == requestedSkin then
        skin = math.floor(requestedSkin)
        if skin < 0 then skin = 0 end
        if skin > Config.Character.skins - 1 then skin = Config.Character.skins - 1 end
    end

    -- Le genre peut changer en édition (ADR 0007) : l'apparence est alors
    -- normalisée pour le nouveau corps.
    local gender = GFLobbyAppearanceSchema.genreEdite(player.character.gender, payload.gender)
    local appearance = GFLobbyAppearanceSchema.normalize(
        payload.appearance,
        gender,
        player.character.seed,
        skin
    )

    local edited = {}
    for key, value in pairs(player.character) do edited[key] = value end
    edited.appearance, edited.skin, edited.gender = appearance, skin, gender
    if player.saving then
        TriggerClientEvent('gf_lobby:appearanceResult', player.route, { ok = false, error = BUSY_ERROR })
        return
    end

    player.saving = true
    local accepted, reason = saveCharacter(player, edited, function(ok)
        player.saving = false
        if not Etat.actuel(auteur, player) then return end
        if not ok then
            TriggerClientEvent('gf_lobby:appearanceResult', player.route, { ok = false, error = SAVE_ERROR })
            return
        end
        player.character = edited

        TriggerClientEvent('gf_lobby:appearanceResult', player.route, { ok = true })
        notify(auteur, 'Apparence enregistrée.', 'success')
        if player.partyId then broadcastParty(player.partyId) end
        sendState(auteur)
    end)
    if not accepted then
        player.saving = false
        if not Etat.actuel(auteur, player) then return end
        TriggerClientEvent('gf_lobby:appearanceResult', player.route, {
            ok = false,
            error = refusal(reason, 'Apparence invalide.'),
        })
    end
end)

RegisterNetEvent('gf_lobby:requestState', function()
    local player = ensurePlayer(source)
    local auteur = player and player.uid
    if not player then return end

    local now = GetGameTimer()
    if now - player.lastState < Config.RequestCooldownMs then return end
    player.lastState = now

    -- Ne jamais anticiper la création de party sur un mode nil/indisponible :
    -- gf_core n'a pas encore décidé, on renvoie un état sans fermer la NUI.
    local ok, mode
    if not player.inLobby then
        ok, mode = pcall(function() return exports.gf_core:GetMode(player.route) end)
        if not Etat.actuel(auteur, player) then return end
        if ok and mode and mode ~= 'lobby' then
            -- Le joueur est réellement dans un autre mode : la NUI doit se fermer.
            TriggerClientEvent('gf_lobby:close', player.route)
            return
        end
        if ok and mode == 'lobby' then
            -- Mode lobby explicite : recovery idempotent.
            joinLobby(auteur)
        elseif not ok or not mode then
            print(('[gf_lobby] requestState %s : gf_core sans mode, état sans join'):format(player.uid))
        end
    end
    sendState(auteur)
end)

AddEventHandler('playerJoining', function()
    local v = GfVisites.lire(tonumber(source))
    if v and not v.arrivee then v.arrivee = GetGameTimer() end
end)

-- Les profils se choisissent par UID. Le service de statistiques reçoit
-- l'adresse de la visite confirmée uniquement au moment de la demande.
RegisterNetEvent('gf_lobby:profile', function(id, request)
    local auteur = Etat.uid(source)
    local player, target = Players[auteur], type(id) == 'number' and Players[id]
    if not player or not player.inLobby or not Etat.actuel(id, target) or not target.inLobby then return end
    if type(request) ~= 'number' or request < 1 or request > 2147483647 or request % 1 ~= 0 then return end
    local party = findParty(auteur)
    if auteur ~= id and (not party or findParty(id) ~= party) then return end
    local now = GetGameTimer()
    if player.lastProfile and now - player.lastProfile < 150 then return end
    player.lastProfile = now
    local function answer(stats)
        if not Etat.actuel(auteur, player) or not Etat.actuel(id, target) or not player.inLobby or not target.inLobby then return end
        if auteur ~= id and (findParty(auteur) ~= party or findParty(id) ~= party) then return end
        if stats then stats.session = math.floor((GetGameTimer() - target.arrivee) / 1000) end
        TriggerClientEvent('gf_lobby:profileResult', player.route, { id = id, request = request, stats = stats })
    end
    if GetResourceState('gf_stats') ~= 'started' then return answer(nil) end
    local ok = pcall(function() exports.gf_stats:GetPlayerStats(target.route, answer, true) end)
    if not ok then answer(nil) end
end)

RegisterNetEvent('gf_lobby:requestPlayers', function()
    local auteur = Etat.uid(source)
    if not auteur then return end
    local player = Players[auteur]
    local party = findParty(auteur)
    if not player or not player.inLobby or not party then return end

    -- Anti-spam : une requête trop rapprochée est ignorée. La NUI demande la
    -- liste à l'ouverture de la modale (timer 5 s), pas en boucle.
    local now = GetGameTimer()
    if now - player.lastPlayers < Config.RequestCooldownMs then return end
    player.lastPlayers = now

    local list = {}
    for other, candidat in pairs(Players) do
        if other ~= auteur and candidat.inLobby and candidat.character
            and candidat.partyId ~= party.id and Etat.actuel(other, candidat) then
            local otherParty = findParty(other)
            list[#list + 1] = {
                id = other,
                name = displayNameOf(other),
                avatar = Etat.avatarOf(other),
                partySize = otherParty and #otherParty.members or 1,
            }
        end
    end
    table.sort(list, function(a, b) return a.name:lower() < b.name:lower() end)
    if Etat.actuel(auteur, player) then
        TriggerClientEvent('gf_lobby:players', player.route, { players = list })
    end
end)

local numeroInvitation = 0
RegisterNetEvent('gf_lobby:invite', function(payload)
    local auteur = Etat.uid(source)
    if not auteur then return end
    local target = tonumber(type(payload) == 'table' and payload.id or payload)
    local player = Players[auteur]
    local party = findParty(auteur)
    if not player or not player.inLobby or not party then return end
    if not player.character then
        notify(auteur, 'Crée ton personnage avant d’inviter.', 'error')
        return
    end
    if not target or target == auteur then
        notify(auteur, 'Joueur invalide.', 'error')
        return
    end

    local targetPlayer = Players[target]
    if not Etat.actuel(target, targetPlayer) or not targetPlayer.inLobby then
        notify(auteur, 'Ce joueur n’est pas dans le lobby.', 'error')
        return
    end
    if not targetPlayer.character then
        notify(auteur, 'Ce joueur doit créer un personnage avant d’être invité.', 'error')
        return
    end
    if targetPlayer.partyId == party.id then
        notify(auteur, 'Ce joueur est déjà dans ton escouade.', 'error')
        return
    end
    if #party.members >= Config.Party.maxSize then
        notify(auteur, "L'escouade est complète.", 'error')
        return
    end

    local now = os.time()
    if now - player.lastInvite < Config.Party.inviteCooldown then
        notify(auteur, 'Patiente avant d’envoyer une autre invitation.', 'info')
        return
    end
    player.lastInvite = now

    numeroInvitation = numeroInvitation + 1
    local invite = {
        inviteId = ('inv-%d-%d-%d'):format(now, GetGameTimer(), numeroInvitation),
        partyId = party.id,
        from = auteur,
        auteur = player,
        destinataire = targetPlayer,
        expiresAt = now + Config.Party.inviteTimeout,
    }
    local envoi = invitePayload(invite)
    local nom = displayNameOf(target)
    if not Etat.actuel(auteur, player) or not Etat.actuel(target, targetPlayer) then return end
    Invites[target] = invite
    TriggerClientEvent('gf_lobby:invite', targetPlayer.route, envoi)
    TriggerClientEvent('gf_lobby:inviteResult', player.route, {
        ok = true,
        message = ('Invitation envoyée à %s.'):format(nom),
    })

    SetTimeout(Config.Party.inviteTimeout * 1000, function()
        if Invites[target] == invite then
            Invites[target] = nil
        end
    end)
end)

RegisterNetEvent('gf_lobby:respondInvite', function(payload)
    local auteur = Etat.uid(source)
    if not auteur then return end
    local invite = clearExpiredInvite(auteur)

    if not invite or type(payload) ~= 'table' or type(payload.accept) ~= 'boolean'
        or invite.partyId ~= payload.partyId or invite.inviteId ~= payload.inviteId then
        notify(auteur, 'Invitation expirée ou introuvable.', 'error')
        return
    end

    if not payload.accept then
        Invites[auteur] = nil
        TriggerClientEvent('gf_lobby:inviteResult', Players[auteur].route, { ok = true, message = 'Invitation refusée.' })
        return
    end

    acceptInvite(auteur, invite)
end)

RegisterNetEvent('gf_lobby:leaveParty', function()
    local auteur = Etat.uid(source)
    if auteur then leaveParty(auteur) end
end)

RegisterNetEvent('gf_lobby:kickMember', function(payload)
    local auteur = Etat.uid(source)
    if not auteur then return end
    local target = tonumber(type(payload) == 'table' and payload.id or payload)
    if not target then
        notify(auteur, 'Joueur invalide.', 'error')
        return
    end
    kickMember(auteur, target)
end)

RegisterNetEvent('gf_lobby:selectMode', function(payload)
    local auteur = Etat.uid(source)
    if not auteur then return end
    local modeId = type(payload) == 'table' and payload.mode or payload
    if type(modeId) ~= 'string' then return end
    -- Annulation de la recherche serveur : le client envoie une table
    -- `{ mode = ..., cancel = true }` via `selectMode`. Le relais transmet la
    -- table telle quelle ; `cancelQueue` vérifie ensuite les droits du chef.
    if type(payload) == 'table' and payload.cancel == true then
        cancelQueue(auteur)
        return
    end
    selectMode(auteur, modeId)
end)

RegisterNetEvent('gf_lobby:play', function(payload)
    local auteur = Etat.uid(source)
    if not auteur then return end
    local modeId = type(payload) == 'table' and payload.mode or payload
    if type(modeId) ~= 'string' then return end
    launchParty(auteur, modeId)
end)

-- Vote pour la carte du prochain match d'Attaque de zone. `id = false` (ou le
-- même id que le vote courant) annule le vote. Les votes des joueurs hors file
-- ne sont pas acceptés.
RegisterNetEvent('gf_lobby:voteMap', function(payload)
    local auteur = Etat.uid(source)
    if not auteur or not Lancement.votePossible(auteur, payload) then return end
    local player = Players[auteur]
    local party = findParty(auteur)
    if not player or not player.inLobby or not party or not LobbyQueue.has(Queue, party.id) then
        notify(auteur, 'Inscris ton escouade dans la file pour voter.', 'error')
        return
    end

    local now = GetGameTimer()
    if now - player.lastVote < 500 then return end
    player.lastVote = now

    payload = type(payload) == 'table' and payload or {}
    local id = payload.id
    if id == false or (type(id) == 'string' and id == Votes[auteur]) then
        Votes[auteur] = nil
    else
        local known = type(id) == 'string' and id ~= '' and #id <= 64
        if known then
            known = false
            for _, choice in ipairs(mapChoices(Queue.entries[party.id].mode)) do
                if choice.id == id then known = true break end
            end
        end
        if not known then
            notify(auteur, 'Carte inconnue.', 'error')
            return
        end
        Votes[auteur] = id
    end
    changementFile({ auteur })
end)
-- ---------------------------------------------------------------------------
--  Cycle de vie
-- ---------------------------------------------------------------------------

AddEventHandler('gf:modeJoined', function(route, mode)
    local player = ensurePlayer(route)
    if not player then return end
    local auteur = player.uid
    if mode == 'lobby' then
        joinLobby(auteur)
    else
        if mode == 'staff' then
            local party = findParty(auteur)
            if party and LobbyQueue.has(Queue, party.id) then cancelQueue(party.leader) end
        end
        leaveLobby(auteur)
    end
end)

AddEventHandler('gf:modeLeft', function(route)
    local uid = Etat.uid(route)
    if uid then leaveLobby(uid) end
end)

GfVisites.auRetrait(function(v)
    local auteur = v.uid
    local player = Players[auteur]
    if not player or player.visite ~= v then return end
    player.inLobby = false
    Votes[auteur] = nil
    removeFromParty(auteur)
    broadcastQueueState()
    Invites[auteur] = nil
    for target, invite in pairs(Invites) do
        if invite.from == auteur then Invites[target] = nil end
    end
    Etat.oublierLecture(player)
    Players[auteur] = nil
end)

-- Réouverture explicite de la même visite. Conserver le groupe et sa durée
-- de présence, détacher toute demande ou confirmation de l'ancien jeton.
AddEventHandler('gf_db:sessionRouverte', function(route, compte, jeton)
    local v = Etat.rouvrir(route, compte, jeton)
    if not v then return end
    local uid = v.uid
    local avant = Players[uid]
    if avant and avant.visite == v then return end
    if avant then
        Votes[uid], Invites[uid] = nil, nil
        if avant.inLobby then TriggerClientEvent('gf_lobby:matchPrompt', route, { phase = 'retry' }) end
        Etat.oublierLecture(avant)
        Players[uid] = nil
    end
    local player = ensurePlayer(route, avant and avant.partyId, avant and avant.arrivee)
    if player and exports.gf_core:GetMode(route) == 'lobby' and Etat.actuel(uid, player) then joinLobby(uid) end
end)

AddEventHandler('onResourceStop', function(resource)
    if resource ~= RESOURCE then return end
    Etat.flushCharacters()
    for _, adresse in ipairs(GetPlayers()) do
        local target = tonumber(adresse)
        if target then
            TriggerClientEvent('gf_lobby:close', target)
        end
    end
end)

CreateThread(function()
    Wait(500)

    for _, adresse in ipairs(GetPlayers()) do
        local player = ensurePlayer(tonumber(adresse))
        if player then
            local ok, mode = pcall(function() return exports.gf_core:GetMode(player.route) end)
            if ok and mode == 'lobby' and Etat.actuel(player.uid, player) then joinLobby(player.uid) end
        end
    end
end)
