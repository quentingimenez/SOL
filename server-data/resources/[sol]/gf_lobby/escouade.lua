-- =============================================================================
--  gf_lobby - ESCOUADES ET INVITATIONS
--  Creation, depart, invitation, exclusion et choix du mode.
-- =============================================================================

local Etat = GfLobbyEtat
local Fichier = GfLobbyFichier
local Players = Etat.Players
local Parties = Etat.Parties
local Invites = Etat.Invites
local Votes = Etat.Votes
local Queue = Etat.Queue
local findParty = Etat.findParty
local displayNameOf = Etat.displayNameOf
local notify = Etat.notify
local sendState = Etat.sendState
local broadcastParty = Etat.broadcastParty
local defaultModeId = Etat.defaultModeId
local setBucket = Etat.setBucket
local findMode = Etat.findMode
local isModeAvailable = Etat.isModeAvailable
local broadcastQueueState = Fichier.broadcastQueueState

local nextPartyId = 1

local function createParty(uid)
    local player = Players[uid]
    if not player then return nil end

    local id = nextPartyId
    nextPartyId = nextPartyId + 1

    local party = {
        id = id,
        leader = uid,
        members = { uid },
        selectedMode = defaultModeId(),
        launching = false,
    }
    Parties[id] = party
    player.partyId = id
    setBucket(uid, id)
    return party
end

local function removeFromParty(uid)
    local player = Players[uid]
    -- Changement d'escouade (ou déconnexion) : le vote n'est plus légitime.
    Votes[uid] = nil
    if not player then return end

    local party = findParty(uid)
    if not party then
        player.partyId = nil
        return
    end

    local index = nil
    for i, member in ipairs(party.members) do
        if member == uid then
            index = i
            break
        end
    end
    if not index then
        player.partyId = nil
        return
    end

    table.remove(party.members, index)
    player.partyId = nil

    if #party.members == 0 then
        -- Escouade dissoute : on garde son id local pour purger la file.
        local partyId = party.id
        Parties[partyId] = nil
        LobbyQueue.leave(Queue, partyId)
        broadcastQueueState()
        return
    end

    if party.leader == uid then
        party.leader = party.members[1]
        notify(party.leader, "Tu es le nouveau chef de l'escouade.", 'info')
    end

    broadcastParty(party.id)
end

local function joinLobby(uid)
    local player = Players[uid]
    if not Etat.actuel(uid, player) then return end
    -- Personnage pas encore lu en base : un état sans personnage ouvrirait le
    -- créateur à tort. characters.lua rappelle joinLobby à la fin de la lecture.
    if not player.characterReady then return end

    player.inLobby = true
    if not findParty(uid) then
        createParty(uid)
    end
    setBucket(uid, player.partyId)
    broadcastParty(player.partyId)
    broadcastQueueState()
end

-- Fin de la custom de voiture (gf_inventory) : remet un joueur du lobby dans le
-- monde de son escouade actuelle. Rend false s'il n'est pas au lobby.
exports('RestoreLobbyWorld', function(route)
    local uid = Etat.uid(route)
    local party = findParty(uid)
    if not party or not Etat.actuel(uid, Players[uid]) or not Players[uid].inLobby then return false end
    setBucket(uid, party.id)
    return true
end)

local function leaveLobby(uid)
    local player = Players[uid]
    if not player or not player.inLobby then return end

    -- L'escouade est conservée pendant le match : seul inLobby change, la
    -- partyId reste pour retrouver l'escouade au retour dans le lobby.
    player.inLobby = false
    Invites[uid] = nil
    for cible, invite in pairs(Invites) do
        if invite.partyId == player.partyId then Invites[cible] = nil end
    end
    broadcastParty(player.partyId)
    broadcastQueueState()
    if Etat.actuel(uid, player) then TriggerClientEvent('gf_lobby:close', player.route) end
end

local function invitePayload(invite)
    local party = Parties[invite.partyId]
    local leader = party and party.leader or invite.from
    return {
        inviteId = invite.inviteId,
        partyId = invite.partyId,
        from = {
            id = Players[invite.from].uid,
            name = displayNameOf(invite.from),
        },
        leader = {
            id = Players[leader].uid,
            name = displayNameOf(leader),
        },
        expiresIn = math.max(0, invite.expiresAt - os.time()) * 1000,
    }
end

