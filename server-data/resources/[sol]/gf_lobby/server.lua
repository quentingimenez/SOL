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

exports('EnRecherche', function(src)
    local party = Etat.findParty(src)
    return party ~= nil and LobbyQueue.has(Queue, party.id)
end)
local notify = Etat.notify
local ensurePlayer = Etat.ensurePlayer
local findParty = Etat.findParty
local displayNameOf = Etat.displayNameOf
local normalizeCharacter = Etat.normalizeCharacter
local saveCharacter = Etat.saveCharacter
local resetCharacter = Etat.resetCharacter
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
    local src = source
    local player = ensurePlayer(src)
    if not player or not player.inLobby then return end
    if player.temporary then
        TriggerClientEvent('gf_lobby:createResult', src, { ok = false, error = TEMPORARY_ERROR })
        return
    end
    if player.character then
        TriggerClientEvent('gf_lobby:createResult', src, { ok = false, error = 'Tu as déjà un personnage.' })
        return
    end

    local now = GetGameTimer()
    if now - player.lastCreate < 2000 then
        TriggerClientEvent('gf_lobby:createResult', src, { ok = false, error = 'Patiente avant de réessayer.' })
        return
    end
    player.lastCreate = now

    -- Plus de champ nom dans l'éditeur : le personnage prend le pseudo FiveM.
    if type(payload) == 'table' then payload.name = Etat.nomPersonnage(src) end
    local character = normalizeCharacter(payload)
    if not character then
        TriggerClientEvent('gf_lobby:createResult', src, { ok = false, error = INVALID_ERROR })
        return
    end
    if player.saving then
        TriggerClientEvent('gf_lobby:createResult', src, { ok = false, error = BUSY_ERROR })
        return
    end

    -- Le personnage n'apparaît qu'une fois la base d'accord.
    player.saving = true
    local accepted, reason = saveCharacter(player, character, function(ok)
        player.saving = false
        if Players[src] ~= player then return end
        if not ok then
            TriggerClientEvent('gf_lobby:createResult', src, { ok = false, error = SAVE_ERROR })
            return
        end
        player.character = character

        TriggerClientEvent('gf_lobby:createResult', src, { ok = true })
        notify(src, 'Personnage créé. Bienvenue dans le lobby.', 'success')
        -- L'escouade d'abord : l'état immédiat du joueur annule alors son envoi groupé.
        if player.partyId then broadcastParty(player.partyId) end
        sendState(src)
        broadcastQueueState()
    end)
    if not accepted then
        player.saving = false
        TriggerClientEvent('gf_lobby:createResult', src, {
            ok = false,
            error = refusal(reason, INVALID_ERROR),
        })
    end
end)

