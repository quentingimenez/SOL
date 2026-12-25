-- Rejouer le bilan réel de l'Attaque, y compris les faits qui précèdent
-- la sélection. La ligne resultats ne sert que de témoin au lecteur Python.
local serveur = dofile('tests/lua/lib/serveur_journal.lua')
local F = dofile('tests/lua/lib/fivem.lua')
local J = dofile('tests/lua/lib/json.lua')
local T = dofile('tests/lua/lib/assert.lua')
local function joueur(i, equipe)
    return { compte='fivem:'..(803000+i), jeton='visite-'..(3000+i), uid=3000+i, nom='J'..i, equipe=equipe }
end
for _,avant in ipairs({true,false}) do
    local r,db = serveur()
    for i=1,3 do
        db.modes[i]='redzone'
        r:emit('gf:modeJoined',i,'redzone')
    end
    r:emit('gf:matchStarted',{mode='redzone',joueurs={joueur(1),joueur(2),joueur(3)}})
    r:advance(0)
    r:emit('gf:modeKill',{mode='redzone',victim=joueur(2),killer=joueur(1)})
    db.uid[1],db.modes[1]=9001,'lobby'
    if avant then r:emit('gf:modeJoined',1,'lobby') end
    for _=1,2 do r:emit('gf:participationRetiree',{mode='redzone',joueur=joueur(1)}) end
    if not avant then r:emit('gf:modeJoined',1,'lobby') end
    r:emit('gf:participationRetiree',{mode='redzone',joueur=joueur(1)})
    r:advance(0)
    r:emit('gf:matchEnded',{mode='redzone',participants={joueur(2),joueur(3)}})
    r:emit('gf:matchResults',{mode='redzone',rows={{name='J3',kills=0,deaths=0},{name='J2',kills=0,deaths=1}}})
    r:tour()
    local sorties,entrees=0,0
    for _,l in ipairs(db.lignes) do
        if arg[1]=='--retrait' and l.match_id then print(J.encode(l)) end
        if l.type=='depart' and l.match_id and l.donnees.joueur.id=='fivem:803001' then sorties=sorties+1 end
        if l.type=='arrivee' and l.donnees.joueur.id=='fivem:809001' then entrees=entrees+1 end
    end
    if arg[1]=='--retrait' then return end
    T.equal(sorties,1,'un retrait de la visite initiale, ordre '..tostring(avant))
    T.equal(entrees,1,'la nouvelle entrée est préservée, ordre '..tostring(avant))
end

local s,d = serveur()
local bucket = 101
local etat = {
    equipes = {[3001]='A',[3002]='B'},
    stats = {[3001]={kills=1,deaths=0},[3002]={kills=0,deaths=1}},
}
s.env.Config = {Teams={A={label='A'},B={label='B'}}}
assert(loadfile(F.root()..'/server-data/resources/[sol]/gf_attack/bilan.lua','t',s.env))()
local B = s.env.GfAttackBilan
local bilan = B.nouveau(etat,bucket)
for uid,equipe in pairs(etat.equipes) do
    local i=uid-3000
    d.mondes[i],d.modes[i],d.equipes[i]=bucket,'attack',equipe
    etat.stats[uid].place={route=i,visite=joueur(i)}
    s:emit('gf:modeJoined',i,'attack')
end
s:advance(0)
s:emit('gf:modeKill',{mode='attack',instance=bucket,victim=joueur(2,'B'),killer=joueur(1,'A')})
B.debut(bilan,'carte')
etat.equipes[3002],d.equipes[2]='A','A'
s:emit('gf_attack:radioTeam',2,'A',bucket)
s:emit('gf_attack:radioTeam',1,'B',bucket+1)
B.fin(bilan,{participants={
    {uid=3001,equipe='A',kills=1,deaths=0},
    {uid=3002,equipe='A',kills=0,deaths=1},
},partis={},gagnant='A',score={A=1,B=0}},'carte')
s:tour()
local debut,modification
for _,l in ipairs(d.lignes) do
    if arg[1]=='--export' then print(J.encode(l)) end
    if l.type=='debut_match' then debut=l end
    if l.type=='equipe' then modification=l end
