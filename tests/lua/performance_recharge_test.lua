package.path = (os.getenv('GF_ROOT') or '.') .. '/tests/lua/lib/?.lua;' .. package.path
local F = require('fivem')
local ped, hash, ammo, reload, dead = 1,42,0,false,false
local reads, writes, timers = 0,{},0
local sb = F.sandbox({globals={
    Wait = coroutine.yield,
    PlayerPedId = function() return ped end,
    IsPedReloading = function() return reload end,
    IsEntityDead = function() return dead end,
    GetSelectedPedWeapon = function() reads=reads+1 return hash end,
    GetAmmoInClip = function() return true,ammo end,
    GetMaxAmmoInClip = function() return 30 end,
    SetResourceKvpInt = function(k,v) writes[#writes+1]={k,v} end,
}})
sb:load('server-data/resources/[sol]/gf_ui/reload.lua')
local now=sb.env.GetGameTimer
sb.env.GetGameTimer=function() timers=timers+1 return now() end
local tick = coroutine.wrap(sb.threads[1])
for _=1,40 do assert(tick()==25) end
assert(reads==0, 'lectures d’arme au repos : '..reads)
local function measure(change)
    reload, dead, ammo = true, false, 0
    assert(tick()==0)
    for _=1,20 do assert(tick()==0) end
    sb:advance(500)
    change()
    reload=false
    assert(tick()==25)
end
measure(function() ammo=30 end)
assert(#writes==1 and writes[1][1]=='reload:v1:42:30' and writes[1][2]==500)
assert(timers==2,'mesures de temps pendant la recharge : '..timers)
measure(function() ammo=29 end)
measure(function() ammo=30 dead=true end)
measure(function() ammo=30 ped=2 end)
measure(function() ammo=30 hash=43 end)
assert(#writes==1)
print('Recharge : repos, chargeur plein, interruptions, mort et changement de personnage vérifiés')
