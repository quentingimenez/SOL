-- Réservations sans client. Le moteur et les autres ressources peuvent
-- changer d'état entre deux exports d'une même demande.
local F = dofile('tests/lua/lib/fivem.lua')
local T = dofile('tests/lua/lib/assert.lua')
local base = 'server-data/resources/[sol]/gf_attack/'
local function rien() end
local function ouvrir()
    local s = { uid = {[7]=31,[31]=7}, jetons = {}, modes = {}, mondes = {}, absents = {}, commandes = {} }
    s.apparitions,s.avis,s.gels,s.protections,s.repliques={},{},{},{},{}
    local function session(_, src)
        if s.indisponible then error('registre indisponible') end
        if s.arret or s.absents[src] or src == 0 then return end
        local uid = s.uid[src] or (src + 100)
        return 'fivem:'..(800000+uid),s.jetons[src] or 'visite',uid,true
    end
    local sb
    local db = {
        Session=session,
        MemeSession=function(_,src,compte,jeton)
            local id,cle=session(nil,src)
            return compte==id and jeton==cle
        end,
        Route=function(_,uid)
            if s.sansRoute then error('annuaire absent') end
            for route,id in pairs(s.uid) do if id==uid then return route end end
        end,
    }
    local core = setmetatable({
        GetMode=function(_,src)
            if s.mode then s.mode(src) end
            return s.modes[src] or 'lobby'
        end,
        SetMode=function(_,src,mode)
            sb:emit('gf:modeLeft',src,s.modes[src] or 'lobby')
            s.modes[src]=mode
            sb:emit('gf:modeJoined',src,mode)
        end,
        Peut=function() if s.pendantDroit then s.pendantDroit() end return true end,
        GetSelectionSettings=function() return {count=2,armour=100} end,
        ResolveSelection=function(_,_,ids) return ids or {} end,
        BuildWeaponList=function(_,ids) return ids end,
        Notify=function(_,src,msg) s.avis[src]=msg end,
        Freeze=function(_,src,gel) s.gels[src]=gel end,
        SetProtected=function(_,src,actif) s.protections[src]=actif end,
        Spawn=function(_,src,opts)
            s.apparitions[src]=opts
            sb:emit('gf:spawned',src)
        end,
    },{__index=function() return rien end})
    sb=F.sandbox({
        resource='gf_attack',
        exports={gf_db=db,gf_core=core,
            gf_lobby={ForceLaunchQueue=function(_,_,uid,cle)
                s.demande,s.chef=cle,uid
                if s.pendantFile then s.pendantFile() end
                return s.effectif or 0
            end},
            gf_maps={GetActiveMaps=function() if s.carte then s.carte() end return {} end},
        },
        globals={
            GetResourceState=function(nom) return (nom=='gf_db' and s.etatDb) or 'started' end,
            RegisterCommand=function(nom,fn) s.commandes[nom]=fn end,
            vector3=function(x,y,z) return {x=x,y=y,z=z} end,
            GetPlayerName=tostring,GetPlayerPed=function() return 0 end,
            SetPlayerRoutingBucket=function(src,bucket) s.mondes[src]=bucket end,
            SetRoutingBucketPopulationEnabled=rien,Wait=coroutine.yield,GetAllVehicles=function() return {} end,
        },
    })
    for _,f in ipairs({'config','config_serveur','chrono','rules','../gf_db/participants','bilan','visites',
        'livraisons','server'}) do sb:load(base..f..'.lua') end
    s.V=sb.env.GfAttackVisites
    sb.env.Player=function(src)
        return {state={set=function(_,nom,valeur,replique)
            if nom=='gf_alive' then s.repliques[src]={valeur,replique} end
        end}}
    end
    function s.dernier(src,nom)
        for i=#sb.sent,1,-1 do
            local e=sb.sent[i]
            if e.nom==nom and e.cible==src then return e.args[1] end
        end
    end
    function s.annonce(src) return s.dernier(src,'gf_ui:announce') or {} end
    s.api=sb.provided
    s.tick=coroutine.wrap(sb.threads[1])
    s.tick()
    function s.reserver(groupes,force) return s.api.PrepareMatch(groupes,'secours_1',force) end
    function s.entrer(src) core:SetMode(src,'attack') end
    function s.partir(src) core:SetMode(src,'lobby') end
    function s.rouvrir(src)
        s.jetons[src]='reprise'
        sb:emit('gf_db:sessionRouverte',src,session(nil,src))
    end
    return s,sb
