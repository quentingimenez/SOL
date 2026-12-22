-- =============================================================================
--  gf_lobby - FILE D'ATTENTE
--  Inscription des escouades, votes de carte et etat de la file.
-- =============================================================================

local Etat = GfLobbyEtat
local Players = Etat.Players
local Parties = Etat.Parties
local Votes = Etat.Votes
local Queue = Etat.Queue
local findParty = Etat.findParty
local findMode = Etat.findMode
local isModeAvailable = Etat.isModeAvailable
local notify = Etat.notify

-- Cache des choix de carte exposés par gf_attack. Même une liste vide est
-- mémorisée : sans cela on rappellerait l'export à chaque state pendant 3 s.
local choicesCache = {}
local choicesCacheAt = -math.huge

-- ---------------------------------------------------------------------------
--  File de recherche par escouade (Attaque de zone)
-- ---------------------------------------------------------------------------

local function queueMin(mode)
    if mode == 'domination' then return Config.Matchmaking.dominationMin end
    return (Config.Matchmaking and Config.Matchmaking.attackMin) or 20
end

local function queueMax(mode)
    if mode == 'domination' then return Config.Matchmaking.dominationMax end
    return (Config.Matchmaking and Config.Matchmaking.attackMax) or 30
end

-- Un joueur est éligible s'il est présent, dans le lobby et a un personnage.
local function isEligible(src)
    local player = Players[src]
    return player ~= nil and player.inLobby == true and type(player.character) == 'table'
end

