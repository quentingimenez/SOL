-- =============================================================================
--  gf_lobby - ETAT ET HELPERS
--  Tables partagees, personnages, modes et construction de l'etat NUI.
--  Module de chargement : les autres fichiers de la ressource lisent ses champs.
-- =============================================================================

GfLobbyEtat = {}
local M = GfLobbyEtat

local RESOURCE = GetCurrentResourceName()
local ADMIN_ACE = 'sol.admin'

local Players = {}   -- [uid] = { identifier, character, partyId, inLobby, ... }
local Parties = {}   -- [id]  = { id, leader, members = {uid...}, selectedMode, launching }
local Invites = {}   -- [uid] = { partyId, from, expiresAt }

-- File de recherche par escouade, fournie par queue.lua (chargé avant ce fichier).
-- Les inscriptions survivent au lancement d'un match et sont visibles de tous.
local Queue = LobbyQueue.new()

-- Votes de carte : [uid] = id du choix voté. Les votes des joueurs qui quittent
-- la file ou l'escouade sont purgés pour ne jamais départager un match obsolète.
local Votes = {}

local function log(message)
    print(('[gf_lobby] %s'):format(tostring(message)))
end
-- Version du build déployé : la convar gf_build_sha est posée par
-- docker/entrypoint.sh depuis l'argument BUILD_SHA de l'image Docker (sha court
-- du commit construit). Hors conteneur, elle est absente et on affiche « dev ».
-- La valeur est filtrée : elle finit dans l'interface du lobby.
local function buildSha()
    local sha = tostring(GetConvar('gf_build_sha', '') or ''):gsub('%s+', '')
    if not sha:match('^[%w._-]+$') then return 'dev' end
    return sha
end

-- La seule entrée par adresse provient d'un événement du moteur. Les
-- relations entre joueurs emploient l'UID rattaché au compte Cfx admis.
function M.actuel(uid, player)
    if not player or Players[uid] ~= player or player.uid ~= uid then return false end
    local v = player.visite
    return v ~= nil and v.compte == player.identifier and v.jeton == player.jeton
        and v.uid == uid and v.route == player.route and v.presente()
end

-- Le profil peut recevoir le signal avant le chargement du personnage.
-- Le premier des deux écouteurs reporte la date et invalide l'ancien jeton.
function M.rouvrir(route, compte, jeton)
    local v, avant = GfVisites.rouvrir(route, compte, jeton)
    if avant then v.arrivee = avant.arrivee end
    return v
end

function M.uid(route)
    local v = GfVisites.lire(tonumber(route))
    local joueur = v and Players[v.uid]
    if joueur and joueur.visite == v then return v.uid end
end

function M.route(uid)
    local joueur = Players[uid]
    if M.actuel(uid, joueur) then return joueur.route end
end

-- Le lot ne dure que le temps d'une diffusion. Même l'entrée de cache
-- du nom appartient à la fiche qui a ouvert cette visite.
local function playerName(uid, noms)
    local joueur = Players[uid]
    if noms and noms[joueur] then return noms[joueur] end
    local route = M.route(uid)
    local nom = route and GetPlayerName(route) or 'Joueur'
    if noms and joueur then noms[joueur] = nom end
    return nom
end

local function normalizeName(value)
    if type(value) ~= 'string' then return '' end
    local name = value:gsub('%c', ' ')
    name = name:gsub('%s+', ' ')
    name = name:gsub('^%s+', ''):gsub('%s+$', '')
    return name
end

local function nameLength(name)
    local length = utf8.len(name)
    return length
end