end

do
    local s=ouvrir()
    s.uid[23]=4294967295
    T.check(s.reserver({{7,31},{23}},true),'trois joueurs, groupe de deux')
    local p=s.V.contact(7)
    local partie=p.partie
    T.equal(partie.reservations[31],p,'place de l’UID 31')
    T.equal(partie.reservations[7].route,31,'adresse de l’UID 7')
    T.equal(partie.reservations[4294967295].route,23,'dernier UID admis')
    T.equal(partie.reservations[23],nil,'aucune réservation par adresse')
    T.check(not s.V.active(p),'une réservation ne peut pas agir')
    for _,src in ipairs({7,31,23}) do s.entrer(src) end
    s.tick()
    T.equal(partie.etat.stats[31].nom,'7','fiche du premier titulaire')
    T.equal(partie.etat.stats[7].nom,'31','fiche du deuxième titulaire')
    T.equal(partie.etat.stats[23],nil,'aucune donnée par adresse')
    T.equal(partie.etat.equipes[7],partie.etat.equipes[31],'escouade intacte')
    T.check(partie.etat.equipes[4294967295]~=partie.etat.equipes[31],'opposant distinct')
    T.check(s.V.active(p),'la place entrée peut agir')
    T.equal(s.reserver({{7}},true),false,'une place occupée ne se remplace pas')
    s.rouvrir(7)
    T.equal(p.visite.jeton,'reprise','réouverture sur la fiche entrée')
    T.equal(partie.etat.stats[31].place,p,'même participation')
    s.commandes.setteam(31,{'31',partie.etat.equipes[4294967295]})
    T.equal(partie.etat.equipes[31],partie.etat.equipes[4294967295],'commande par UID')
    T.check(partie.etat.equipes[7]~=partie.etat.equipes[31],'aucun effet sur l’homonyme de transport')
end

for _,etape in ipairs({'carte','mode'}) do
    local s=ouvrir()
    s[etape]=function() s.jetons[7]='suivant' end
    T.equal(s.reserver({{7},{31}},true),false,'changement pendant la lecture de '..etape)
    T.equal(s.V.contact(31),nil,'aucun résidu après changement de '..etape)
end

do
    local s,sb=ouvrir()
    assert(s.reserver({{7}},true))
    local p=s.V.contact(7)
    s.absents[7],s.uid[12]=true,31
    T.equal(s.reserver({{12},{31}},true),false,'ancienne adresse invérifiable')
    T.equal(s.V.contact(7),p,'place incertaine intacte')
    T.equal(s.V.contact(31),nil,'le reste du groupe reste libre')
    s.absents[7],s.uid[7]=nil,22
    T.check(s.reserver({{12},{31}},true),'titulaire de retour sur une autre adresse')
    T.check(not s.V.active(p),'ancienne place caduque')
    s.entrer(7)
    T.equal(s.modes[7],'lobby','ancien transfert refusé')
    s.entrer(12)
    sb:advance(5000)
    s.tick()
    T.equal(s.V.contact(12).partie.etat.phase,'select','le dernier entré peut partir après expiration')
    s.entrer(31)
    T.equal(s.modes[31],'lobby','un retardataire ne déborde pas vers le monde principal')
    T.check(s.reserver({{31}},true),'nouvelle demande validée')
end

do
    local s=ouvrir()
    assert(s.reserver({{7}},true))
    local p=s.V.contact(7)
    s.jetons[7]='autre'
    assert(s.reserver({{31}},true))
    T.equal(s.reserver({{7},{31}},true),false,'un autre groupe possède la dernière place demandée')
    T.equal(s.V.contact(7),p,'aucun remplacement partiel')
    T.check(s.reserver({{7}},true),'nouvelle demande isolée')
    s.entrer(7)
    T.equal(s.V.contact(7).visite.jeton,'autre','nouvelle promesse consommée')
