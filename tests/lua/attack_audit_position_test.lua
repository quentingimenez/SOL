-- =============================================================================
--  Test de gf_attack/server.lua (faux FiveM) :
--   - le mort qui devient spectateur est annoncé à gf_audit (gf:spectating),
--     après son apparition, pour ne pas être pris pour un tricheur ;
--   - le plafond de pause du chrono (Config.MaxPauseEnabled, désactivé par défaut)
--     n'atteint les règles que lorsqu'il est activé.
--  Lancement : lua5.4 tests/lua/attack_audit_position_test.lua
-- =============================================================================

local racine = os.getenv('GF_ROOT') or '.'
package.path = racine .. '/tests/lua/lib/?.lua;' .. package.path
local T = require('assert')
local base = racine .. '/server-data/resources/[sol]/'

-- Scripts serveur du manifeste, dans l'ordre (mode.lua, l'inscription à gf_core,
-- est hors du sujet) : un fichier oublié dans fxmanifest.lua fait échouer le test.
local function scriptsDuManifeste()
    local f = assert(io.open(base .. 'gf_attack/fxmanifest.lua', 'r'))
    local texte = f:read('a')
    f:close()
    local liste = {}
    for nom in texte:gmatch("server_script '([^']+)'") do
        if nom ~= 'mode.lua' then liste[#liste + 1] = nom end
    end
    return liste
end

-- reglages : valeurs de Config remplacées ; dansZone : les attaquants sont au
-- centre de la zone (chrono en pause).
local function ouvrir(reglages, dansZone)
    local s = { horloge = 0, journal = {}, handlers = {}, commands = {}, fils = {}, timeouts = {}, finManches = 0 }
    local function noter(nom, ...) s.journal[#s.journal + 1] = { nom = nom, args = { ... } } end

    local core = setmetatable({}, { __index = function(_, nom)
        if nom == 'Spawn' then
            return function(_, src, opts) noter('Spawn', src, opts.spectator == true) end
        end
        if nom == 'Peut' then return function() return true end end
        if nom == 'GetMode' then return function() return 'attack' end end
        if nom == 'GetSelectionSettings' then return function() return { count = 2 } end end
        return function() end
    end })

    local env
    env = setmetatable({
        exports = setmetatable({ gf_core = core, gf_db = dofile('tests/lua/lib/visites.lua')() }, {
            __call = function() end,
            __index = function()
                return setmetatable({}, { __index = function() return function() end end })
            end,
        }),
        AddEventHandler = function(nom, fn) s.handlers[nom] = fn end,
        RegisterNetEvent = function(nom, fn) if fn then s.handlers[nom] = fn end end,
        RegisterCommand = function(nom, fn) s.commands[nom] = fn end,
        GetGameTimer = function() return s.horloge end,
        GetPlayerName = function(src) return 'joueur' .. tostring(src) end,
        GetAllVehicles = function() return {} end,
        GetPlayers = function() return {} end,
        GetPlayerPed = function(src) return src end,
        GetEntityCoords = function()
            if dansZone then return { x = 195.2, y = -933.8, z = 30.7 } end
            return { x = -5000.0, y = -5000.0, z = 30.0 }
        end,
        GetResourceState = function(nom) return nom == 'gf_db' and 'started' or 'missing' end,
        GetCurrentResourceName = function() return 'gf_attack' end,
        SetTimeout = function(_, fn) s.timeouts[#s.timeouts + 1] = fn end,
        CreateThread = function(fn) s.fils[#s.fils + 1] = coroutine.create(fn) end,
        Wait = function() coroutine.yield() end,
        TriggerEvent = function(nom, ...)
            if nom == 'gf:roundEnded' then s.finManches = s.finManches + 1 end
            if nom == 'gf:spectating' then noter(nom, ...) end
        end,
        Player = function() return { state = { set = function() end } } end,
        vector3 = function(x, y, z) return { x = x, y = y, z = z } end,
    }, { __index = function(_, cle)
        local v = _G[cle]
        if v ~= nil then return v end
        return function() end
    end })

    assert(loadfile(base .. 'gf_attack/config.lua', 't', env))()
    for _, f in ipairs(scriptsDuManifeste()) do
        local chemin = f:sub(1, 1) == '@' and f:sub(2) or 'gf_attack/' .. f
    assert(loadfile(base .. chemin, 't', env))()
        if f == 'config_serveur.lua' then
            for cle, valeur in pairs(reglages or {}) do env.Config[cle] = valeur end
        end
    end
    s.config = env.Config

    function s.avancer(secondes)
        for _ = 1, secondes do
            s.horloge = s.horloge + 1000
            for _, fil in ipairs(s.fils) do
                local ok, erreur = coroutine.resume(fil)
                assert(ok, erreur)
            end
        end
    end
    s.handlers['gf:modeJoined'](1, 'attack')
    s.handlers['gf:modeJoined'](2, 'attack')
    s.commands['startround'](1, {})
    s.avancer(env.Config.SelectTime + env.Config.PlacementTime + 2)
    return s
end

-- ------------------------------------------------------------ Spectateur
do
    local s = ouvrir()
    s.journal, s.timeouts = {}, {}
    s.handlers['gf:playerKilled'](1, nil, 0, 'attack')
    for _, fn in ipairs(s.timeouts) do fn() end
    T.deepEqual(s.journal, {
        { nom = 'Spawn', args = { 1, true } },
        { nom = 'gf:spectating', args = { 1, true } },
    }, 'mort : apparition spectateur, puis annonce à l’audit')

    -- Un joueur qui n'est plus dans le match n'est pas annoncé.
    s = ouvrir()
    s.journal, s.timeouts = {}, {}
    s.handlers['gf:playerKilled'](1, nil, 0, 'attack')
    s.handlers['gf:modeLeft'](1, 'attack')
    for _, fn in ipairs(s.timeouts) do fn() end
    T.deepEqual(s.journal, {}, 'joueur parti : aucune annonce')
end

-- -------------------------------------------------------- Plafond de pause
-- Réglage désactivé par défaut : la pause reste sans limite (décision produit).
do
    local s = ouvrir(nil, true)
    T.equal(s.config.MaxPauseEnabled, false, 'valeur livrée : plafond de pause désactivé')
    s.avancer(s.config.RoundTime + 3600)
    T.equal(s.finManches, 0, 'plafond désactivé par défaut : pause sans limite')
end

do
    -- Valeur réglée mais réglage coupé : la pause reste sans limite.
    local s = ouvrir({ MaxPauseTime = 60 }, true)
    s.avancer(s.config.RoundTime + 600)
    T.equal(s.finManches, 0, 'plafond réglé mais désactivé : aucune limite')
end

do
    local s = ouvrir({ MaxPauseEnabled = true, MaxPauseTime = 60 }, true)
    s.avancer(s.config.RoundTime + 50)
    T.equal(s.finManches, 0, 'plafond de 60 s : manche encore en cours')
    s.avancer(20)
    T.equal(s.finManches, 1, 'plafond de 60 s : manche finie après la pause et le chrono')
end

do
    local s = ouvrir({ MaxPauseEnabled = true, MaxPauseTime = 0 }, true)
    s.avancer(3600)
    T.equal(s.finManches, 0, 'plafond activé à 0 : aucune limite')
end

do
    local s = ouvrir(nil, false)
    s.avancer(s.config.RoundTime - 5)
    T.equal(s.finManches, 0, 'attaquant hors de la zone : le chrono tourne encore')
    s.avancer(7)
    T.equal(s.finManches, 1, 'attaquant hors de la zone : aucune pause')
end

T.finish('attaque : audit des positions et plafond de pause')
