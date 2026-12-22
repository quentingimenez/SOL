local root=(os.getenv('GF_ROOT') or '.')..'/server-data/resources/[sol]/gf_domination/'
local hooks,api,modes,buckets,coords,teams,states={},{},{},{},{},{},{}
local clock,spawns,updated,result=0,0,0,nil
local core={
    RegisterMode=function() end,
    GetMode=function(_,id) return modes[id] or 'lobby' end,
    SetMode=function(_,id,mode) hooks['gf:modeLeft'](id,modes[id]) modes[id]=mode end,
    SetTeam=function(_,id,t) teams[id]=t end,
    Spawn=function(_,id,p) spawns=spawns+1 coords[id]=p end,
    ResolveSelection=function(_,_,ids) return ids end,
    GetEquippedWeapons=function() return {'a','b'} end,
    BuildWeaponList=function(_,ids) return ids end,
    UpdateWeapons=function(_,_,ids) assert(#ids==2) updated=updated+1 end,
}
local disk={['survey.local']='on'}
local function count(points) return tostring(#points) end
local tick
local env=setmetatable({
    RegisterNetEvent=function(k,f) hooks[k]=f end,
    LoadResourceFile=function(_,name) return disk[name] end,
    SaveResourceFile=function(_,name,data) disk[name]=data return true end,
    json={encode=count,decode=function() return {} end},
    exports=setmetatable({gf_core=core},{__call=function(_,name,fn) api[name]=fn end}),
    AddEventHandler=function(k,f) hooks[k]=f end,
    GetInvokingResource=function() return 'gf_lobby' end,
    CreateThread=function(f) tick=coroutine.wrap(f) tick() end,Wait=coroutine.yield,
    GetGameTimer=function() return clock end,
    SetRoutingBucketPopulationEnabled=function() end,
    SetPlayerRoutingBucket=function(id,b) buckets[id]=b end,
    GetPlayerRoutingBucket=function(id) return buckets[id] end,
    GetPlayerPed=function(id) return id end,GetEntityHealth=function() return 200 end,
    GetEntityCoords=function(id) return coords[id] end,
    TriggerEvent=function(k,v) if k=='gf:matchEnded' then result=v end end,
    TriggerClientEvent=function(_,id,d) states[id]=d end,
},{__index=_G})
for _,file in ipairs({'config','rules','server'}) do assert(loadfile(root..file..'.lua','t',env))() end
local function run(n)
    for _=1,n do clock=clock+250 tick() end
end
for j=0,1 do
    local groups={}
    for i=1,12 do groups[i]={j*12+i} end
    assert(api.PrepareMatch(groups,'nuketown',false))
    for i=1,12 do
        local id=i+j*12
        modes[id]='domination'
        hooks['gf:modeJoined'](id,'domination')
    end
end
assert(spawns==24 and buckets[1]~=buckets[13])
run(21)
assert(api.AllowDamage(1,12) and not api.AllowDamage(1,2) and not api.AllowDamage(1,24))
hooks['gf:playerKilled'](1,12,1,'domination')
assert(not api.AllowDamage(1,12))
run(7)
assert(spawns==24)
run(1)
assert(spawns==25)
hooks['gf_inventory:selectionChanged'](1)
assert(updated==1)
coords[1]=env.Dom.flags[1]
run(20)
assert(states[1].flags[1].owner==teams[1] and states[13].flags[1].owner==0)
-- 12,25 s écoulées, première capture à 12,25 s. Prochain point à 15 s.
assert(states[1].scores[teams[1]]==0)
run(10)
assert(states[1].scores[teams[1]]==0)
run(1)
assert(states[1].scores[teams[1]]==1)
-- L'équipe 2 prend A en force. Les morts de l'équipe 1 repartent côté C.
for id=2,12 do coords[id]=env.Dom.flags[2] end
coords[7],coords[8]=env.Dom.flags[1],env.Dom.flags[1]
hooks['gf:playerKilled'](1,7,1,'domination')
hooks['gf:playerKilled'](9,2,1,'domination')
hooks['gf:playerKilled'](13,20,1,'domination')
run(8)
assert(coords[1].x>6040 and coords[9].x<5964 and coords[13].x<5964)
assert(teams[1]==1 and teams[9]==2 and states[1].flags[1].owner==1)
-- Reprendre le scénario de score, sans autre capture.
for id=2,12 do coords[id]={x=6000,y=10015,z=13} end
coords[1]=env.Dom.flags[1]
run(199*20-1-8)
assert(not result)
run(1)
assert(result and #result.participants==12 and states[1].winner==teams[1])
run(20)
assert(modes[1]=='lobby' and modes[13]=='domination')
print('Domination : deux matchs, dégâts, casier, mort, capture, victoire et retour vérifiés')

-- Relevé fondateur, exclusivement en solo forcé.
local trace=assert(hooks['gf_domination:trace'])
env.source=1
assert(api.PrepareMatch({{1}},'nuketown',true))
modes[1]='domination'
hooks['gf:modeJoined'](1,'domination')
-- Même hors de l'ancien contour, aucun TP ni respawn de limite.
local before=spawns
coords[1]={x=6000,y=9989,z=13}
run(32)
assert(spawns==before and coords[1].y==9989)
local permitted=false
core.Peut=function(_,id,key) return id==1 and key=='maps.editer' and permitted end
env.TriggerClientEvent=function(k,id,data) if k=='gf_domination:releve' then env.reply=data end end
trace('start')
assert(env.reply==false)
permitted=true
run(1)
trace('start')
assert(#env.reply==0)
local function point(x,y)
    coords[1]={x=x+6000,y=y+10000,z=13}
    run(1)
    trace('add')
end
point(0,-10)
run(30)
point(1,-10)
run(1)
trace('undo')
assert(disk['perimetre-brouillon.json']=='1')
point(10,-10)
point(10,10)
run(1)
trace('finish')
assert(disk['perimetre-nuketown.json']=='3' and env.reply==false)
print('Relevé de périmètre OK')
