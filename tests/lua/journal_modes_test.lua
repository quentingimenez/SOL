local T=dofile('tests/lua/lib/assert.lua')
local J=dofile('tests/lua/lib/json.lua')
local serveur=dofile('tests/lua/lib/serveur_journal.lua')
local s,d=serveur()

local a,b=600001,600002
local mode='domination'
local function emettre(nom, instance, data)
    data.mode,data.instance,data.forced=mode,instance,instance==b
    s:emit('gf:'..nom,data)
end

local function participant(id, gagne)
    local p=assert(s.env.GfParticipants.capturer(id))
    p.equipe,p.won=d.equipes[id],gagne
    return p
end
local function commencer(monde,premier)
    local joueurs={}
    for id=premier,premier+1 do
        d.mondes[id],d.equipes[id],d.modes[id]=monde,id-premier+1,mode
        s:emit('gf:modeJoined',id,mode)
        joueurs[#joueurs+1]=participant(id)
    end
    emettre('matchStarted',monde,{map='Nuketown',joueurs=joueurs})
end

commencer(a,1)
commencer(b,3)
s:advance(0)
s:emit('gf:hit',{sender=3,victim=4,accepted=true,damage=20,weapon=42})
emettre('modeKill',a,{victim=participant(2),killer=participant(1)})
emettre('modeKill',b,{victim=participant(4),killer=participant(3)})
emettre('matchAborted',b,{raison='interruption'})
s:emit('gf:hit',{sender=3,victim=4,accepted=false})
emettre('matchEnded',a,{score={202,201},winner=1,participants={participant(1,true),participant(2,false)}})
emettre('matchResults',a,{rows={{name='J1',team=1,kills=1,deaths=0},{name='J2',team=2,kills=0,deaths=1}}})
s:tour()

local function trouver(typeLigne,num)
    local liste={}
    for _,l in ipairs(d.lignes) do
        if l.type==typeLigne then liste[#liste+1]=l end
    end
    return liste[num or 1] or {donnees={}}
end
local id1,id2=trouver('debut_match').match_id,trouver('debut_match',2).match_id
T.check(id1 and id2 and id1~=id2,'deux identifiants de partie')
T.equal(trouver('kill').match_id,id1,'mort en première partie')
T.equal(trouver('kill',2).match_id,id2,'mort en deuxième partie')
T.equal(trouver('touche').match_id,id2,'touche dans le monde du tireur')
T.equal(trouver('touche',2).match_id,nil,'ancien identifiant libéré')
T.equal(trouver('abandon').match_id,id2,'seule la deuxième partie a été annulée')
T.equal(trouver('resultats').match_id,id1,'classement du bon monde')
T.equal(trouver('fin_match').donnees.winner,1,'vainqueur du bon monde')
T.equal(trouver('fin_match').donnees.score[1],202,'score au-delà de la cible')
local fiche = trouver('kill').donnees.victime or {}
T.equal(fiche.id,'fivem:803002','identité du registre serveur')
T.equal(fiche.uid,3002,'UID public')
for _,l in ipairs(d.lignes) do
    if l.match_id then
        local essai=l.match_id==id2
        T.equal(l.donnees.instance,essai and b or a,'monde de '..l.type)
        T.equal(l.donnees.forced,essai,'essai de '..l.type)
    end
    local brut=J.encode(l)
    T.check(not brut:find('"src"') and not brut:find('license:') and not brut:find('visite%-'),
        'aucune adresse ni licence ni jeton dans '..l.type)
    if arg[1]=='--export' then print(J.encode(l)) end
end

-- Le propriétaire de la route change entre le départ et le rappel différé.
s:emit('gf:modeJoined',7,'redzone')
d.absents[7]=true
s:emit('gf:modeLeft',7,'redzone')
d.absents[7],d.uid[7],d.mondes[7],d.pseudos[7]=nil,8800,a,'Remplaçant'
s:emit('gf:modeJoined',7,'attack')
s:advance(0)
s:tour()
T.equal((trouver('depart').donnees.joueur or {}).id,'fivem:803007','départ même après fermeture du registre')
T.equal((trouver('arrivee',5).donnees.joueur or {}).id,'fivem:808800','seule la nouvelle arrivée est émise')
T.equal(trouver('arrivee',6).mode,nil,'aucune attribution de la nouvelle équipe à un ancien joueur')

-- Le mode peut continuer après un redémarrage du journal seul.
-- L'ancien suivi doit être clos par un abandon unique et explicite.
emettre('matchStarted',a,{map='Nuketown',joueurs={}})
emettre('matchStarted',b,{map='Nuketown',joueurs={}})
s:tour()
s:arreter()
local suite=serveur(d)
suite:tour()
suite:arreter()
for i=1,2 do
    local debut=trouver('debut_match',i+2)
    local total=0
    for _,l in ipairs(d.lignes) do
        if l.type=='abandon' and l.match_id==debut.match_id then
            total=total+1
            T.equal(l.donnees.instance,debut.donnees.instance,'abandon dans le bon monde')
            T.equal(l.donnees.raison,'arrêt du journal','abandon explicitement technique')
        end
    end
    T.equal(total,1,'une issue à la clôture du suivi '..i)
end

if arg[1]~='--export' then T.finish('Journal des modes') end