end
if arg[1]=='--export' then return end
T.equal(#debut.donnees.joueurs,2,'les deux UID sont inscrits malgré les adresses distinctes')
for _,entree in ipairs(debut.donnees.joueurs) do
    local stats=etat.stats[entree.joueur.uid]
    T.equal(entree.kills,stats.kills,'éliminations à la sélection')
    T.equal(entree.deaths,stats.deaths,'morts à la sélection')
end
T.equal((modification or {}).match_id,debut.match_id,'transfert dans la partie en cours')
T.equal(modification and modification.donnees.equipe,'A','équipe retenue après transfert')

for _,moment in ipairs({'inscription','rappel','apres'}) do
    local r,db=serveur()
    db.absents[8]=moment=='inscription'
    r:emit('gf:modeJoined',8,'redzone')
    if moment=='apres' then r:advance(0) end
    db.absents[8]=true
    r:advance(0)
    r:emit('gf:modeJoined',9,'redzone')
    r:emit('gf:modeLeft',9,'redzone')
    db.absents[8],db.jeton[8]=nil,'renouvelé'
    for _=1,2 do
        r:emit('gf_db:sessionRouverte',8,'fivem:803008','renouvelé')
    end
    r:emit('gf_db:sessionRouverte',9,'fivem:803009','visite-3009')
    r:advance(0)
    r:emit('gf:modeLeft',8,'redzone')
    r:tour()
    local arrivees,departs=0,0
    for _,l in ipairs(db.lignes) do
        if l.type=='arrivee' then
            arrivees=arrivees+1
            T.equal(l.donnees.joueur.id,'fivem:803008','compte confirmé '..moment)
        elseif l.type=='depart' and l.donnees.joueur.id=='fivem:803008' then
            departs=departs+1
        end
    end
    T.equal(arrivees,1,'une inscription après reprise '..moment)
    T.equal(departs,1,'un départ après reprise '..moment)
end
for _,suspendre in ipairs({true,false}) do
    local r,db=serveur()
    r:emit('gf:modeJoined',13,'redzone')
    r:emit('gf:matchStarted',{mode='redzone',joueurs={joueur(13)}})
    r:advance(0)
    local P=r.env.GfParticipants
    local visite=P.capturer(13)
    db.absents[13]=true
    r:emit('gf:modeKill',{mode='redzone',victim=P.confirmer(13,visite)})
    r.env.GetPlayerIdentifiers=function() return {'fivem:9331'} end
    r:emit('gf:modeKill',{mode='redzone',victim=P.confirmer(13,visite)})
    db.absents[13]=nil
    r.env.GetPlayerIdentifiers=function(i) return {'fivem:'..(803000+i)} end
    r:emit('gf:modeJoined',14,'redzone')
    db.absents[14]=suspendre
    r:emit('gf:matchEnded',{mode='redzone',participants={joueur(13),joueur(14)}})
    r:emit('gf:matchResults',{mode='redzone',rows={}})
    r:advance(0)
    r:tour()
    local morts,arrivees={},{}
    for _,l in ipairs(db.lignes) do
        if l.type=='kill' then morts[#morts+1]=l.donnees.victime end
        if l.type=='arrivee' then arrivees[#arrivees+1]=l end
    end
    T.equal((morts[1] or {}).id,'fivem:803013','participation confirmée avant la panne')
    T.equal(morts[2],false,'aucune attribution si le compte a changé pendant la panne')
    T.equal(#arrivees,2,'deux arrivées au total')
    T.equal(arrivees[2] and arrivees[2].match_id,db.lignes[1].match_id,'entrée le même tick que la fin')
end

-- Le registre peut fermer la session avant le gestionnaire de déconnexion.
-- L'équipe et le monde au coup d'envoi priment sur ceux de l'inscription.
for _,mode in ipairs({'domination','attack'}) do
    local r,db=serveur()
    db.mondes[1],db.modes[1],db.equipes[1]=bucket,mode,'A'
    r:emit('gf:modeJoined',1,mode)
    local equipe=mode=='attack' and 'B' or 2
    if mode=='attack' then
        r:advance(0)
        r:emit('gf_attack:radioTeam',1,equipe,bucket)
    end
    db.equipes[1]=equipe
    r:emit('gf:matchStarted',{mode=mode,instance=bucket,joueurs={joueur(1,equipe)}})
    db.absents[1]=true
    r:emit('playerDropped')
    r:tour()
    local ouverture,sortie
    for _,l in ipairs(db.lignes) do
        if l.type=='depart' then sortie=l end
        if l.type=='debut_match' then ouverture=l end
    end
    T.equal(sortie and sortie.match_id,ouverture.match_id,'départ du monde initial '..mode)
    T.equal(sortie and sortie.donnees.equipe,equipe,'équipe du début de partie '..mode)
end

-- Après un redémarrage isolé le mode connaît toujours ses joueurs.
-- Une rotation sans nouvelle entrée doit aussi reconstruire leurs présences.
for _,imbrique in ipairs({true,false}) do
    local avant,db=serveur()
    for i=1,2 do avant:emit('gf:modeJoined',i,'redzone') end
    avant:emit('gf:matchStarted',{mode='redzone',joueurs={joueur(1),joueur(2)}})
    avant:arreter()
    local apres=serveur(db)
    apres:emit('gf:matchStarted',{mode='redzone',joueurs={joueur(1),joueur(2)}})
    if imbrique then apres:emit('gf:modeJoined',1,'redzone') end
    apres:advance(0)
    db.absents[1]=true
    apres:emit('gf:modeLeft',1,'redzone')
    apres:emit('gf:matchEnded',{mode='redzone',participants={joueur(2)}})
    apres:emit('gf:matchResults',{mode='redzone',rows={{name='J2',kills=0,deaths=0}}})
    apres:tour()
    local dernier,depart,arrivees=nil,nil,0
    for _,l in ipairs(db.lignes) do
        if l.type=='debut_match' then dernier=l.match_id arrivees=0 end
        if l.type=='depart' then depart=l end
        if l.type=='arrivee' then arrivees=arrivees+1 end
    end
    T.equal(arrivees,0,'aucune entrée supplémentaire à la rotation')
    T.equal(depart and depart.match_id,dernier,'départ après rotation')
    T.equal(depart and depart.donnees.joueur.id,'fivem:803001','visite reconstituée')
end

do
    local r,db=serveur()
    db.uid[1],db.uid[2]=6001,6002
    r:emit('gf:modeKill',{mode='attack',victim=joueur(2,'B'),killer=joueur(1,'A')})
    r:emit('gf:matchEnded',{mode='attack',participants={joueur(1),joueur(2)}})
    r:tour()
    local mort,fin=db.lignes[1].donnees,db.lignes[2].donnees
    T.equal((mort.victime or {}).id,'fivem:803002','la victime inscrite')
    T.equal((mort.tueur or {}).id,'fivem:803001','le tireur inscrit')
    T.equal(mort.equipe_tueur,'A','équipe au moment du tir')
    T.equal(fin.participants[1].joueur.id,'fivem:803001','compte au moment de la clôture')
    T.check(not J.encode(db.lignes):find('visite%-'),'aucun jeton dans le journal')
end
-- La copie envoyée par le mode ne transporte pas la marque privée de
-- réattribution. Le registre redémarre avant le départ de l'ancien occupant.
for _,cas in ipairs({'rotation', 'rotation sans arrêt', 'inscription ordinaire', 'session en retard'}) do
    local r,db=serveur()
    db.mondes[1],db.modes[1],db.equipes[1]=bucket,'attack','B'
    db.reaffectee=cas~='inscription ordinaire'
    r:emit('gf:modeJoined',1,'attack')
    r:advance(1)
    if db.reaffectee then
        r:arreter()
        r=serveur(db)
    end
    local p=joueur(1,'B')
    r:emit('gf:matchStarted',{mode='attack',instance=bucket,joueurs={p}})
    if cas~='rotation sans arrêt' then r:emit('onResourceStop','gf_db') end
    db.absents[1]=true
    r:emit('playerDropped')
    r:tour()
    local function departs()
        local lignes={}
        for _,l in ipairs(db.lignes) do
            if l.type=='depart' then lignes[#lignes+1]=l.donnees end
        end
        return lignes
    end
    T.equal(#departs(),0,'pas de fausse sortie avant confirmation, '..cas)
    db.absents[1],db.jeton[1]=false,'reprise'
    r:emit('gf_db:sessionRouverte',1,p.compte,'reprise')
    db.absents[1],db.mondes[1],db.equipes[1]=cas~='session en retard',999,'A'
    r:emit('playerDropped')
    r.env.GetPlayerName=function() return nil end
    r:tour()
    r:emit('gf:modeLeft',1,'attack')
    r:tour()
    T.deepEqual(departs(),{{joueur={id=p.compte,uid=p.uid,nom=p.nom},instance=bucket,equipe='B',forced=false}},
        'une seule sortie effective dans le bon monde, '..cas)
    T.deepEqual(p,joueur(1,'B'),'aucune propriété de transport ajoutée, '..cas)
end

-- Une entrée pendant la reprise ne doit pas écraser le dernier suivi
-- confirmé. Le rappel peut concerner un autre passage sur la même route.
for _,cas in ipairs({'même visite','autre mode','autre compte'}) do
    local r,db=serveur()
    db.mondes[1],db.modes[1],db.equipes[1]=bucket,'attack','B'
    db.reaffectee=true
    r:emit('gf:matchStarted',{mode='attack',instance=bucket,joueurs={joueur(1,'B')}})
    r:emit('onResourceStop','gf_db')
    db.absents[1]=true
    r:emit('playerDropped')
    if cas=='autre compte' then
        db.uid[1]=4555
        r.env.GetPlayerIdentifiers=function() return {'fivem:804555'} end
    end
    if cas~='même visite' then db.modes[1],db.mondes[1],db.equipes[1]='redzone',2,nil end
    r:emit('gf:modeJoined',1,db.modes[1])
    r:advance(1)
    db.absents[1]=false
    r:emit('gf_db:sessionRouverte',1,r.env.exports.gf_db:Session(1))
    r:emit('gf:modeLeft',1,db.modes[1])
    r:tour()
    local lignes={}
    for _,l in ipairs(db.lignes) do
        if l.type=='depart' or l.type=='arrivee' then
            lignes[#lignes+1]={l.type,l.mode,l.donnees.joueur.uid,l.donnees.instance,l.donnees.equipe}
        end
    end
    local attendues={{'depart','attack',3001,bucket,'B'}}
    if cas~='même visite' then
        attendues[2]={'arrivee','redzone',db.uid[1] or 3001}
        attendues[3]={'depart','redzone',db.uid[1] or 3001}
    end
    T.deepEqual(lignes,attendues,'aucun passage perdu ou doublé, '..cas)
end

-- Le même numéro a été remis à une autre connexion avant la sortie
-- moteur. Le journal reste lié à la dernière inscription confirmée.
for _, suite in ipairs({'stable','vrai départ','troisième visite','réouverture'}) do
    local r,db=serveur()
    db.modes[1],db.mondes[1],db.equipes[1]='attack',bucket,'B'
    db.reaffectee=true
    db.uid[1]=4121
    r:emit('gf:modeJoined',1,'attack')
    r:advance(1)
    r:emit('playerDropped')
    if suite=='vrai départ' then db.absents[1]=true end
    if suite=='troisième visite' then
        db.uid[1]=5890
        r:emit('gf:modeJoined',1,'attack')
    elseif suite=='réouverture' then
        db.jeton[1]='suite'
        r:emit('gf_db:sessionRouverte',1,'fivem:804121','suite')
    end
    r:tour()
    local function departs()
        local liste={}
        for _,l in ipairs(db.lignes) do
            if l.type=='depart' then liste[#liste+1]=l.donnees.joueur.uid end
        end
        return liste
    end
    local parti=suite=='vrai départ' or suite=='troisième visite'
    T.deepEqual(departs(),parti and {4121} or {},'aucune fausse sortie, '..suite)
    r:emit('gf:modeLeft',1,'attack')
    r:tour()
    T.deepEqual(departs(),suite=='troisième visite' and {4121,5890} or {4121},'départs uniques, '..suite)
end

-- Pendant l'ouverture du registre, le moteur peut encore montrer le
-- titulaire de la place sans pouvoir l'inscrire. Ne rattacher l'entrée
-- en attente qu'après confirmation de ce même compte.
for _,suite in ipairs({'autre compte','même compte','départ tardif','départ réel','Cfx résiduel','sans Cfx'}) do
    local r,db=serveur()
    db.absents[1]=true
    if suite=='sans Cfx' then r.env.GetPlayerIdentifiers=function() return {} end end
    r:emit('gf:modeJoined',1,'redzone')
    if suite=='départ tardif' or suite=='départ réel' or suite=='Cfx résiduel' then
        r:emit('playerDropped')
        if suite=='départ réel' then r.env.GetPlayerIdentifiers=function() return {} end end
        if suite=='Cfx résiduel' then r.env.GetPlayerName=function() return nil end end
        r:advance(1)
        r.env.GetPlayerName=function() return 'J1' end
    end
    db.absents[1]=false
    if suite=='autre compte' then db.uid[1]=6783 end
    local _,_,uid=r.env.exports.gf_db:Session(1)
    r:emit('gf_db:sessionRouverte',1,'fivem:'..(800000+uid),'visite-'..uid)
    r:emit('gf:modeLeft',1,'redzone')
    r:tour()
    local attendue=suite=='même compte' or suite=='départ tardif'
    T.equal(#db.lignes,attendue and 2 or 0,'entrée et sortie associées, '..suite)
end

T.finish('Participations au journal')
