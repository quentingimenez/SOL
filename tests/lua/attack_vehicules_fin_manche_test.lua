-- =============================================================================
--  Test de gf_attack/server.lua : à la fin d'une manche, les véhicules de la
--  manche disparaissent (gf_core:DeleteVehicle pour chaque joueur du match),
--  y compris celui d'un joueur mort laissé en place pendant la manche.
--  Lancement : lua5.4 tests/lua/attack_vehicules_fin_manche_test.lua
-- =============================================================================

local root = os.getenv('GF_ROOT') or '.'
local base = root .. '/server-data/resources/[sol]/'
local handlers, commands, api = {}, {}, {}
local supprimes = {}
local horloge = 0
local manchesFinies = 0
local fils = {}
-- Deux instances au même endroit et un véhicule du lobby.
local voitures = { [10] = 1, [11] = 1, [20] = 2, [30] = 0 }
local apparitions = 0

local core = setmetatable({}, { __index = function(_, nom)
    if nom == 'DeleteVehicle' then
        return function(_, src) supprimes[#supprimes + 1] = src end
    end
    if nom == 'Spawn' then
        return function(_, _, opts)
            if opts.vehicle then
                assert(not voitures[12], 'un véhicule tardif précède le nouvel attaquant')
                apparitions = apparitions + 1
                voitures[100 + apparitions] = 1
            end
        end
    end
    if nom == 'Peut' then return function() return true end end
    if nom == 'GetMode' then return function() return 'attack' end end
    if nom == 'GetSelectionSettings' then return function() return { count = 2 } end end
    return function() end
end })

local env
env = setmetatable({
    -- exports(nom, fn) déclare un export ; exports.res lit ceux des autres.
    exports = setmetatable({ gf_core = core, gf_db = dofile('tests/lua/lib/visites.lua')() }, {
        __call = function(_, name, fn) api[name] = fn end,
        __index = function()
            return setmetatable({}, { __index = function() return function() end end })
        end,
    }),
    AddEventHandler = function(name, fn) handlers[name] = fn end,
    RegisterNetEvent = function(name, fn) if fn then handlers[name] = fn end end,
    RegisterCommand = function(name, fn) commands[name] = fn end,
    GetGameTimer = function() return horloge end,
    GetPlayerName = function(src) return 'joueur' .. tostring(src) end,
    GetPlayers = function() return {} end,
    GetAllVehicles = function()
        local liste = { 99 } -- entité disparue pendant le relevé
        for veh in pairs(voitures) do liste[#liste + 1] = veh end
        return liste
    end,
    DoesEntityExist = function(veh) return voitures[veh] ~= nil end,
    GetEntityRoutingBucket = function(veh) return assert(voitures[veh]) end,
    DeleteEntity = function(veh)
        assert(voitures[veh] == 1, 'suppression hors de la partie')
        voitures[veh] = nil
    end,
    GetPlayerPed = function() return 0 end, -- aucun attaquant dans la zone
    GetResourceState = function(nom) return nom == 'gf_db' and 'started' or 'missing' end,
    GetCurrentResourceName = function() return 'gf_attack' end,
    SetTimeout = function() end,
    -- La boucle de tic du serveur tourne en coroutine : Wait rend la main.
    CreateThread = function(fn) fils[#fils + 1] = coroutine.create(fn) end,
    Wait = function() coroutine.yield() end,
    TriggerEvent = function(name) if name == 'gf:roundEnded' then manchesFinies = manchesFinies + 1 end end,
    Player = function() return { state = { set = function() end } } end,
    LoadResourceFile = function() return nil end,
    vector3 = function(x, y, z) return { x = x, y = y, z = z } end,
    vec3 = function(x, y, z) return { x = x, y = y, z = z } end,
    json = { decode = function() return nil end, encode = function() return '{}' end },
}, { __index = function(_, key)
    local v = _G[key]
    if v ~= nil then return v end
    return function() end
end })

for _, f in ipairs({ 'gf_attack/config.lua', 'gf_attack/config_serveur.lua', 'gf_attack/chrono.lua', 'gf_attack/rules.lua', 'gf_db/participants.lua', 'gf_attack/bilan.lua', 'gf_attack/visites.lua', 'gf_attack/livraisons.lua', 'gf_attack/server.lua' }) do
    assert(loadfile(base .. f, 't', env))()
end

-- Deux joueurs entrent, l'admin lance une manche de test.
handlers['gf:modeJoined'](1, 'attack')
handlers['gf:modeJoined'](2, 'attack')
commands['startround'](1, {})

-- Avance l'horloge seconde par seconde en faisant tourner la boucle de tic,
-- jusqu'à la phase de combat (sélection et placement passés).
local function avancer(secondes)
    for _ = 1, secondes do
        horloge = horloge + 1000
        for _, fil in ipairs(fils) do
            if coroutine.status(fil) == 'suspended' then
                local ok, erreur = coroutine.resume(fil)
                assert(ok, debug.traceback(fil, erreur))
            end
        end
    end
end
avancer(120)
voitures[10], voitures[11] = 1, 1 -- abandonnée et non enregistrée
avancer(1)
assert(voitures[10] and voitures[11], 'aucun nettoyage en combat')

-- On tue tour à tour chaque joueur jusqu'à la fin de la manche : un camp vidé
-- termine la manche (règles de AttackRules).
supprimes = {}
for _, victime in ipairs({ 1, 2 }) do
    avancer(1)
    handlers['gf:playerKilled'](victime, nil, 0, 'attack')
end

assert(manchesFinies == 1, 'la manche doit être terminée par les règles (' .. manchesFinies .. ')')
local vus = {}
for _, src in ipairs(supprimes) do vus[src] = true end
assert(vus[1] and vus[2], 'fin de manche : les véhicules des deux joueurs doivent être supprimés ('
    .. #supprimes .. ' suppression(s))')
assert(not voitures[10] and not voitures[11], 'véhicules abandonnés encore présents')
voitures[12] = 1 -- synchronisation tardive pendant la pause
local avant = apparitions
avancer(env.Config.EndDelay + 1)
assert(apparitions > avant and voitures[100 + apparitions], 'le nouveau véhicule doit rester')
avancer(env.Config.SelectTime + env.Config.PlacementTime + 2)
voitures[13] = 1
handlers['gf:playerKilled'](1, nil, 0, 'attack')
assert(manchesFinies == 2 and not voitures[13], 'nettoyage également à la victoire finale')
assert(voitures[20] and voitures[30], 'autre partie et lobby préservés')
print('Attaque : véhicules nettoyés avant inversion et en fin de match')

-- Deux parties publiques ne partagent ni état, ni véhicules, ni radio.
local buckets, canaux = {}, {}
core.GetMode = function(_, id) return buckets[id] and 'attack' or 'lobby' end
env.SetPlayerRoutingBucket = function(id, bucket) buckets[id] = bucket end
env.SetRoutingBucketPopulationEnabled = function(_, on) assert(not on) end
env.TriggerEvent = function(name, id, team, bucket)
    if name == 'gf_attack:radioTeam' and team then canaux[id] = bucket end
end
for n = 1, 2 do
    local premier = n * 100
    local groupes = {}
    for id = premier, premier + 19 do groupes[#groupes+1] = {id} end
    assert(api.PrepareMatch(groupes, 'secours_' .. n))
    for id = premier, premier + 19 do handlers['gf:modeJoined'](id, 'attack') end
    assert(buckets[premier] == n + 100 and canaux[premier] == buckets[premier])
end
avancer(2)
env.DeleteEntity = function(veh)
    assert(voitures[veh] == 101, 'suppression hors de la première partie publique')
    voitures[veh] = nil
end
voitures[101], voitures[102] = 101, 102
commands['endmatch'](100, {})
assert(not voitures[101] and voitures[102] == 102, 'seule la partie ciblée se termine')
