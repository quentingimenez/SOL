local root=(os.getenv('GF_ROOT') or '.')..'/server-data/resources/[sol]/gf_domination/'
local hooks,api,modes,buckets,coords,teams,states={},{},{},{},{},{},{}
local clock,spawns,updated,result=0,0,0,nil
local selections=0
local core={
    RegisterMode=function() end,
    GetMode=function(_,id) return modes[id] or 'lobby' end,
    SetMode=function(_,id,mode) hooks['gf:modeLeft'](id,modes[id]) modes[id]=mode end,
    SetTeam=function(_,id,t) teams[id]=t end,
    Spawn=function(_,id,p) spawns=spawns+1 coords[id]=p end,
    ResolveSelection=function(_,_,ids) selections=selections+1 return ids or {'a','b'} end,
    GetEquippedWeapons=function() return {'a','b'} end,
    BuildWeaponList=function(_,ids) return ids end,
    UpdateWeapons=function(self,id,ids)
        assert(#self:ResolveSelection(id,ids)==2)
        updated=updated+1
    end,
}
local disk={['survey.local']='on'}
local function count(points) return tostring(#points) end
local tick
local messages,recus,lectures,horloge=0,{},{},0
local compositions,parcours={},0
-- Un paquet réseau est figé au moment de l'envoi. Le serveur continuera
-- à modifier ses drapeaux et scores après sa livraison.
local function copie(v)
    if type(v)~='table' then return v end
    local t={}
    for k,item in pairs(v) do t[k]=copie(item) end
    return t
end
local env=setmetatable({
    pairs=function(t)
        if compositions[t] then parcours=parcours+1 end
        return pairs(t)
    end,
    RegisterNetEvent=function(k,f) hooks[k]=f end,
    LoadResourceFile=function(_,name) return disk[name] end,
    SaveResourceFile=function(_,name,data) disk[name]=data return true end,
    json={encode=count,decode=function() return {} end},
    exports=setmetatable({gf_core=core},{__call=function(_,name,fn) api[name]=fn end}),
    AddEventHandler=function(k,f) hooks[k]=f end,
    GetInvokingResource=function() return 'gf_lobby' end,
    CreateThread=function(f) tick=coroutine.wrap(f) tick() end,Wait=coroutine.yield,
    GetGameTimer=function() horloge=horloge+1 return clock end,
    SetRoutingBucketPopulationEnabled=function() end,
    SetPlayerRoutingBucket=function(id,b) buckets[id]=b end,
    GetPlayerRoutingBucket=function(id) return buckets[id] end,
    GetPlayerPed=function(id) lectures[id]=(lectures[id] or 0)+1 return id end,GetEntityHealth=function() return 200 end,
    GetEntityCoords=function(id) return coords[id] end,
    TriggerEvent=function(k,v) if k=='gf:matchEnded' then result=v end end,
    TriggerClientEvent=function(k,id,d)
        assert(k=='gf_domination:state')
        messages=messages+1
        recus[id]=(recus[id] or 0)+1
        states[id]=copie(d)
    end,
},{__index=_G})
for _,file in ipairs({'config','rules','server'}) do assert(loadfile(root..file..'.lua','t',env))() end
local repartir=env.Dom.teams
env.Dom.teams=function(...)
    local equipes,n=repartir(...)
    compositions[equipes]=true
    return equipes,n
end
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
horloge=0
run(3)
assert(horloge==3,'lectures d’horloge pour trois pas et deux instances : '..horloge)
assert(messages==24 and states[1].countdown==5)
messages=0
run(1)
assert(messages==24 and states[1].countdown==4)
run(3)
assert(messages==24,'messages pendant une seconde stable : '..messages)
for id=1,24 do assert(recus[id]==2 and states[id].team==teams[id] and states[id].survey==false) end
run(14)
assert(api.AllowDamage(1,12) and not api.AllowDamage(1,2) and not api.AllowDamage(1,24))
hooks['gf:playerKilled'](1,12,1,'domination')
assert(not api.AllowDamage(1,12))
hooks['gf_inventory:selectionChanged'](1)
hooks['gf_inventory:selectionChanged'](999)
assert(updated==0,'aucune mise à jour pour un mort ou un joueur hors instance')
local vivant=lectures[1]
run(1)
assert(states[1].respawn==2 and not states[2].respawn)
run(6)
assert(spawns==24 and states[1].respawn==1 and lectures[1]==vivant)
run(1)
assert(spawns==25 and not states[1].respawn and lectures[1]==vivant)
local avantChoix=selections
hooks['gf_inventory:selectionChanged'](1)
assert(updated==1)
assert(selections==avantChoix+1,'sélections par modification : '..(selections-avantChoix))
coords[1]=env.Dom.flags[1]
run(1)
assert(states[1].zone==1 and states[2].zone==nil)
local premier,second=recus[2],recus[13]
run(1)
assert(recus[2]==premier+1 and recus[13]==second and states[2].flags[1].progress==2)
run(18)
assert(states[1].flags[1].owner==teams[1] and states[13].flags[1].owner==0)
local autour,loin=recus[2],recus[3]
local base=coords[2]
coords[2]=env.Dom.flags[1]
run(1)
assert(recus[2]==autour+1 and states[2].zone==1 and recus[3]==loin)
coords[2]=base
run(1)
assert(recus[2]==autour+2 and states[2].zone==nil and recus[3]==loin)
-- Première capture à 12,25 s. Prochain point à 15 s.
assert(states[1].scores[teams[1]]==0)
run(8)
assert(states[1].scores[teams[1]]==0)
run(1)
assert(states[1].scores[teams[1]]==1)
-- L'équipe 2 envahit A au pas même de la réapparition. La rotation
-- doit la précéder, sans déplacer les joueurs de l'autre instance.
for id=2,12 do coords[id]=env.Dom.flags[2] end
hooks['gf:playerKilled'](1,7,1,'domination')
hooks['gf:playerKilled'](9,2,1,'domination')
hooks['gf:playerKilled'](13,20,1,'domination')
run(7)
coords[7],coords[8]=env.Dom.flags[1],env.Dom.flags[1]
run(1)
assert(coords[1].x>6040 and coords[9].x<5964 and coords[13].x<5964)
assert(coords[1].x<env.Dom.bases[2].x and coords[9].x>env.Dom.bases[1].x and coords[13].x<env.Dom.bases[1].x,
    'chaque base conserve sa prochaine place après la rotation')
assert(teams[1]==1 and teams[9]==2 and states[1].flags[1].owner==1)
-- Reprendre le scénario de score, sans autre capture.
for id=2,12 do coords[id]={x=6000,y=10015,z=13} end
coords[1]=env.Dom.flags[1]
run(199*20-8-8)
local avantVictoire=spawns
hooks['gf:playerKilled'](2,7,1,'domination')
run(7)
assert(not result)
run(1)
assert(result and #result.participants==12 and states[1].winner==teams[1])
assert(spawns==avantVictoire,'aucune réapparition au pas de la victoire')
hooks['gf_inventory:selectionChanged'](1)
assert(updated==1,'équipement figé en fin de partie')
run(20)
assert(modes[1]=='lobby' and modes[13]=='domination')
-- Dans la même seconde, la contestation change deux fois, sans faire
-- progresser le drapeau. Un joueur hors de la zone doit voir les deux.
assert(clock%1000==0 and teams[13]~=teams[24])
local a,b,avant=coords[13],coords[24],recus[14]
coords[13],coords[24]=env.Dom.flags[3],env.Dom.flags[3]
run(1)
assert(recus[14]==avant+1 and states[14].flags[3].contested and states[13].zone==3)
local conflit=states[14]
coords[13],coords[24]=a,b
run(1)
assert(recus[14]==avant+2 and not states[14].flags[3].contested and not states[13].zone)
assert(conflit.flags[3].contested and states[14].flags[3].progress==0)
run(1)
assert(recus[14]==avant+2)
-- L'abandon d'un camp termine le match et libère les joueurs restants.
for id=13,24 do if teams[id]==teams[24] then core:SetMode(id,'lobby') end end
run(1)
assert(states[13].winner==0)
run(20)
assert(modes[13]=='lobby')
assert(api.PrepareMatch({{13},{14}},'nuketown',true))
for id=13,14 do
    modes[id]='domination'
    hooks['gf:modeJoined'](id,'domination')
end
run(1)
assert(states[13].survey==false and states[14].survey==false)
for id=13,14 do core:SetMode(id,'lobby') end
print('Domination : deux matchs, dégâts, casier, mort, capture, victoire et retour vérifiés')

-- Une réservation sans arrivée expire au départ. Le nettoyage de la première
-- partie ne doit pas déloger le même joueur d'une seconde instance.
assert(api.PrepareMatch({{31},{32}},'nuketown',true))
modes[31]='domination'
hooks['gf:modeJoined'](31,'domination')
run(19)
assert(not api.PrepareMatch({{32}},'nuketown',true))
run(1)
assert(api.PrepareMatch({{32}},'nuketown',true))
core:SetMode(31,'lobby')
run(2)
modes[32]='domination'
hooks['gf:modeJoined'](32,'domination')
run(1)
assert(states[32] and modes[32]=='domination')
core:SetMode(32,'lobby')
run(20)
horloge=0
run(4)
assert(horloge==0,'aucune horloge sans partie')

-- Deux instances pleines au repos, 240 pas chacune. Le décompte négatif
-- assure un état par seconde, même si les drapeaux et scores sont stables.
for j=0,1 do
    local groupes={}
    for i=1,20 do groupes[i]={100+20*j+i} end
    assert(api.PrepareMatch(groupes,'nuketown',false))
    for _,groupe in ipairs(groupes) do
        local id=groupe[1]
        modes[id]='domination'
        hooks['gf:modeJoined'](id,'domination')
    end
end
run(20)
messages,horloge,parcours=0,0,0
run(240)
assert(horloge==240 and messages==2400, 'états en une minute pour 40 joueurs : '..messages)
assert(parcours==0,'aucun balayage des réservations après le départ : '..parcours)
for id=101,140 do
    assert(states[id].countdown==-60 and not states[id].winner and not states[id].zone)
    core:SetMode(id,'lobby')
end
run(1)
print('Domination : 2 400 messages par minute stable pour 40 joueurs')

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
assert(states[1].survey==true)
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
-- En configuration normale l'outil d'édition n'est même pas enregistré.
disk['survey.local']=nil
hooks['gf_domination:trace']=nil
assert(loadfile(root..'server.lua','t',env))()
assert(not hooks['gf_domination:trace'])
print('Relevé de périmètre OK')
