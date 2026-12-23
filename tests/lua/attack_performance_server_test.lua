-- Deux parties de vingt joueurs, le mode de test vide et deux éliminations.
package.path = (os.getenv('GF_ROOT') or '.') .. '/tests/lua/lib/?.lua;' .. package.path
local F = require('fivem')
local base = 'server-data/resources/[sol]/gf_attack/'
local function noop() end
local buckets, teams, spawns = {}, {}, {}
local calls, sweeps, timers, sorts = 0,0,0,0
local core = setmetatable({
    GetMode = function(_,id) return buckets[id] and 'attack' or 'lobby' end,
    SetTeam = function(_,id,team) teams[id] = team end,
    GetSelectionSettings = function() return {count=2,armour=100} end,
    Spawn = function(_,id,opts) spawns[id] = opts end,
}, {__index=function() return noop end})
local sb = F.sandbox({
    resource='gf_attack',
    exports={
        gf_core=core, gf_db=require('visites')(),
        gf_maps={GetActiveMaps=function() calls=calls+1 return {} end},
    },
    globals={
        vector3=function(x,y,z) return {x=x,y=y,z=z} end,
        RegisterCommand=noop, Wait=coroutine.yield, GetResourceState=function() return 'started' end,
        GetPlayerName=tostring, GetPlayerPed=function() return 0 end,
        SetPlayerRoutingBucket=function(id,bucket) buckets[id]=bucket end,
        SetRoutingBucketPopulationEnabled=noop,
        GetAllVehicles=function() return {} end,
        pairs=function(t)
            -- Seule la table des réservations a des joueurs des deux parties.
            if t[100] and t[200] then sweeps=sweeps+1 end
            return pairs(t)
        end,
        table=setmetatable({sort=function(t,cmp)
            if #t==10 then sorts=sorts+1 end
            table.sort(t,cmp)
        end}, {__index=table}),
    },
})
sb.env.GetGameTimer = function() timers=timers+1 return sb.now end
for _,name in ipairs({'config','config_serveur','chrono','rules','../gf_db/participants','visites','bilan','livraisons','server'}) do
    sb:load(base..name..'.lua')
end
local tick = coroutine.wrap(sb.threads[1])
tick()
timers=0
tick()
local idle=timers
calls=0
for i=1,2 do
    local groups={}
    for id=i*100+19,i*100,-1 do groups[#groups+1]={id} end
    assert(sb.provided.PrepareMatch(groups,'secours_'..i))
    for _,g in ipairs(groups) do sb:emit('gf:modeJoined',g[1],'attack') end
end
local reservations=calls
sb.sent={}
sorts,sweeps=0,0
sb:advance(1000)
tick()
local selectSorts=sorts
local selectSweeps=sweeps
-- Seul l'ordre d'arrivée donne le rang. Les adresses de transport décroissent ici.
for i=1,2 do
    local counts={A=0,B=0}
    for id=i*100+19,i*100,-1 do
        local t=teams[id]
        local cfg, pos=sb.env.Config, assert(spawns[id])
        local center=cfg.Zones[i].center
        local index=counts[t]
        counts[t]=index+1
        if pos.vehicle then
            local side=(index%3-1)*cfg.VehicleSideSpacing
            local distance=cfg.Zones[i].radius+cfg.AttackSpawnDistance+math.floor(index/3)*cfg.VehicleRowSpacing
            -- La première partie commence au nord, la seconde à l'est.
            assert(math.abs(pos.x-center.x-(i==1 and -side or distance))<1e-6)
            assert(math.abs(pos.y-center.y-(i==1 and distance or side))<1e-6)
        elseif index==0 then
            assert(pos.x==center.x and pos.y==center.y)
        end
    end
    assert(counts.A==10 and counts.B==10)
end
sb.sent={}
sb:advance(1000)
tick()
local hud, views = {}, {}
for _,event in ipairs(sb.sent) do
    if event.nom=='gf_ui:hud' then
        local target, data=event.cible, event.args[1]
        assert(not hud[target] and data.timer==sb.env.Config.SelectTime-1)
        assert(data.title=='Attaque de zone · Manche 1')
        assert(data.left.sub=='10 / 10 en vie' and data.right.sub=='10 / 10 en vie')
        assert(data.badge.color==sb.env.Config.Teams[teams[target]].color)
        assert(data.badge.text==(teams[target]=='A' and 'TU ATTAQUES' or 'TU DÉFENDS'))
        assert(data.subtitle:find(sb.env.Config.Zones[target//100].name,1,true))
        hud[target]=true
        views[data]=true
    end
end
local unique=0
for _ in pairs(views) do unique=unique+1 end
for id in pairs(buckets) do assert(hud[id]) end
sb:advance(sb.env.Config.SelectTime*1000)
tick()
sb:advance(sb.env.Config.PlacementTime*1000)
tick()
sb:emit('gf:playerKilled',100,nil,0,'attack')
assert(teams[100]~=teams[101])
sb:emit('gf:playerKilled',101,nil,0,'attack')
sb.sent={}
sb:advance(1000)
tick()
local eliminated, count=0,0
for _,event in ipairs(sb.sent) do
    if event.nom=='gf_ui:hud' then
        count=count+1
        local data=event.args[1]
        assert(data.badge.color==sb.env.Config.Teams[teams[event.cible]].color)
        if data.badge.text:find('ÉLIMINÉ') then
            assert(event.cible==100 or event.cible==101)
            eliminated=eliminated+1
        end
    end
end
assert(eliminated==2 and count==40)
-- Seul un attaquant vivant peut suspendre le chrono de son monde.
local attaquant,defenseur
for id=102,119 do
    if teams[id]=='A' then attaquant=id else defenseur=id end
end
local function pause(dedans)
    sb.env.GetPlayerPed=function(id) return id==dedans and id or 0 end
    sb.env.GetEntityCoords=function() return sb.env.Config.Zones[1].center end
    sb.sent={}
    sb:advance(1000)
    tick()
    local pauses=0
    for _,e in ipairs(sb.sent) do
        if e.nom=='gf_ui:hud' and e.args[1].subtitle:find('Chrono en pause',1,true) then
            assert(e.cible>=100 and e.cible<120)
            pauses=pauses+1
        end
    end
    return pauses
end
assert(pause(attaquant)==20,'tous les joueurs de cette instance voient la pause')
assert(pause(defenseur)==0,'aucune pause pour le défenseur')
assert(pause(teams[100]=='A' and 100 or 101)==0,'aucune pause pour le joueur éliminé')
print(('Attaque, 2 × 20 joueurs : horloge à vide %d, cartes %d, parcours global %d, tris des équipes %d, vues HUD %d')
    :format(idle,reservations,selectSweeps,selectSorts,unique))
assert(idle==0 and reservations==2 and selectSweeps==1 and selectSorts==0 and unique==4)
