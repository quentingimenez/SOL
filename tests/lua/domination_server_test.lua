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
local T = dofile('tests/lua/lib/assert.lua')
local visites, evenements, panne = {}, {}, false
local comptes = dofile('tests/lua/lib/visites.lua')({
    jeton = function(id) return visites[id] or 'visite' end,
    uid = function(id) return id + 7500 end,
    reaffectee = function(id) return id >= 62 end,
})
local function journal(nom, instance)
    local liste = {}
    for _, e in ipairs(evenements) do
        if e.nom == nom and e.data.instance == instance then liste[#liste + 1] = e.data end
    end
    return liste
end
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
    exports=setmetatable({gf_core=core,gf_db=comptes},{__call=function(_,name,fn) api[name]=fn end}),
    AddEventHandler=function(k,f) hooks[k]=f end,
    GetInvokingResource=function() return 'gf_lobby' end,
    CreateThread=function(f) tick=coroutine.wrap(f) tick() end,Wait=coroutine.yield,
    GetGameTimer=function() horloge=horloge+1 return clock end,
    GetResourceState=function() return panne and 'stopped' or 'started' end,
    GetCurrentResourceName=function() return 'gf_domination' end,
    GetPlayers=function()
        local ids={}
        for id in pairs(modes) do ids[#ids+1]=tostring(id) end
        return ids
    end,
    GetPlayerName=function(id) return 'J' .. id end,
    SetRoutingBucketPopulationEnabled=function() end,
    SetPlayerRoutingBucket=function(id,b) buckets[id]=b end,
    GetPlayerRoutingBucket=function(id) return buckets[id] end,
    GetPlayerPed=function(id) lectures[id]=(lectures[id] or 0)+1 return id end,GetEntityHealth=function() return 200 end,
    GetEntityCoords=function(id) return coords[id] end,
    TriggerEvent=function(k,v)
        evenements[#evenements+1]={nom=k,data=v}
        if k=='gf:matchEnded' then result=v end
    end,
    TriggerClientEvent=function(k,id,d)
        assert(k=='gf_domination:state')
        messages=messages+1
        recus[id]=(recus[id] or 0)+1
        states[id]=copie(d)
    end,
},{__index=_G})
for _,file in ipairs({'config','../gf_db/participants','rules','server'}) do assert(loadfile(root..file..'.lua','t',env))() end
local repartir=env.Dom.teams
env.Dom.teams=function(...)
    local equipes,n=repartir(...)
    compositions[equipes]=true
    return equipes,n
end
local function run(n)
    for _=1,n do clock=clock+250 tick() end
end
local function eteindre()
    panne,env.exports.gf_db=true,nil
end
local function ouvrir(id)
    panne,env.exports.gf_db=false,comptes
    visites[id]='retour-'..id
    local compte,jeton=comptes:Session(id)
    hooks['gf_db:sessionRouverte'](id,compte,jeton)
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
T.equal(#journal('gf:modeKill', buckets[1]), 1, 'première mort dans sa propre instance')
T.equal(#journal('gf:modeKill', buckets[13]), 0, 'aucune mort dans la seconde instance avant inversion')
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
    'écarts '..(coords[1].x-env.Dom.bases[2].x)..','..(coords[9].x-env.Dom.bases[1].x)..','..(coords[13].x-env.Dom.bases[1].x)..' ' ..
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
eteindre()
run(30)
T.equal(result,nil,'aucune clôture sans confirmation des visites au point décisif')
T.equal(states[1].scores[teams[1]],199,'aucun rattrapage de points pendant la coupure')
for id=1,23 do ouvrir(id) end
run(1)
ouvrir(24)
assert(result and #result.participants==12 and states[1].winner==teams[1])
assert(spawns==avantVictoire,'aucune réapparition au pas de la victoire')
hooks['gf_inventory:selectionChanged'](1)
assert(updated==1,'équipement figé en fin de partie')
run(20)
assert(modes[1]=='lobby' and modes[13]=='domination')
local un, deux = buckets[1], buckets[13]
local depart = journal('gf:matchStarted', un)
T.equal(#depart, 1, 'premier début unique')
T.equal(#(depart[1] and depart[1].joueurs or {}), 12, 'effectif initial')
T.equal(#journal('gf:matchStarted', deux), 1, 'deuxième début indépendant')
for _, p in ipairs(depart[1].joueurs) do
    T.equal(p.src, nil, 'aucune adresse dans la liste des joueurs')
    T.equal(p.compte, 'fivem:' .. (100000 + p.uid), 'compte lié à son UID')
end
for _, p in ipairs(result.participants) do
    T.equal(p.src, nil, 'aucune adresse dans la liste finale')
    T.equal(p.compte, 'fivem:' .. (100000 + p.uid), 'même compte à la clôture')
end
local morts = journal('gf:modeKill', un)
T.equal(#morts, 4, 'une mort initiale, deux à la rotation et une avant la victoire')
T.equal(morts[1].victim.uid, 7501, 'première victime')
T.equal(morts[1].killer.uid, 7512, 'premier tireur')
T.equal(morts[2].victim.uid, 7501, 'première victime après retour')
T.equal(morts[2].killer.uid, 7507, 'deuxième tireur')
T.equal(morts[3].victim.uid, 7509, 'seconde victime après rotation')
T.equal(morts[3].killer.uid, 7502, 'troisième tireur')
T.equal(morts[4].victim.uid, 7502, 'victime au pas de la victoire')
T.equal(morts[4].killer.uid, 7507, 'tireur au pas de la victoire')
T.equal(#journal('gf:modeKill', deux), 1, 'quatrième mort en parallèle dans la seconde instance')
local rows = (journal('gf:matchResults', un)[1] or {}).rows or {}
T.equal(#rows, 12, 'résultats individuels')
local scores={}
for _,row in ipairs(rows) do scores[row.name]=row end
T.equal((scores.J1 or {}).deaths, 2, 'victime initiale et nouvelle mort pendant la rotation')
T.equal((scores.J9 or {}).deaths, 1, 'seconde victime dans les résultats')
T.equal((scores.J7 or {}).kills, 2, 'deux éliminations du deuxième tireur')
T.equal((scores.J2 or {}).kills, 1, 'élimination du troisième tireur')
T.equal((scores.J12 or {}).kills, 1, 'tueur dans les résultats')
T.equal(#journal('gf:matchAborted', un), 0, 'aucun abandon après victoire')
-- Dans la même seconde, la contestation change deux fois, sans faire
-- progresser le drapeau. Un joueur hors de la zone doit voir les deux.
run((-clock % 1000)//250)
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
T.equal(#journal('gf:matchAborted', deux), 1, 'une équipe absente, un seul abandon')
T.equal(#journal('gf:matchEnded', deux), 0, 'aucune victoire fictive')
T.equal(#journal('gf:matchResults', deux), 0, 'aucun classement pour une annulation')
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
local lecturesRegistre,sessionInitiale=0,comptes.Session
comptes.Session=function(...)
    lecturesRegistre=lecturesRegistre+1
    return sessionInitiale(...)
end
run(240)
comptes.Session=sessionInitiale
T.equal(lecturesRegistre,240*40,'une seule confirmation par joueur et par pas sans attente')
assert(horloge==240 and messages==2400, 'états en une minute pour 40 joueurs : '..messages)
assert(parcours==0,'aucun balayage des réservations après le départ : '..parcours)
for id=101,140 do
    assert(states[id].countdown==-60 and not states[id].winner and not states[id].zone)
    core:SetMode(id,'lobby')
end
run(1)
print('Domination : 2 400 messages par minute stable pour 40 joueurs')

-- Relevé fondateur, exclusivement en solo forcé.
evenements={}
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
hooks['gf:playerKilled'](1, nil, 1, 'domination')
run(9)
env.Dom.target=1
coords[1]=env.Dom.flags[1]
run(43)
for _,nom in ipairs({'gf:matchStarted','gf:modeKill','gf:matchEnded','gf:matchResults'}) do
    local liste=journal(nom,buckets[1])
    T.equal(#liste,1,nom .. ' unique pendant la partie forcée')
    T.equal((liste[#liste] or {}).forced,true,nom .. ' marqué comme essai')
end
env.Dom.target=200
disk['survey.local']=nil
hooks['gf_domination:trace']=nil
assert(loadfile(root..'server.lua','t',env))()
assert(not hooks['gf_domination:trace'])
print('Relevé de périmètre OK')

env.TriggerClientEvent=function(_,id,d) states[id]=d end
evenements,result={},nil
local groupes={}
for id=25,36 do groupes[#groupes+1]={id} end
assert(api.PrepareMatch(groupes,'nuketown',false))
for id=25,36 do modes[id]='domination' hooks['gf:modeJoined'](id,'domination') end
local a,b,c=25,36,26
assert(teams[a]~=teams[b] and teams[a]==teams[c])
coords[a], coords[b] = env.Dom.flags[1], env.Dom.flags[2]
run(4020)
T.equal(states[a].scores[1],200,'égalité à la cible, camp 1')
T.equal(states[a].scores[2],200,'égalité à la cible, camp 2')
T.equal(result,nil,'pas de victoire sur égalité')
coords[c]=env.Dom.flags[3]
run(20)
for _,id in ipairs({a,b}) do
    T.equal(states[id].winner,teams[a],'vainqueur commun')
    T.equal(states[id].scores[teams[a]],202,'score réel au-delà du plafond')
    T.equal(states[id].scores[teams[b]],201,'score final adverse')
end
T.equal(result and result.score and result.score[teams[a]],202,'départage archivé')
T.equal(result and result.score and result.score[teams[b]],201,'score adverse archivé')
run(20)
T.equal(#journal('gf:matchAborted',buckets[a]),0,'fin unique après départage')

-- Une réservation et un retour de mort ne suivent pas un changement de visite.
assert(api.PrepareMatch({{37}},'nuketown',true))
visites[37]='après réservation'
modes[37]='domination'
hooks['gf:modeJoined'](37,'domination')
T.equal(modes[37],'lobby','réservation nominative')
assert(api.PrepareMatch({{38}},'nuketown',true))
modes[38]='domination'
hooks['gf:modeJoined'](38,'domination')
run(21)
hooks['gf:playerKilled'](38,nil,1,'domination')
visites[38]='après mort'
local avant=spawns
run(10)
T.equal(spawns,avant,'pas de réapparition sur une autre session')
local retraits=journal('gf:participationRetiree',buckets[38])
T.equal(#retraits,1,'une seule sortie pour la visite remplacée')
hooks['onResourceStop']('gf_domination')
T.equal(#journal('gf:matchAborted',buckets[38]),1,'partie interrompue sans double abandon')
run(22)
local escouades, positions = {}, {}
for premier=41,53,6 do
    local groupe={}
    for id=premier,premier+5 do groupe[#groupe+1]=id end
    escouades[#escouades+1]=groupe
end
assert(api.PrepareMatch(escouades,'nuketown',false))
for id=41,58 do
    modes[id]='domination'
    hooks['gf:modeJoined'](id,'domination')
    local pt=coords[id]
    local xy=('%f,%f'):format(pt.x,pt.y)
    T.check(not positions[xy],'point distinct en 6 contre 12 pour '..id)
    positions[xy]=true
    for i,drapeau in ipairs(env.Dom.flags) do
        T.check((pt.x-drapeau.x)^2+(pt.y-drapeau.y)^2>env.Dom.radius^2,
            'aucune apparition sur le drapeau '..i..', joueur '..id)
    end
end
run(44)
for _,flag in ipairs(states[41].flags) do
    T.equal(flag.owner,0,'aucun drapeau acquis sans bouger')
end
-- Le groupe de douze doit garder assez de points après inversion des bases.
for id=41,58 do
    coords[id] = teams[id] == 1 and env.Dom.flags[3] or env.Dom.flags[2]
end
run(1)
for id=41,58 do
    if teams[id] == 2 then hooks['gf:playerKilled'](id,41,1,'domination') end
end
run(8)
local nouveaux = {}
for id=41,58 do
    if teams[id] == 2 then
        local pt=coords[id]
        T.check(pt.x < 5964, 'inversion de la base du grand groupe')
        local xy=('%f,%f'):format(pt.x,pt.y)
        T.check(not nouveaux[xy], 'réapparition distincte après inversion')
        nouveaux[xy]=true
        local drapeau=env.Dom.flags[1]
        T.check((pt.x-drapeau.x)^2+(pt.y-drapeau.y)^2>env.Dom.radius^2,
            'aucune réapparition sur le drapeau après inversion')
    end
end
eteindre()
avant=spawns
hooks['gf:playerKilled'](58,nil,0,'domination')
run(12)
T.equal(spawns,avant,'pas de retour sans visite')
ouvrir(58)
run(12)
T.equal(spawns,avant+1,'mort pendant le redémarrage, retour unique')
for id=41,57 do core:SetMode(id,'lobby') end
run(1)
eteindre()
run(21)
T.equal(modes[58],'domination','attente de la confirmation de la visite')
ouvrir(58)
run(2)
T.equal(modes[58],'lobby','retour de fin de match même après redémarrage')
-- Une ressource recréée a perdu ses parties, y compris les sorties différées.
assert(api.PrepareMatch({{59},{60}},'nuketown',true))
for id=59,60 do modes[id]='domination' hooks['gf:modeJoined'](id,'domination') end
eteindre()
hooks.onResourceStop('gf_domination')
assert(loadfile(root..'server.lua','t',env))()
hooks.onResourceStart('gf_domination')
T.equal(modes[59],'domination','attendre la visite pour récupérer le joueur isolé')
modes[60]='attack'
ouvrir(59)
ouvrir(60)
T.equal(modes[59],'lobby','retour depuis un monde détruit au redémarrage')
T.equal(modes[60],'attack','conserver tout autre mode')
modes[61]='domination'
hooks.onResourceStart('gf_domination')
T.equal(modes[61],'lobby','ressource recréée après le retour de la base')

-- Le départ de l'ancien occupant est livré après la réservation du
-- suivant, voire après son entrée ou la reprise technique de sa visite.
do
    local rappels={}
    env.SetTimeout=function(delai,fn) assert(delai==0) rappels[#rappels+1]=fn end
    local function confirmer()
        local liste=rappels
        rappels={}
        for _,suite in ipairs(liste) do suite() end
    end
    local function depart(id)
        env.source=id
        hooks.playerDropped()
        env.source=64
    end
    assert(api.PrepareMatch({{62},{63}},'nuketown',true))
    depart(62)
    confirmer()
    for id=62,63 do modes[id]='domination' hooks['gf:modeJoined'](id,'domination') end
    T.equal(modes[62],'domination','réservation conservée après un départ tardif')
    run(21)
    T.check(api.AllowDamage(62,63),'deux adversaires inscrits')
    depart(63)
    confirmer()
    T.check(api.AllowDamage(62,63),'la nouvelle visite reste inscrite')
    depart(63)
    ouvrir(63)
    confirmer()
    T.check(api.AllowDamage(62,63),'le rappel antérieur ne ferme pas la reprise')
    depart(63)
    panne=true
    confirmer()
    panne=false
    T.check(not api.AllowDamage(62,63),'fin de la visite après départ réel')
    core:SetMode(62,'lobby')
    core:SetMode(63,'lobby')
    assert(api.PrepareMatch({{63}},'nuketown',true))
    depart(63)
    panne=true
    confirmer()
    panne=false
    T.check(api.PrepareMatch({{63}},'nuketown',true),'réservation libérée au départ réel')
    -- FiveM garde les identifiants un tick au-delà de la présence.
    -- Une reprise du même compte est distincte du joueur sorti.
    local session,nom=comptes.Session,env.GetPlayerName
    local compte=session(comptes,63)
    env.GetPlayerIdentifiers=function() return {compte} end
    depart(63)
    env.GetPlayerName=function() return nil end
    comptes.Session=function() return nil end
    confirmer()
    comptes.Session,env.GetPlayerName=session,nom
    T.check(api.PrepareMatch({{63}},'nuketown',true),'sortie libérée malgré un Cfx encore lisible')
    depart(63)
    confirmer()
    T.check(not api.PrepareMatch({{63}},'nuketown',true),'la place suivante reste réservée')
end

T.finish('Domination en instances')