-- Mise à jour de l'apparence depuis l'éditeur (onglet Personnage). Le nom, le
-- genre et la seed ne bougent pas : seuls l'apparence et la carnation changent.
RegisterNetEvent('gf_lobby:updateAppearance', function(payload)
    local src = source
    local player = ensurePlayer(src)
    if not player or not player.character or not player.inLobby then return end
    if player.temporary then
        TriggerClientEvent('gf_lobby:appearanceResult', src, { ok = false, error = TEMPORARY_ERROR })
        return
    end

    local now = GetGameTimer()
    if now - player.lastAppearance < 1000 then
        TriggerClientEvent('gf_lobby:appearanceResult', src, {
            ok = false,
            error = 'Patiente avant de réessayer.',
        })
        return
    end
    player.lastAppearance = now

    if type(payload) ~= 'table'
        or type(GFLobbyAppearanceSchema) ~= 'table'
        or type(GFLobbyAppearanceSchema.normalize) ~= 'function' then
        TriggerClientEvent('gf_lobby:appearanceResult', src, {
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
        TriggerClientEvent('gf_lobby:appearanceResult', src, { ok = false, error = BUSY_ERROR })
        return
    end

    player.saving = true
    local accepted, reason = saveCharacter(player, edited, function(ok)
        player.saving = false
        if Players[src] ~= player then return end
        if not ok then
            TriggerClientEvent('gf_lobby:appearanceResult', src, { ok = false, error = SAVE_ERROR })
            return
        end
        player.character = edited

        TriggerClientEvent('gf_lobby:appearanceResult', src, { ok = true })
        notify(src, 'Apparence enregistrée.', 'success')
        if player.partyId then broadcastParty(player.partyId) end
        sendState(src)
    end)
    if not accepted then
        player.saving = false
        TriggerClientEvent('gf_lobby:appearanceResult', src, {
            ok = false,
            error = refusal(reason, 'Apparence invalide.'),
        })
    end
end)

RegisterNetEvent('gf_lobby:requestState', function()
    local src = source
    local player = ensurePlayer(src)
    if not player then return end

    local now = GetGameTimer()
    if now - player.lastState < Config.RequestCooldownMs then return end
    player.lastState = now

    -- Ne jamais anticiper la création de party sur un mode nil/indisponible :
    -- gf_core n'a pas encore décidé, on renvoie un état sans fermer la NUI.
    local ok, mode
    if not player.inLobby then
        ok, mode = pcall(function() return exports.gf_core:GetMode(src) end)
        if ok and mode and mode ~= 'lobby' then
            -- Le joueur est réellement dans un autre mode : la NUI doit se fermer.
            TriggerClientEvent('gf_lobby:close', src)
            return
        end
        if ok and mode == 'lobby' then
            -- Mode lobby explicite : recovery idempotent.
            joinLobby(src)
        elseif not ok or not mode then
            print(('[gf_lobby] requestState %s : gf_core sans mode, état sans join'):format(src))
        end
    end
    sendState(src)
end)

local sessions = {}
AddEventHandler('playerJoining', function() sessions[source] = GetGameTimer() end)
AddEventHandler('playerDropped', function() sessions[source] = nil end)

-- Seuls les membres du groupe actuel peuvent être demandés par id serveur.
RegisterNetEvent('gf_lobby:profile', function(id, request)
    local src = source
    local player, target = Players[src], type(id) == 'number' and Players[id]
    if not player or not player.inLobby or not target or not target.inLobby then return end
    if type(request) ~= 'number' or request < 1 or request > 2147483647 then return end
    local party = findParty(src)
    if src ~= id and (not party or findParty(id) ~= party) then return end
    local now = GetGameTimer()
    if player.lastProfile and now - player.lastProfile < 150 then return end
    player.lastProfile = now
    local function answer(stats)
        if Players[src] ~= player or Players[id] ~= target or not player.inLobby then return end
        if src ~= id and (findParty(src) ~= party or findParty(id) ~= party) then return end
        if stats and sessions[id] then stats.session = math.floor((GetGameTimer() - sessions[id]) / 1000) end
        TriggerClientEvent('gf_lobby:profileResult', src, { id = id, request = request, stats = stats })
    end
    if GetResourceState('gf_stats') ~= 'started' then return answer(nil) end
    local ok = pcall(function() exports.gf_stats:GetPlayerStats(id, answer, true) end)
    if not ok then answer(nil) end
end)

RegisterNetEvent('gf_lobby:requestPlayers', function()
    local src = source
    local player = Players[src]
    local party = findParty(src)
    if not player or not player.inLobby or not party then return end

    -- Anti-spam : une requête trop rapprochée est ignorée. La NUI demande la
    -- liste à l'ouverture de la modale (timer 5 s), pas en boucle.
    local now = GetGameTimer()
    if now - player.lastPlayers < Config.RequestCooldownMs then return end
    player.lastPlayers = now

    local list = {}
    for _, rawId in ipairs(GetPlayers()) do
        local other = tonumber(rawId)
        if other and other ~= src then
            -- Lecture seule : ne pas joindre/resync un autre joueur depuis la
            -- modale (aucun effet de bord sur son bucket ni sa party).
            local otherPlayer = Players[other]
            if otherPlayer and otherPlayer.inLobby and otherPlayer.character then
                local inParty = false
                for _, member in ipairs(party.members) do
                    if member == other then inParty = true break end
                end
                if not inParty then
                    local otherParty = findParty(other)
                    list[#list + 1] = {
                        id = other,
                        name = displayNameOf(other),
                        avatar = Etat.avatarOf(other),
                        partySize = otherParty and #otherParty.members or 1,
                    }
                end
            end
        end
    end
    table.sort(list, function(a, b) return a.name:lower() < b.name:lower() end)

    TriggerClientEvent('gf_lobby:players', src, { players = list })
end)

RegisterNetEvent('gf_lobby:invite', function(payload)
    local src = source
    local target = tonumber(type(payload) == 'table' and payload.id or payload)
    local player = Players[src]
    local party = findParty(src)
    if not player or not player.inLobby or not party then return end
    if not player.character then
        notify(src, 'Crée ton personnage avant d’inviter.', 'error')
        return
    end
    if not target or target == src then
        notify(src, 'Joueur invalide.', 'error')
        return
    end

    local targetPlayer = Players[target]
    if not targetPlayer or not targetPlayer.inLobby then
        notify(src, 'Ce joueur n’est pas dans le lobby.', 'error')
        return
    end
    if not targetPlayer.character then
        notify(src, 'Ce joueur doit créer un personnage avant d’être invité.', 'error')
        return
    end
    if targetPlayer.partyId == party.id then
        notify(src, 'Ce joueur est déjà dans ton escouade.', 'error')
        return
    end
    if #party.members >= Config.Party.maxSize then
        notify(src, "L'escouade est complète.", 'error')
        return
    end

    local now = os.time()
    if now - player.lastInvite < Config.Party.inviteCooldown then
        notify(src, 'Patiente avant d’envoyer une autre invitation.', 'info')
        return
    end
    player.lastInvite = now

    local invite = {
        partyId = party.id,
        from = src,
        expiresAt = now + Config.Party.inviteTimeout,
    }
    Invites[target] = invite
    TriggerClientEvent('gf_lobby:invite', target, invitePayload(invite))
    TriggerClientEvent('gf_lobby:inviteResult', src, {
        ok = true,
        message = ('Invitation envoyée à %s.'):format(displayNameOf(target)),
    })

    SetTimeout(Config.Party.inviteTimeout * 1000, function()
        if Invites[target] == invite then
            Invites[target] = nil
        end
    end)
end)

RegisterNetEvent('gf_lobby:respondInvite', function(payload)
    local src = source
    local partyId = tonumber(type(payload) == 'table' and payload.partyId or nil)
    local accept = type(payload) == 'table' and payload.accept == true
    local invite = clearExpiredInvite(src)

    if not invite or not partyId or invite.partyId ~= partyId then
        notify(src, 'Invitation expirée ou introuvable.', 'error')
        return
    end

    if not accept then
        Invites[src] = nil
        TriggerClientEvent('gf_lobby:inviteResult', src, { ok = true, message = 'Invitation refusée.' })
        return
    end

    acceptInvite(src, invite)
end)

RegisterNetEvent('gf_lobby:leaveParty', function()
    leaveParty(source)
end)

RegisterNetEvent('gf_lobby:kickMember', function(payload)
    local src = source
    local target = tonumber(type(payload) == 'table' and payload.id or payload)
    if not target then
        notify(src, 'Joueur invalide.', 'error')
        return
    end
    kickMember(src, target)
end)

RegisterNetEvent('gf_lobby:selectMode', function(payload)
    local src = source
    local modeId = type(payload) == 'table' and payload.mode or payload
    if type(modeId) ~= 'string' then return end
    -- Annulation de la recherche serveur : le client envoie une table
    -- `{ mode = ..., cancel = true }` via `selectMode`. Le relais transmet la
    -- table telle quelle ; `cancelQueue` vérifie ensuite les droits du chef.
    if type(payload) == 'table' and payload.cancel == true then
        cancelQueue(src)
        return
    end
    selectMode(src, modeId)
end)

RegisterNetEvent('gf_lobby:play', function(payload)
    local src = source
    local modeId = type(payload) == 'table' and payload.mode or payload
    if type(modeId) ~= 'string' then return end
    launchParty(src, modeId)
end)

-- Vote pour la carte du prochain match d'Attaque de zone. `id = false` (ou le
-- même id que le vote courant) annule le vote. Les votes des joueurs hors file
-- ne sont pas acceptés.
RegisterNetEvent('gf_lobby:voteMap', function(payload)
    if not Lancement.votePossible(source, payload) then return end
    local src = source
    local player = Players[src]
    local party = findParty(src)
    if not player or not player.inLobby or not party or not LobbyQueue.has(Queue, party.id) then
        notify(src, 'Inscris ton escouade dans la file pour voter.', 'error')
        return
    end

    local now = GetGameTimer()
    if now - player.lastVote < 500 then return end
    player.lastVote = now

    payload = type(payload) == 'table' and payload or {}
    local id = payload.id
    if id == false or (type(id) == 'string' and id == Votes[src]) then
        Votes[src] = nil
    else
        local known = type(id) == 'string' and id ~= '' and #id <= 64
        if known then
            known = false
            for _, choice in ipairs(mapChoices(Queue.entries[party.id].mode)) do
                if choice.id == id then known = true break end
            end
        end
        if not known then
            notify(src, 'Carte inconnue.', 'error')
            return
        end
        Votes[src] = id
    end
    changementFile({ src })
end)
-- ---------------------------------------------------------------------------
--  Cycle de vie
-- ---------------------------------------------------------------------------

AddEventHandler('gf:modeJoined', function(src, mode)
    src = tonumber(src)
    if not src then return end
    ensurePlayer(src)
    if mode == 'lobby' then
        joinLobby(src)
    else
        if mode == 'staff' then
            local party = findParty(src)
            if party and LobbyQueue.has(Queue, party.id) then cancelQueue(party.leader) end
        end
        leaveLobby(src)
    end
end)

AddEventHandler('gf:modeLeft', function(src, _mode)
    src = tonumber(src)
    if not src then return end
    leaveLobby(src)
end)

AddEventHandler('playerDropped', function(_reason)
    local src = source
    local player = Players[src]
    if not player then return end

    player.inLobby = false
    Votes[src] = nil
    removeFromParty(src)
    broadcastQueueState()
    Invites[src] = nil
    for target, invite in pairs(Invites) do
        if invite.from == src then Invites[target] = nil end
    end
    Players[src] = nil
end)

AddEventHandler('onResourceStop', function(resource)
    if resource ~= RESOURCE then return end
    Etat.flushCharacters()
    for _, src in ipairs(GetPlayers()) do
        local target = tonumber(src)
        if target then
            TriggerClientEvent('gf_lobby:close', target)
        end
    end
end)

RegisterCommand('resetchar', function(src, args)
    src = tonumber(src) or 0
    if src ~= 0 and not exports.gf_core:Peut(src, 'resetchar') then
        notify(src, 'Accès administrateur requis.', 'error')
        return
    end

    local target = tonumber(args[1])
    if not target then
        if src == 0 then
            print('Usage : resetchar <id>')
        else
            notify(src, 'Usage : /resetchar <id>', 'info')
        end
        return
    end
    if not GetPlayerName(target) then
        if src == 0 then
            print(('Joueur %d introuvable.'):format(target))
        else
            notify(src, 'Joueur introuvable.', 'error')
        end
        return
    end
    -- Hiérarchie : on ne remet pas à zéro un rôle égal ou supérieur, ni soi-même.
    if src ~= 0 and not exports.gf_core:Peut(src, 'resetchar', target) then
        notify(src, 'Tu ne peux pas agir sur ce joueur.', 'error')
        return
    end

    local player = ensurePlayer(target)
    local function tellAdmin(text)
        if src == 0 then print(text) else notify(src, text, 'error') end
    end
    if player.saving then
        tellAdmin(('Personnage du joueur %d : enregistrement en cours, réessaie.'):format(target))
        return
    end

    player.saving = true
    local accepted = resetCharacter(player, function(ok)
        player.saving = false
        if Players[target] ~= player then return end
        if not ok then
            tellAdmin(('Réinitialisation du joueur %d non enregistrée : la base ne répond pas.')
                :format(target))
            return
        end
        player.character, player.temporary = nil, false
        if player.inLobby then
            if player.partyId then broadcastParty(player.partyId) end
            sendState(target)
            broadcastQueueState()
        end
        notify(target, 'Ton personnage a été réinitialisé.', 'info')

        if src ~= 0 then notify(src, 'Personnage réinitialisé.', 'success') end

        if GetResourceState('gf_admin') == 'started' then
            pcall(function() exports.gf_admin:LogAction(src, 'resetchar', target, 'personnage') end)
        end
    end)
    if not accepted then
        player.saving = false
        tellAdmin(('Personnage du joueur %d pas encore chargé : réessaie.'):format(target))
    end
end, false)

CreateThread(function()
    Wait(500)

    for _, rawId in ipairs(GetPlayers()) do
        local src = tonumber(rawId)
        if src then
            ensurePlayer(src)
            local ok, mode = pcall(function()
                return exports.gf_core:GetMode(src)
            end)
            if ok and mode == 'lobby' then
                joinLobby(src)
            end
        end
    end
end)
