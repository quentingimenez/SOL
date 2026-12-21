-- =============================================================================
--  gf_lobby client - petit message de file (audit PC-04).
--  Lancement (depuis la racine du dépôt) : lua5.4 tests/lua/lobby_file_client_test.lua
--
--  `gf_lobby:queue` met à jour les compteurs et la page SANS refaire la scène :
--  aucun ped déplacé, aucune apparence, aucune caméra. Les scripts client sont
--  ceux du fxmanifest (hub.lua à part), chargés tels quels.
-- =============================================================================

package.path = (os.getenv('GF_ROOT') or '.') .. '/tests/lua/lib/?.lua;' .. package.path
local T = require('assert')
local F = require('fivem')

local RESOURCE = 'server-data/resources/[sol]/gf_lobby/'

local function scriptsClient()
    local f = assert(io.open(F.root() .. '/' .. RESOURCE .. 'fxmanifest.lua', 'r'))
    local texte = f:read('a')
    f:close()
    local liste = {}
    for nom in assert(texte:match('client_scripts%s*(%b{})')):gmatch("'([^']+)'") do
        if nom ~= 'hub.lua' then liste[#liste + 1] = nom end
    end
    return liste
end

-- Les natives de scène sont comptées : le petit message n'en appelle aucune.
local natives = 0
local function scene(valeur)
    return function() natives = natives + 1 return valeur end
end

local vecteur = {}
vecteur.__index = vecteur
vecteur.__add = function(a) return a end
vecteur.__sub = function(a) return a end
vecteur.__mul = function(a) return type(a) == 'table' and a or setmetatable({ x = 0, y = 0, z = 0 }, vecteur) end
vecteur.__len = function() return 0 end

local sb = F.sandbox({
    resource = 'gf_lobby',
    exports = { gf_ui = { GetLayers = function() return { count = 0 } end } },
    globals = {
        print = function() end,
        RegisterCommand = function() end,
        joaat = function() return 1 end,
        vector3 = function(x, y, z) return setmetatable({ x = x, y = y, z = z }, vecteur) end,
        LocalPlayer = { state = { gf_mode = 'lobby' } },
        GetEntityCoords = scene({ x = 0.0, y = 0.0, z = 0.0 }),
    },
})
local env = sb.env
env.TriggerServerEvent = function(nom) sb.sent[#sb.sent + 1] = { nom = nom } end
env.TriggerEvent = function() end
-- Toute native non simulée par le bac à sable est comptée et renvoie 1.
setmetatable(env, {
    __index = function(_, nom)
        local valeur = rawget(_G, nom)
        if valeur ~= nil then return valeur end
        if nom:match('^%u%l') and nom ~= 'Config' then return scene(1) end
        return nil
    end,
})

sb:load(RESOURCE .. 'config.lua')
sb:load(RESOURCE .. 'appearance_schema.lua')
local charge = false
for _, nom in ipairs(scriptsClient()) do
    sb:load(RESOURCE .. nom)
    if nom == 'file_client.lua' then charge = true end
end
T.check(charge, 'file_client.lua est dans client_scripts, après client.lua')

local function etat()
    return {
        online = 12,
        me = { id = 1, inLobby = true, character = { gender = 'male', seed = 1, skin = 0 } },
        party = { id = 3, selectedMode = 'attack', members = { { id = 1, isSelf = true, slot = 1 } } },
        modes = {
            { id = 'attack', label = 'Attaque', players = 0, available = true },
            { id = 'redzone', label = 'Redzone', players = 4, available = true },
            { id = 'autre', label = 'Autre', players = 7, available = true },
        },
        queue = { mode = 'attack', size = 1, joined = true, myVote = 'a', maps = {} },
    }
end

-- --------------------------------------------------------------- Fusion pure
local Fichier = env.GFLobbyFile
T.equal(type(Fichier), 'table', 'GFLobbyFile existe')
if Fichier then
    local e = etat()
    local file = { mode = 'attack', size = 9, joined = false, maps = { { id = 'a', name = 'A', votes = 2 } } }
    T.equal(Fichier.appliquer(e, { online = 40, modes = { attack = 30, redzone = false }, queue = file }), true, 'message appliqué')
    T.equal(e.online, 40, 'nombre en ligne')
    T.equal(e.modes[1].players, 30, 'joueurs par mode')
    T.equal(e.modes[1].available, true, 'mode disponible')
    T.equal(e.modes[2].players, 0, 'mode arrêté : zéro joueur')
    T.equal(e.modes[2].available, false, 'mode arrêté : indisponible')
    T.equal(e.modes[3].players, 7, 'mode absent du message : inchangé')
    T.equal(e.modes[3].available, true, 'mode absent du message : toujours disponible')
    T.equal(e.modes[1].label, 'Attaque', 'libellés gardés')
    T.deepEqual(e.queue, file, 'file remplacée, ancien vote effacé')
    T.equal(e.me.id, 1, 'joueur inchangé')
    T.equal(#e.party.members, 1, 'escouade inchangée')

    Fichier.appliquer(e, { online = 41, modes = { redzone = 2 }, queue = false })
    T.equal(e.queue, nil, 'plus de file')
    T.equal(e.modes[2].available, true, 'mode revenu')
    T.equal(e.modes[2].players, 2, 'mode revenu : joueurs')

    T.equal(Fichier.appliquer(nil, {}), false, 'sans état')
    T.equal(Fichier.appliquer(e, 'x'), false, 'message invalide')
    local avant = etat()
    T.equal(Fichier.appliquer(avant, {}), true, 'message vide')
    T.deepEqual(avant, etat(), 'message vide : rien ne change')
    T.equal(Fichier.appliquer(avant, { online = 'x', modes = 'y' }), true, 'champs invalides ignorés')
    T.deepEqual(avant, etat(), 'champs invalides : rien ne change')
    T.equal(Fichier.appliquer({}, { modes = { attack = 1 } }), true, 'état sans modes : pas d erreur')
end

-- --------------------------------------------------------------- Gestionnaire
local function demandes()
    local n = 0
    for _, e in ipairs(sb.sent) do if e.nom == 'gf_lobby:requestState' then n = n + 1 end end
    return n
end

local MESSAGE = { online = 40, modes = { attack = 30 }, queue = { size = 9, joined = true, maps = {} } }

-- Sans état : rien à la page ; au lobby, l'état est redemandé.
local fils = #sb.threads
sb:emit('gf_lobby:queue', MESSAGE)
T.equal(#sb.nuiMessages, 0, 'sans état : rien à la page')
T.equal(#sb.threads, fils + 1, 'sans état au lobby : relance programmée')
sb:emit('gf_lobby:queue', MESSAGE)
T.equal(#sb.threads, fils + 1, 'une seule relance à la fois')
T.equal(demandes(), 0, 'la relance attend avant de demander')

-- État hors lobby (transitoire) : le petit message ne lui est pas appliqué.
local horsLobby = etat()
horsLobby.me.inLobby = false
sb:emit('gf_lobby:state', horsLobby)
sb.nuiMessages = {}
sb:emit('gf_lobby:queue', MESSAGE)
T.equal(#sb.nuiMessages, 0, 'état hors lobby : le petit message n est pas envoyé à la page')

-- En match : un message en retard ne fait rien.
env.LocalPlayer.state.gf_mode = 'attack'
fils = #sb.threads
sb:emit('gf_lobby:queue', MESSAGE)
T.equal(#sb.threads, fils, 'en match : aucune relance')
T.equal(#sb.nuiMessages, 0, 'en match : rien à la page')
env.LocalPlayer.state.gf_mode = 'lobby'

-- Au lobby avec un état : la page reçoit le petit message, la scène ne bouge pas.
sb:emit('gf_lobby:state', etat())
T.check(natives > 0, 'un état complet touche la scène (le compteur fonctionne)')
local dernier = sb.nuiMessages[#sb.nuiMessages]
T.equal(dernier and dernier.type, 'state', 'état complet transmis à la page')

natives = 0
sb.nuiMessages = {}
fils = #sb.threads
local focus = #sb.focusCalls
for _ = 1, 20 do sb:emit('gf_lobby:queue', MESSAGE) end
T.equal(natives, 0, 'petit message : aucune native de scène')
T.equal(#sb.threads, fils, 'petit message : aucun thread')
T.equal(#sb.focusCalls, focus, 'petit message : focus inchangé')
T.equal(#sb.nuiMessages, 20, 'petit message : un envoi à la page par message')
for _, m in ipairs(sb.nuiMessages) do
    if m.type ~= 'queue' then T.equal(m.type, 'queue', 'petit message : type') end
end
T.equal(sb.nuiMessages[1].type, 'queue', 'petit message : type queue')
T.equal(sb.nuiMessages[1].data.queue.size, 9, 'petit message : contenu')

sb.nuiMessages = {}
sb:emit('gf_lobby:queue', 'x')
T.equal(#sb.nuiMessages, 0, 'message invalide ignoré')

-- L'état gardé par le client est complété : la page rechargée repart à jour.
sb.nuiMessages = {}
sb:nuiCall('ready', {})
sb:advance(1000)
local renvoye
for _, m in ipairs(sb.nuiMessages) do if m.type == 'state' then renvoye = m.data end end
T.equal(renvoye and renvoye.online, 40, 'page rechargée : nombre en ligne à jour')
T.equal(renvoye and renvoye.queue.size, 9, 'page rechargée : file à jour')
T.equal(renvoye and renvoye.modes[1].players, 30, 'page rechargée : joueurs par mode à jour')

T.finish('Petit message de file (client)')