-- Choix de carte proposés par gf_attack, dans l'ordre de la rotation. Le cache
-- couvre 3 s et mémorise aussi une liste vide ; toute erreur d'export donne [].
local function mapChoices(mode)
    if mode == 'domination' then return {{id='nuketown',name='Nuketown',district='Île de Nuketown'}} end
    local now = GetGameTimer()
    if now - choicesCacheAt < 3000 then
        return choicesCache
    end
    choicesCacheAt = now
    choicesCache = {}

    if GetResourceState('gf_attack') ~= 'started' then
        return choicesCache
    end

    local ok, choices = pcall(function()
        return exports.gf_attack:GetMapChoices(true)
    end)
    if not ok or type(choices) ~= 'table' then
        return choicesCache
    end

    for _, choice in ipairs(choices) do
        if type(choice) == 'table'
            and type(choice.id) == 'string'
            and choice.id ~= ''
            and #choice.id <= 64
            and type(choice.name) == 'string' then
            choicesCache[#choicesCache + 1] = { id = choice.id, name = choice.name, center = choice.center, points = choice.points }
        end
    end
    return choicesCache
end

-- Partie de la file commune à tout le lobby, inscrit ou non ; nil si le mode est
-- indisponible.
local function fileCommune(mode)
    local disponible = isModeAvailable(findMode(mode))
    -- Un seul appel pour éviter qu'un rafraîchissement du cache au milieu du
    -- calcul ne donne des votes et des cartes incohérents.
    local choices = mapChoices(mode)
    local size, parties, counts, other = LobbyQueue.summary(Queue, Parties, isEligible, Votes, choices, mode)
    local maps, connues = {}, {}
    for _, choice in ipairs(choices) do
        connues[choice.id] = true
        maps[#maps + 1] = { id = choice.id, name = choice.name, votes = counts[choice.id] or 0 }
    end
    return disponible and { size = size, parties = parties, maps = maps, connues = connues } or nil, other
end

-- ---------------------------------------------------------------------------
--  Diffusion : le petit message `gf_lobby:queue` (file, votes, joueurs par mode,
--  nombre en ligne) part à tout le lobby, regroupé par diffusion.lua. Le calcul
--  est fait une fois puis réutilisé : seuls l'inscription et le vote changent
--  d'un joueur à l'autre. L'état complet ne part jamais d'ici.
-- ---------------------------------------------------------------------------

local diffusion = LobbyDiffusion.nouveau(Config.QueueBroadcastMs)
local resume = nil    -- dernier calcul commun
local perime = true   -- un changement a eu lieu depuis ce calcul

local function resumeCourant()
    local now = GetGameTimer()
    local age = resume and now - resume.a
    if perime or age < 0 or age >= Config.QueueBroadcastMs then
        perime = false
        local modes, places = Etat.compterModes()
        local attaque, domination = fileCommune('attack')
        resume = {
            a = now,
            online = GetNumPlayerIndices(),
            modes = modes,
            places = places, -- plafonds, pour l'état complet seulement
            file = attaque, domination = domination,
            messages = {}, -- [carte votée, sinon inscrit ou non] = message déjà prêt
        }
    end
    return resume
end

local function messagePour(commun, src)
    local party = findParty(src)
    local inscrit = party ~= nil and LobbyQueue.has(Queue, party.id)
    local mode = inscrit and Queue.entries[party.id].mode or 'attack'
    local file = commun.file
    if mode == 'domination' then file = commun.domination end
    if not file and not inscrit and commun.modes.domination then mode,file='domination',commun.domination end
    local vote = Votes[src]
    if not (file and inscrit and vote and isEligible(src) and file.connues[vote]) then vote = nil end

    local cle = mode .. ':' .. tostring(vote or inscrit)
    if not commun.messages[cle] then
        commun.messages[cle] = {
            online = commun.online,
            modes = commun.modes,
            queue = file and {
                mode = mode,
                attackSize = commun.file and commun.file.size or 0,
                dominationSize = commun.domination and commun.domination.size or 0,
                size = file.size,
                min = queueMin(mode),
                max = queueMax(mode),
                joined = inscrit,
                parties = file.parties,
                maps = Config.Matchmaking.readySeconds > 0 and {} or file.maps,
                myVote = vote,
            } or false,
        }
    end
    return commun.messages[cle]
end

-- File vue par un joueur, pour l'état complet ; nil si le mode est indisponible.
local function queueState(src)
    return messagePour(resumeCourant(), src).queue or nil
end

local function diffuser()
    LobbyDiffusion.partir(diffusion, GetGameTimer())
    perime = true
    local commun = resumeCourant()
    for src, player in pairs(Players) do
        if player.inLobby then
            TriggerClientEvent('gf_lobby:queue', src, messagePour(commun, src))
        end
    end
end

-- Quelque chose a changé dans la file, les votes ou les présents.
local function broadcastQueueState()
    perime = true
    local delai = LobbyDiffusion.demander(diffusion, GetGameTimer())
    if delai then SetTimeout(delai, diffuser) end
end

-- Action d'un joueur sur la file : lui et son escouade voient le résultat tout
-- de suite, le reste du lobby à la prochaine diffusion.
local function changementFile(membres)
    broadcastQueueState()
    for _, src in ipairs(membres) do
        if Players[src] and Players[src].inLobby then
            TriggerClientEvent('gf_lobby:queue', src, messagePour(resumeCourant(), src))
        end
    end
end

-- Inscrit l'escouade du chef dans la file d'Attaque de zone. Tous les membres
-- doivent être présents et avoir créé leur personnage.
local function joinQueue(src, mode, party)
    if LobbyQueue.has(Queue, party.id) then
        changementFile(party.members)
        return
    end

    for _, member in ipairs(party.members) do
        local memberPlayer = Players[member]
        if not memberPlayer or not memberPlayer.inLobby then
            notify(src, 'Tous les membres doivent être dans le lobby.', 'error')
            return
        end
        if type(memberPlayer.character) ~= 'table' then
            notify(src, 'Tous les membres doivent avoir créé leur personnage.', 'error')
            return
        end
    end

    LobbyQueue.join(Queue, party.id, mode.id)
    Players[src].lastMode = GetGameTimer()
    changementFile(party.members)
end

-- Retrait volontaire par le chef via le bouton QUITTER LA FILE.
local function cancelQueue(src)
    local party = findParty(src)
    if not party or party.leader ~= src then
        notify(src, "Seul le chef peut retirer l'escouade de la file.", 'error')
        return false
    end
    if not LobbyQueue.has(Queue, party.id) then
        changementFile(party.members)
        return false
    end
    LobbyQueue.leave(Queue, party.id)
    for _, member in ipairs(party.members) do
        Votes[member] = nil
    end
    changementFile(party.members)
    return true
end

GfLobbyFichier = {
    queueMin = queueMin,
    queueMax = queueMax,
    isEligible = isEligible,
    mapChoices = mapChoices,
    broadcastQueueState = broadcastQueueState,
    changementFile = changementFile,
    joinQueue = joinQueue,
    cancelQueue = cancelQueue,
}
Etat.resume = resumeCourant
Etat.queueState = queueState