end

do
    local s,sb=ouvrir()
    local groupes={}
    for i=1,30 do groupes[i]={i} end
    T.equal(s.api.RegisterSquads(groupes,false),true,'capacité exacte')
    T.equal(s.api.CanJoin(),false,'aucune entrée libre devant trente réservations')
    s.entrer(31)
    T.equal(s.modes[31],'lobby','une entrée directe ne vole aucune des trente places')
    if s.modes[31]=='attack' then s.partir(31) end
    T.equal(s.api.RegisterSquads({{31}},false),false,'compter les places réservées')
    s.entrer(7)
    T.equal(s.api.RegisterSquads({{31}},false),false,'compter les places occupées et réservées')
    sb:advance(5000)
    T.equal(s.api.RegisterSquads({{31}},false),true,'les réservations échues ne bloquent plus')
    s.entrer(31)
    s.tick()
    T.equal(s.V.contact(7).partie,s.V.contact(31).partie,'même partie principale')
end

do
    local s,sb=ouvrir()
    s.effectif=2
    assert(s.api.StartTestRound(31))
    T.equal(s.chef,31,'UID administrateur dans la file')
    local cle=s.demande
    T.equal(s.api.RegisterSquads({{7},{31}},true,'inconnue'),false,'autre demande')
    assert(s.api.RegisterSquads({{7},{31}},true,cle))
    s.entrer(7)
    s.rouvrir(7)
    s.rouvrir(31)
    s.entrer(31)
    sb:advance(2500)
    T.equal(s.modes[31],'lobby','la réservation n’est pas renouvelée')
    local partie=s.V.contact(7).partie
    T.equal(partie.etat.essai,true,'le joueur déjà arrivé lance bien son essai')
    T.equal(partie.etat.stats[7],nil,'aucune inscription de l’ancien jeton')
    T.equal(partie.lancement,nil,'demande consommée')
end

do
    local s,sb=ouvrir()
    assert(s.reserver({{7}},true))
    s.arret=true
    s.entrer(7)
    s.modes[7]='attack'
    s.arret=nil
    s.rouvrir(7)
    T.equal(s.modes[7],'lobby','rapatriement du transfert interrompu')
    T.equal(s.V.contact(7),nil,'aucune place après rapatriement')
    assert(s.reserver({{7}},true))
    s.entrer(7)
    sb:emit('onResourceStop','gf_core')
    T.equal(s.V.contact(7),nil,'libération lors de l’arrêt')
end

do
    local s=ouvrir()
    s.pendantFile=function() s.jetons[7]='autre' end
    s.api.StartTestRound(31)
    T.equal(s.modes[7],nil,'un résultat tardif de la file ne fait pas entrer le remplaçant')
end

do
    local s=ouvrir()
    s.carte=function() s.modes[7]='redzone' end
    T.equal(s.reserver({{7},{31}},true),false,'autre mode pendant la lecture de la carte')
    T.equal(s.V.contact(31),nil,'le coéquipier est resté libre')
    T.equal(s.api.PrepareMatch({{31}},'inconnue',true),false,'refus d’une autre carte')
    T.equal(s.api.PrepareMatch({{31}},nil,true),false,'refus sans carte')
end

for _,entree in ipairs({true,false}) do
    local s,sb=ouvrir()
    assert(s.reserver({{7},{31}},true))
    if entree then s.entrer(7) end
    s.commandes.endmatch(7,{})
    s.entrer(31)
    sb:advance(5000)
    s.tick()
    T.equal(s.modes[31],'lobby','aucun transfert après la clôture, entrée '..tostring(entree))
    T.equal(s.V.contact(31),nil,'fermeture de la place initiale')
end

