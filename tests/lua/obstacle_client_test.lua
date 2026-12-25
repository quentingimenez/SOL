package.path = (os.getenv('GF_ROOT') or '.') .. '/tests/lua/lib/?.lua;' .. package.path
local T = require('assert')
local F = require('fivem')
local visible, reseau = true, 7200
local sb = F.sandbox({ resource = 'gf_core', globals = {
    GetPlayerFromServerId = function(id) return id == 9 and 4 or -1 end,
    GetPlayerPed = function(index) return index == 4 and 20 or 0 end,
    NetworkGetNetworkIdFromEntity = function(ped) assert(ped == 20) return reseau end,
    PlayerPedId = function() return 30 end,
    DoesEntityExist = function(e) return e == 20 or e == 30 end,
    HasEntityClearLosToEntity = function(a, b, flags)
        T.check(a == 20 and b == 30 and flags == 17, 'du tireur vers la victime')
        return visible
    end,
} })
sb:load('server-data/resources/[sol]/gf_core/obstacle_client.lua')
sb:emit('baseevents:onPlayerKilled', 9)
visible = false
sb:emit('baseevents:onPlayerKilled', -1)
sb:emit('baseevents:onPlayerKilled', 12)
T.equal(#sb.sent, 0, 'aucun rapport sans observation')
sb:emit('baseevents:onPlayerKilled', 9)
T.equal(#sb.sent, 1, 'un seul rapport')
T.equal(sb.sent[1].nom, 'gf_audit:obstacle', 'rapport au serveur')
T.equal(sb.sent[1].args[1], 7200, 'seul le personnage observé est transmis')
for _, absent in ipairs({ 0, -1, false }) do
    reseau = absent
    sb:emit('baseevents:onPlayerKilled', 9)
end
T.equal(#sb.sent, 1, 'aucun rapport sans personnage réseau valide')
T.finish('obstacle client')