local function clearExpiredInvite(target)
    local invite = Invites[target]
    if not invite then return nil end
    if os.time() >= invite.expiresAt then
        Invites[target] = nil
        return nil
    end
    return invite
end

local function acceptInvite(uid, invite)
    local player = Players[uid]
    local party = Parties[invite.partyId]
    if not player or not player.inLobby then
        notify(uid, "Tu n'es plus dans le lobby.", 'error')
        return
    end
    if not player.character then
        notify(uid, 'Crée ton personnage avant de rejoindre une escouade.', 'error')
        return
    end
    local chef = party and Players[party.leader]
    if not party or party.launching or not chef or not chef.inLobby or not Etat.actuel(party.leader, chef)
        or not Etat.actuel(invite.from, invite.auteur) or not invite.auteur.inLobby or findParty(invite.from) ~= party
        or not Etat.actuel(uid, invite.destinataire) or LobbyQueue.has(Queue, party.id) then
        Invites[uid] = nil
        notify(uid, "Cette invitation n'est plus valable.", 'error')
        return
    end
    if #party.members >= Config.Party.maxSize then
        notify(uid, "L'escouade est complète.", 'error')
        return
    end
    for _, member in ipairs(party.members) do
        if member == uid then
            notify(uid, 'Tu fais déjà partie de cette escouade.', 'error')
            return
        end
    end

    local current = findParty(uid)
    if current and #current.members > 1 then
        notify(uid, "Quitte ton escouade actuelle avant d'en rejoindre une autre.", 'error')
        return
    end

    if current then
        removeFromParty(uid)
    end
    Invites[uid] = nil

    party.members[#party.members + 1] = uid
    player.partyId = party.id
    setBucket(uid, party.id)
    notify(uid, "Tu as rejoint l'escouade.", 'success')
    broadcastParty(party.id)
    broadcastQueueState()
end

local function leaveParty(uid)
    local player = Players[uid]
    local party = findParty(uid)
    if not player or not player.inLobby or not party then
        notify(uid, "Tu n'es pas dans une escouade.", 'error')
        return
    end
    if #party.members <= 1 then
        notify(uid, 'Tu es déjà seul dans ton escouade.', 'info')
        return
    end

    removeFromParty(uid)
    createParty(uid)
    sendState(uid)
    broadcastQueueState()
end

local function kickMember(uid, target)
    local player = Players[uid]
    local party = findParty(uid)
    if not player or not party or party.leader ~= uid then
        notify(uid, "Seul le chef peut exclure un membre.", 'error')
        return
    end
    if target == uid then
        notify(uid, 'Tu ne peux pas t’exclure toi-même.', 'error')
        return
    end

    local memberPlayer = Players[target]
    if not Etat.actuel(target, memberPlayer) or memberPlayer.partyId ~= party.id then
        notify(uid, "Ce joueur n'est pas dans ton escouade.", 'error')
        return
    end

    removeFromParty(target)
    -- Recréer une escouade solo uniquement si le joueur est encore dans le
    -- lobby : sinon il resterait 'inLobby=false' avec une party fantôme.
    if memberPlayer.inLobby then
        createParty(target)
        sendState(target)
    end
    notify(target, "Tu as été exclu de l'escouade.", 'info')
    notify(uid, "Membre exclu de l'escouade.", 'success')
    broadcastQueueState()
end

local function selectMode(uid, modeId)
    local player = Players[uid]
    local party = findParty(uid)
    if not player or not party or party.leader ~= uid then
        notify(uid, 'Seul le chef choisit le mode de jeu.', 'error')
        return
    end

    local mode = findMode(modeId)
    if not mode or not isModeAvailable(mode) then
        notify(uid, 'Ce mode n’est pas disponible.', 'error')
        return
    end

    local now = GetGameTimer()
    if now - player.lastMode < Config.Party.modeCooldown * 1000 then
        notify(uid, 'Patiente avant de changer de mode.', 'info')
        return
    end

    player.lastMode = now
    party.selectedMode = mode.id
    broadcastParty(party.id)
end

GfLobbyEscouade = {
    createParty = createParty,
    removeFromParty = removeFromParty,
    joinLobby = joinLobby,
    leaveLobby = leaveLobby,
    invitePayload = invitePayload,
    clearExpiredInvite = clearExpiredInvite,
    acceptInvite = acceptInvite,
    leaveParty = leaveParty,
    kickMember = kickMember,
    selectMode = selectMode,
}