do
    local s,sb=ouvrir()
    s.effectif=2
    assert(s.api.StartTestRound(31))
    assert(s.api.RegisterSquads({{7},{31}},true,s.demande))
    s.entrer(7)
    s.absents[7]=true
    sb:advance(2500)
    local partie=s.V.contact(7).partie
    T.equal(partie.etat.phase,'waiting','attendre le registre avant toute sélection')
    T.check(partie.lancement,'conserver la demande')
    s.absents[7]=nil
    s.rouvrir(7)
    s.tick()
    T.equal(partie.etat.phase,'select','lancement de la place effectivement arrivée')
    s.entrer(31)
    T.equal(s.modes[31],'lobby','aucun second transfert hors du délai de la commande')
end

-- Une autre demande peut avoir pris de l'avance pendant la première.
for _,action in ipairs({'fin','lancement','réservation'}) do
    local s=ouvrir()
    local force=action=='réservation'
    s.effectif=2
    if force then assert(s.api.StartTestRound(31)) end
    s.mode=function()
        s.mode=nil
        if action=='fin' then s.commandes.endmatch(0,{})
        elseif action=='lancement' then assert(s.api.StartTestRound(31))
        else assert(s.api.RegisterSquads({{8}},true,s.demande)) end
    end
    T.equal(s.api.RegisterSquads({{7},{31}},force,s.demande),false,'retour après '..action)
    T.equal(s.V.contact(7),nil,'aucune place après '..action)
end

do
    local s,sb=ouvrir()
    s.entrer(7)
    local p=s.V.contact(7)
    sb:emit('gf:modeJoined',7,'attack')
    T.equal(s.V.contact(7),p,'le rappel d’entrée ne remplace pas une place valide')
    s.absents[7]=true
    sb:emit('gf:modeJoined',7,'attack')
    T.equal(s.V.contact(7),p,'la visite incertaine garde sa place')
    s.absents[7]=nil
    s.uid[7]=300
    sb:emit('gf:modeJoined',7,'attack')
    T.equal((s.V.contact(7) or {}).visite and s.V.contact(7).visite.uid,300,'nouveau titulaire en entrée directe')
    s.uid[31]=300
    s.entrer(31)
    T.equal(s.modes[31],'lobby','deuxième route du même UID')
end

do
    local s,sb=ouvrir()
    assert(s.reserver({{7}},true))
    s.entrer(7)
    s.uid[7]=4000
    sb:emit('gf:modeJoined',7,'attack')
    T.equal(s.modes[7],'lobby','le nouveau titulaire ne prend pas une place publique')
    T.equal(s.V.contact(7),nil,'place révoquée après le remplacement')
end

do
    local s,sb=ouvrir()
    s.entrer(7)
    local v=s.V.contact(7).visite
    T.equal(s.V.presente(7,nil),false,'pas de visite vide')
    s.etatDb='stopped'
    T.equal(s.V.presente(7,v),false,'aucune action avec un registre arrêté')
    s.etatDb=nil
    s.jetons[7]='après'
    s.absents[7]=true
    sb:emit('gf_db:sessionRouverte',7,v.compte,'après')
    s.absents[7]=nil
    sb:emit('gf_db:sessionRouverte',7,v.compte,'autre')
    sb:emit('gf_db:sessionRouverte',7,'fivem:999','après')
    s.uid[7]=15
    s.rouvrir(7)
    T.equal(s.V.contact(7).visite,v,'aucun renouvellement croisé')
end