-- Nom du personnage : l'éditeur n'a plus de champ nom, le pseudo FiveM du
-- joueur sert partout. Ramené aux bornes de Config.Character (« Joueur N »
-- si le pseudo est trop court, tronqué s'il est trop long).
local function nomPersonnage(uid)
    local nom = normalizeName(playerName(uid))
    local longueur = nameLength(nom)
    if not longueur or longueur < Config.Character.nameMin then return 'Joueur' end
    if longueur > Config.Character.nameMax then
        nom = nom:sub(1, utf8.offset(nom, Config.Character.nameMax + 1) - 1)
    end
    return nom
end

-- Plus grande date acceptée (secondes) : un nombre infini ou démesuré, forgé par
-- un client, rendrait le personnage illisible une fois encodé.
local CREATED_AT_MAX = 4294967295

local function normalizeCharacter(raw)
    if type(raw) ~= 'table' then return nil end

    local name = normalizeName(raw.name)
    local length = nameLength(name)
    if not length or length < Config.Character.nameMin or length > Config.Character.nameMax then
        return nil
    end

    local gender = raw.gender
    if gender ~= 'male' and gender ~= 'female' then return nil end

    local seed = tonumber(raw.seed)
    if not seed or seed ~= seed or seed == math.huge or seed == -math.huge then return nil end
    seed = math.floor(seed)
    if seed < 1 or seed > 2147483647 then return nil end

    local skin = tonumber(raw.skin)
    if not skin or skin ~= skin then return nil end
    skin = math.floor(skin)
    if skin < 0 then skin = 0 end
    if skin > Config.Character.skins - 1 then skin = Config.Character.skins - 1 end

    local createdAt = tonumber(raw.createdAt)
    if not (createdAt and createdAt >= 0 and createdAt <= CREATED_AT_MAX) then createdAt = os.time() end
    local character = {
        name = name,
        gender = gender,
        seed = seed,
        skin = skin,
        createdAt = math.floor(createdAt),
    }
    -- Personnage v1 sans apparence : le schéma produit les valeurs par défaut
    -- du seed.
    if type(GFLobbyAppearanceSchema) == 'table'
        and type(GFLobbyAppearanceSchema.normalize) == 'function' then
        character.appearance = GFLobbyAppearanceSchema.normalize(
            raw.appearance, gender, seed, skin
        )
    end
    return character
end
local function notify(uid, message, level)
    local route = M.route(uid)
    if not route or not message then return end
    TriggerClientEvent('gf_lobby:notice', route, {
        message = message,
        level = level or 'info',
    })
end

local function ensurePlayer(route, partyId, arrivee)
    local v = GfVisites.lire(tonumber(route))
    if not v then return end
    local uid = v.uid
    local player = Players[uid]
    if player then return player.visite == v and player or nil end
    player = {
        identifier = v.compte,
        jeton = v.jeton,
        uid = uid,
        visite = v,
        route = v.route,
        arrivee = arrivee or v.arrivee or GetGameTimer(),
        character = nil,        -- lu en base par characters.lua
        characterReady = false, -- vrai quand la lecture a répondu (ou son délai passé)
        stored = false,         -- vrai quand la base a répondu pour CE joueur (ligne lue ou absente)
        saving = false,         -- une écriture de personnage est en attente de la base
        temporary = false,      -- personnage provisoire : rien n'est enregistré
        partyId = partyId,
        inLobby = false,
        lastInvite = 0,
        lastMode = 0,
        lastPlayers = 0,
        lastState = 0,
        lastCreate = 0,
        lastAppearance = 0,
        lastVote = 0,
    }
    Players[uid] = player
    M.loadCharacter(uid, player)
    if M.actuel(uid, player) then return player end
end

-- Le chargeur des profils contrôle le compte et le jeton à la lecture.
local function profilPour(uid)
    local joueur = Players[uid]
    if joueur and M.profil then return M.profil(joueur.route) end
end

local function avatarOf(uid)
    local profil = profilPour(uid)
    return profil and profil.avatar or nil
end

-- Nom affiché (profil, escouade, invitations) : pseudo du profil Steam ou
-- Discord trouvé par cfx_serveur.lua, sinon le pseudo FiveM. Le nom de
-- personnage n'est plus saisi dans l'éditeur.
local function displayNameOf(uid, noms)
    local profil = profilPour(uid)
    if profil and type(profil.pseudo) == 'string' and profil.pseudo ~= '' then return profil.pseudo end
    return playerName(uid, noms)
end

local function findParty(uid)
    local player = Players[uid]
    if not player or not player.partyId then return nil end
    local party = Parties[player.partyId]
    if not party then
        player.partyId = nil
        return nil
    end
    for _, member in ipairs(party.members) do
        if member == uid then return party end
    end
    player.partyId = nil
    return nil
end
local function isModeAvailable(mode)
    if not mode or mode.placeholder then return false end
    if mode.resource and GetResourceState(mode.resource) ~= 'started' then return false end
    return true
end

local function findMode(modeId)
    if type(modeId) ~= 'string' then return nil end
    for _, mode in ipairs(Config.Modes) do
        if mode.id == modeId then return mode end
    end
    return nil
end

local function defaultModeId()
    local preferred = findMode(Config.DefaultMode)
    if isModeAvailable(preferred) then return preferred.id end
    for _, mode in ipairs(Config.Modes) do
        if isModeAvailable(mode) then return mode.id end
    end
    return Config.DefaultMode
end

-- Joueurs et places par mode : { attack = 30, redzone = false }, puis { redzone = 100 }
-- (sans entrée : pas de plafond). false : mode indisponible.
-- gf_core renvoie deux nombres, la liste des joueurs n'est jamais copiée.
local function compterModes()
    local compte, places = {}, {}
    for _, mode in ipairs(Config.Modes) do
        if isModeAvailable(mode) then
            local ok, nombre, maxPlayers = pcall(function()
                return exports.gf_core:CountPlayersInMode(mode.id)
            end)
            compte[mode.id] = ok and tonumber(nombre) or 0
            places[mode.id] = ok and tonumber(maxPlayers) or nil
        else
            compte[mode.id] = false
        end
    end
    return compte, places
end

local function modesForState(compte, places)
    local modes = {}
    for _, mode in ipairs(Config.Modes) do
        modes[#modes + 1] = {
            id = mode.id,
            label = mode.label,
            short = mode.short,
            description = mode.description,
            icon = mode.icon,
            players = compte[mode.id] or 0,
            maxPlayers = places[mode.id],
            queueMin = Config.Matchmaking[mode.id .. 'Min'],
            queueMax = Config.Matchmaking[mode.id .. 'Max'],
            minPlayers = mode.minPlayers or 1,
            available = compte[mode.id] ~= false,
            placeholder = mode.placeholder == true,
        }
    end
    return modes
end

local function setBucket(uid, partyId)
    local player = Players[uid]
    if not M.actuel(uid, player) or not player.inLobby then return end
    pcall(SetPlayerRoutingBucket, player.route, Config.BucketBase + partyId)
end

-- Lectures communes à une seule diffusion synchrone. Rien ne survit à
-- l'envoi du lot, notamment si un identifiant est réutilisé après un départ.
local function nouveauLot()
    return { build = buildSha(), noms = {} }
end

local function buildState(uid, lot)
    local player = Players[uid]
    if not player then return nil end

    lot = lot or nouveauLot()
    local noms = lot.noms
    local party = findParty(uid)
    -- File, joueurs par mode et nombre en ligne : calcul commun à tout le lobby.
    local resume = M.resume()
    local members, visites = {}, {}
    local memberIds = party and party.members or { uid }
    for _, member in ipairs(memberIds) do
        local memberPlayer = Players[member]
        if not memberPlayer then return end
        visites[member] = memberPlayer
        if memberPlayer.inLobby then
            members[#members + 1] = {
                id = memberPlayer.uid,
                route = memberPlayer.route, -- adresse nécessaire à GetPlayerFromServerId dans la scène
                name = playerName(member, noms),
                displayName = displayNameOf(member, noms),
                avatar = avatarOf(member),
                slot = #members + 1,
                isLeader = not party or member == party.leader,
                isSelf = member == uid,
                inLobby = true,
                character = memberPlayer.character,
            }
        end
    end

    local state = {
        serverName = Config.ServerName,
        build = lot.build,
        online = resume.online,
        -- Le client bloque la sélection et le lancement pendant ce délai : il
        -- doit connaître le cooldown du serveur pour ne pas se le faire refuser.
        modeCooldownMs = (Config.Party.modeCooldown or 1) * 1000,
        limits = {
            partyMax = Config.Party.maxSize,
            nameMin = Config.Character.nameMin,
            nameMax = Config.Character.nameMax,
            skins = Config.Character.skins,
            maxTattoos = Config.Character.maxTattoos or 24,
            maxTattoosPerZone = Config.Character.maxTattoosPerZone or 4,
        },
        me = {
            id = player.uid,
            name = playerName(uid, noms),
            displayName = displayNameOf(uid, noms),
            character = player.character,
            isLeader = not party or party.leader == uid,
            inLobby = player.inLobby,
            cfx = profilPour(uid),
        },
        party = party and {
            id = party.id,
            leaderId = Players[party.leader] and Players[party.leader].uid,
            leaderName = displayNameOf(party.leader, noms),
            maxSize = Config.Party.maxSize,
            size = #members,
            selectedMode = party.selectedMode,
            launching = party.launching == true,
            members = members,
        } or {
            id = 0,
            leaderId = player.uid,
            leaderName = displayNameOf(uid, noms),
            maxSize = Config.Party.maxSize,
            size = #members,
            selectedMode = defaultModeId(),
            launching = false,
            members = members,
        },
        modes = modesForState(resume.modes, resume.places),
        queue = M.queueState(uid),
    }
    -- Les lectures des profils et de la file ont pu rendre la main.
    for member, visite in pairs(visites) do
        if not M.actuel(member, visite) then return end
    end
    if M.actuel(uid, player) and findParty(uid) == party then return state end
end

-- Joueurs à qui envoyer l'état complet au prochain tick : dix changements dans
-- la même escouade (retour de match, départ groupé) ne font qu'un envoi chacun.
local enAttente = {}
local envoiPrevu = false

local function sendState(uid, lot)
    enAttente[uid] = nil
    -- Personnage pas encore lu en base : pas d'état, sinon la NUI ouvrirait le
    -- créateur à tort (app.js, applyState). characters.lua renverra l'état ensuite.
    local player = Players[uid]
    if not player or not player.characterReady or not M.actuel(uid, player) then return end
    local state = buildState(uid, lot)
    if state then
        TriggerClientEvent('gf_lobby:state', player.route, state)
    end
end

local function envoyerEnAttente()
    envoiPrevu = false
    local lot
    for uid, player in pairs(enAttente) do
        enAttente[uid] = nil
        -- Parti en match ou déconnecté entre-temps : rien à lui envoyer.
        if Players[uid] == player and player.inLobby then
            lot = lot or nouveauLot()
            sendState(uid, lot)
        end
    end
end

-- L'escouade a changé : chaque membre présent reçoit l'état complet, une fois.
local function broadcastParty(partyId)
    local party = Parties[partyId]
    if not party then return end
    for _, member in ipairs(party.members) do enAttente[member] = Players[member] end
    if not envoiPrevu then
        envoiPrevu = true
        SetTimeout(0, envoyerEnAttente)
    end
end

AddEventHandler('playerDropped', function() GfVisites.depart(tonumber(source)) end)

M.RESOURCE = RESOURCE
M.ADMIN_ACE = ADMIN_ACE
M.Players = Players
M.Parties = Parties
M.Invites = Invites
M.Queue = Queue
M.Votes = Votes
M.log = log
M.notify = notify
M.ensurePlayer = ensurePlayer
M.displayNameOf = displayNameOf
M.nomPersonnage = nomPersonnage
M.avatarOf = avatarOf
M.findParty = findParty
M.normalizeCharacter = normalizeCharacter
M.isModeAvailable = isModeAvailable
M.findMode = findMode
M.defaultModeId = defaultModeId
M.compterModes = compterModes
M.setBucket = setBucket
M.buildState = buildState
M.sendState = sendState
M.broadcastParty = broadcastParty
-- Fournis par fichier.lua, chargé ensuite.
M.resume = nil
M.queueState = nil
