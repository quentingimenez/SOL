local F = dofile('tests/lua/lib/fivem.lua')
local racine = 'server-data/resources/[sol]/'
local demandes, pause = 0, false
local sb = F.sandbox({resource = 'gf_inventory', exports = {
    gf_db = dofile('tests/lua/lib/comptes.lua')({ Pret = function() return true end }),
    gf_core = { GetOwnedWeapons = function() return {} end, Notify = function() end },
}, globals = {
    GetResourceState = function() return 'started' end,
    GetPlayerName = function() return 'A' end,
    GetPlayerIdentifiers = function() return {'license:ab', 'fivem:100001'} end,
    RegisterCommand = function() end,
    MySQL = { query = { await = function() return {} end }, single = { await = function() end } },
    GFGarage = {
        possedes = function() if pause then pause = false coroutine.yield() end return {} end,
        equiper = function() demandes = demandes + 1 return true end,
    },
} })
sb:load('server-data/resources/[sol]/gf_db/visites.lua')
for _, chemin in ipairs({ 'gf_core/rate_limit', 'gf_inventory/coloris', 'gf_inventory/custom', 'gf_inventory/server', 'gf_inventory/dons' }) do
    sb:load(racine .. chemin .. '.lua')
end
local function ouvrir() sb:emit('gf_inventory:requestLocker') end
local function cliquer() sb:emit('gf_inventory:equipVehicle', 'base') end
ouvrir()
sb:advance(200)
cliquer()
assert(demandes == 1, 'clic rapide perdu')
cliquer()
assert(demandes == 1, 'cadence des écritures')
sb:advance(1000)
pause = true
local co = coroutine.create(ouvrir)
assert(coroutine.resume(co))
assert(coroutine.status(co) == 'suspended')
cliquer()
assert(coroutine.resume(co))
assert(demandes == 2, 'clic pendant la lecture perdu')
print('Garage : ouverture suivie d’un clic à 200 ms, lecture en vol et cadence vérifiées')