-- Les effets visibles correspondent au camp et à la phase de cette place.
do
    local s,sb=ouvrir()
    local config=sb.env.Config
    local routes={7,31,9,10}
    s.uid[9],s.uid[10]=109,110
    for _,src in ipairs(routes) do
        s.entrer(src)
        T.check((s.avis[src] or ''):find('Tu rejoins',1,true),'annonce à l’entrée')
        T.equal((s.apparitions[src] or {}).protected,true,'attente protégée')
        T.equal(s.repliques[src][1],false,'en attente')
        T.equal(s.repliques[src][2],true,'état public')
    end
    local partie=s.V.contact(7).partie
    local etat=partie.etat
    for _,src in ipairs(routes) do s.commandes.setteam(0,{tostring(s.V.contact(src).visite.uid),'A'}) end
    s.avis={}
    assert(s.api.StartTestRound(31))
    local attaque,defense={},{}
    for _,src in ipairs(routes) do
        local p=s.V.contact(src)
        local camp=etat.equipes[p.visite.uid]
        local attaquant=camp==etat.attaquants
        local equipe=attaquant and attaque or defense
        equipe[#equipe+1]=src
        if camp=='B' then
            T.check((s.avis[src] or ''):find('Équilibrage',1,true),'nouveau camp annoncé')
        else
            T.equal(s.avis[src],nil,'aucun faux changement de camp')
        end
        local annonce,apparition=s.annonce(src),s.apparitions[src]
        T.equal(annonce.title,'Manche 1','ouverture de la manche')
        T.check(annonce.subtitle:find(attaquant and 'Tu ATTAQUES' or 'Tu DÉFENDS',1,true),'annonce du rôle')
        T.equal(apparition.vehicle,attaquant and config.Vehicle or nil,'véhicule du bon camp')
        T.equal(apparition.freeze,true,'gel du choix')
        T.equal(apparition.protected,true,'choix protégé')
        T.equal(s.repliques[src][1],true,'vivant en sélection')
    end
    T.equal(#attaque,2,'deux attaquants')
    T.equal(#defense,2,'deux défenseurs')
    local a,b=attaque[1],defense[1]
    s.V.livraisons.choix(s.V.contact(a),{'special','appistol'})
    sb:advance(config.SelectTime*1000)
    s.tick()
    for _,src in ipairs(routes) do
        local uid=s.V.contact(src).visite.uid
        local role=etat.equipes[uid]==etat.attaquants and 'prépare ton attaque' or 'te placer dans la zone'
        T.equal(s.gels[src],false,'mouvement permis en placement')
        T.equal(s.annonce(src).title,'Placement','phase de placement')
        T.check((s.annonce(src).subtitle or ''):find(role,1,true),'instruction du camp')
    end
    sb:emit('gf:playerKilled',a,nil,nil,'attack')
    sb:advance(2000)
    T.equal(s.apparitions[a].vehicle,config.Vehicle,'retour en voiture durant le placement')
    T.equal(s.apparitions[a].protected,true,'retour protégé en placement')
    T.equal(table.concat(s.apparitions[a].weapons or {},','),'special,appistol','armes au retour en placement')
    T.equal(s.repliques[a][1],true,'retour en vie déclaré')
    sb:advance(config.PlacementTime*1000-2000)
    s.tick()
    for _,src in ipairs(routes) do
        T.equal(s.protections[src],false,'combat sans protection')
        T.equal(s.annonce(src).title,'GO !','annonce du combat')
    end
    local centre=s.dernier(a,'gf_attack:zone').center
    sb.env.GetPlayerPed=function(src) return src==a and a or 0 end
    sb.env.GetEntityCoords=function() return centre end
    sb:advance(1000)
    s.tick()
    T.equal(etat.chronoEnPause,true,'présence réelle de l’attaquant')
    sb:emit('gf:playerKilled',a,b,nil,'attack')
    T.equal(s.annonce(a).title,'Éliminé','annonce à la victime')
    T.equal(s.repliques[a][1],false,'transition du mort')
    sb:advance(1000)
    s.tick()
    T.equal(etat.chronoEnPause,false,'aucune présence du mort')
    sb:advance(2000)
    T.equal(s.apparitions[a].spectator,true,'spectateur après le délai')
    T.equal(s.apparitions[a].keepVehicle,true,'la voiture reste dans la partie')
    T.equal(s.dernier(a,'gf_attack:spectate'),true,'point de vue spectateur')
    s.entrer(13)
    T.equal(s.annonce(13).title,'Manche en cours','arrivée en combat')
    T.equal(s.repliques[13][1],false,'le spectateur n’entre pas en combat')
    s.partir(13)
    T.equal(s.repliques[13][1],nil,'état effacé')
    T.equal(s.repliques[13][2],true,'effacement public')
    sb:emit('gf:playerKilled',attaque[2],b,nil,'attack')
    T.equal(etat.phase,'ended','fin de manche')
    T.equal(s.annonce(a).title,'MANCHE PERDUE','perdants')
    T.equal(s.annonce(b).title,'MANCHE GAGNÉE','gagnants')
    for _,src in ipairs(routes) do T.equal(s.protections[src],true,'fin protégée') end
    s.commandes.endmatch(0,{})
    for _,src in ipairs(routes) do
        T.equal(s.repliques[src][1],false,'retour à l’attente')
        T.equal(etat.vivants[s.V.contact(src).visite.uid],false,'état serveur de fin')
    end
end

do
    local s,sb=ouvrir()
    s.entrer(7)
    local p=s.V.contact(7)
    local etat=p.partie.etat
    local camp=etat.equipes[31]
    s.pendantDroit=function()
        s.partir(7)
        s.entrer(7)
        s.pendantDroit=nil
        s.commandes.setteam(0,{'31',camp})
    end
    s.commandes.setteam(31,{'31',camp=='A' and 'B' or 'A'})
    T.check(p~=s.V.contact(7),'nouvelle participation durant la permission')
    T.equal(etat.equipes[31],camp,'nouvelle équipe préservée')
    T.equal(s.avis[31],nil,'aucun retour sur la demande annulée')
    s.pendantDroit=function()
        s.pendantDroit=nil
        s.commandes.endmatch(0,{})
    end
    s.commandes.setteam(31,{'31',camp=='A' and 'B' or 'A'})
    T.equal(etat.equipes[31],camp,'la fin de partie annule la demande de changement de camp')
    s.indisponible=true
    T.equal(s.api.StartTestRound(31),false,'lecture de session interrompue')
    s.indisponible=nil
    T.equal(s.api.StartTestRound(404),false,'titulaire inconnu')
    s.pendantFile=function() s.commandes.endmatch(0,{}) end
    T.equal(s.api.StartTestRound(31),false,'changement de phase pendant la file')
    s.pendantFile=function() s.jetons[7]='suivant' end
    T.equal(s.api.StartTestRound(31),false,'demandeur remplacé pendant la file')
    sb:advance(2500)
    T.equal(etat.phase,'waiting','pas de lancement après les refus')
end

do
    local s=ouvrir()
    s.carte=function()
        s.carte=nil
        assert(s.reserver({{7}},true))
    end
    T.equal(s.reserver({{31}},true),false,'un autre groupe vient d’obtenir ce monde')
    T.equal(s.V.contact(31),nil,'pas de réservation dans le monde attribué')
    s.entrer(7)
    s.tick()
    T.equal(s.V.contact(7).partie.etat.phase,'select','le premier groupe reste inscrit')
end

do
    local s,sb=ouvrir()
    s.entrer(7)
    local p=s.V.contact(7)
    local etat=p.partie.etat
    s.tick()
    sb.sent={}
    s.tick()
    T.equal(s.dernier(7,'gf_ui:scoreboard'),nil,'aucun nouvel envoi sans changement')
    s.absents[7]=true
    T.equal(s.V.parcourir(etat,rien),true,'détection de la suspension')
    T.equal(s.V.parcourir(etat,rien),false,'suspension inchangée')
    s.absents[7]=nil
    s.repliques[7]=nil
    s.rouvrir(7)
    T.equal((s.repliques[7] or {})[1],false,'attente rétablie à la reprise')
    T.equal((s.repliques[7] or {})[2],true,'état public répliqué à la reprise')
    s.tick()
    T.check(s.dernier(7,'gf_ui:scoreboard'),'tableau rétabli à la reprise')
    local v=p.visite
    s.rouvrir(7)
    T.equal(p.visite,v,'même événement reçu deux fois')
    local n=0
    local function compter() n=n+1 end
    s.V.differer(etat,p,250,compter)
    s.jetons[7]='suivante'
    sb:emit('gf_db:sessionRouverte',7,v.compte,s.jetons[7])
    T.equal(p.visite.jeton,'suivante','réouverture pendant le délai')
    T.equal(n,0,'aucun délai raccourci')
    s.V.differer(etat,p,500,compter)
    sb:advance(250)
    T.equal(n,0,'rappel remplacé')
    sb:advance(250)
    T.equal(n,1,'seul le nouveau rappel est joué')
    s.V.differer(etat,p,500,compter)
    etat.phase='place'
    sb:advance(500)
    T.equal(n,1,'ne pas reporter un rappel d’attente au placement')
    s.V.differer(etat,p,500,compter)
    etat.phase='ended'
    sb:advance(500)
    T.equal(n,1,'ne pas reporter un rappel de placement au bilan')
end

do
    local s,sb=ouvrir()
    s.entrer(7)
    s.entrer(31)
    local a,b=s.V.contact(7),s.V.contact(31)
    local etat=a.partie.etat
    s.absents[7]=true
    local equipe=etat.equipes[7]
    s.commandes.setteam(0,{'7',equipe=='B' and 'A' or 'B'})
    T.equal(etat.equipes[7],equipe,'pas de changement si une présence est incertaine')
    s.absents[7]=nil
    s.commandes.setteam(7,{'7','Z'})
    T.equal(etat.equipes[7],equipe,'camp inconnu')
    T.check((s.avis[7] or ''):find('Utilisation',1,true),'rappel des camps valides')
    local retraits={}
    sb.env.AddEventHandler('gf:participationRetiree',function(d)
        retraits[d.joueur.uid]=d.joueur
    end)
    s.jetons[31]='suivant'
    s.partir(7)
    T.equal(retraits[7],b.visite,'libération du joueur remplacé à la sortie du partenaire')
    T.equal(retraits[31],nil,'pas de deuxième départ du partenaire')
    T.equal(s.V.contact(31),nil,'réattribution établie')
    T.equal(next(etat.equipes),nil,'plus de participant')
end

do
    local s,sb=ouvrir()
    s.entrer(1)
    s.entrer(7)
    local p=s.V.contact(1)
    local etat=p.partie.etat
    sb:emit('gf:loadoutChosen',{11})
    T.equal(p.choix,nil,'aucun choix en attente')
    assert(s.api.StartTestRound(31))
    sb:emit('gf:loadoutChosen',{12})
    T.equal(p.choix[1],12,'choix en sélection')
    local initial=p.objets.bandage
    sb:emit('gf_attack:useItem','bandage')
    T.equal(p.objets.bandage,initial,'pas de soin en sélection')
    sb:advance(10000)
    s.tick()
    sb:emit('gf_attack:useItem','inconnu')
    T.equal(p.utilisation,nil,'objet inexistant')
    p.objets=nil
    sb:emit('gf_attack:useItem','bandage')
    T.equal(p.utilisation,nil,'inventaire vide')
    sb:advance(15000)
    s.tick()
    sb.sent={}
    sb:emit('gf:playerKilled',1,nil,nil,'attack',true)
    T.equal(etat.vivants[101],false,'départ en combat')
    for _,e in ipairs(sb.sent) do
        if e.nom=='gf_ui:announce' then T.check(e.args[1].title~='Éliminé','aucun avis à une victime partie') end
    end
end

do
    local s,sb=ouvrir()
    s.entrer(7)
    local p=s.V.contact(7)
    local etat=p.partie.etat
    s.commandes.setteam(7,{'404','B'})
    T.check((s.avis[7] or ''):find('Utilisation',1,true),'aucune place cible')
    s.sansRoute=true
    local ok,message=s.api.StartTestRound(31)
    T.check(ok==false and message=='Joueur absent.','annuaire sans réponse')
    s.sansRoute=nil
    s.pendantFile=function() s.partir(7) end
    T.equal(s.api.StartTestRound(31),false,'la dernière sortie interrompt la demande')
    T.deepEqual(sb.env.AttackRules.depart(etat,31,0),{},'aucun effet de double sortie')
    s.entrer(7)
    s.V.deconnexion(7)
    s.absents[7]=true
    sb:advance(0)
    T.equal(s.V.contact(7),nil,'le départ confirmé libère la place')
end

T.finish('Places en Attaque')
