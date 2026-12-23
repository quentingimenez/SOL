-- Adresses 1 et 2, UID 2 et 1. Les interrogations du casier et la
-- construction de la liste d'armes peuvent rendre la main au serveur.
local F = dofile('tests/lua/lib/fivem.lua')
local T = dofile('tests/lua/lib/assert.lua')
local function serveur(releve)
    local s = {
        uid = {2,1,3,4}, jetons = {}, modes = {}, equipes = {}, mondes = {},
        listes = {}, apparitions = {}, faits = {}, absents = {},
    }
    local db = {}
    function db:Session(route)
        if s.panne or s.absents[route] then return end
        local uid = s.uid[route]
        if not uid then return end
        local compte = s.comptes and s.comptes[route] or 'fivem:'..(10000+uid)
        return compte, s.jetons[route] or 'visite', uid, true
    end
    function db:MemeSession(route, compte, cle)
        if s.erreur then error('arrêt du registre') end
        local id, jeton = self:Session(route)
        return id and compte == id and jeton == cle
    end
    function db:Route(uid)
        for route, n in pairs(s.uid) do
            if n == uid and self:Session(route) then return route end
        end
    end
    local sb
    local core = {}
    function core:RegisterMode() end
    function core:GetMode(route)
        if s.pendantMode then
            local action=s.pendantMode
            s.pendantMode=nil
            action()
        end
        if s.interrompre == route then
            s.interrompre = nil
            s.jetons[1] = 'suivante'
        end
        return s.modes[route] or 'lobby'
    end
    function core:SetMode(route, mode)
        sb:emit('gf:modeLeft', route, s.modes[route])
        s.modes[route] = mode
    end
    function core:SetTeam(route, equipe) s.equipes[route] = equipe end
    local function attendre(point)
        if s.attente == point then
            s.attente = nil
            coroutine.yield(point)
        end
    end
    function core:ResolveSelection(route)
        local choix = { s.jetons[route] or 'visite' }
        attendre('casier')
        return choix
    end
    function core:BuildWeaponList(ids, route)
        s.listes[#s.listes+1] = route
        attendre('accessoires')
        return ids
    end
    function core:Spawn(route, opts)
        s.apparitions[#s.apparitions+1] = {route, opts.weapons[1]}
    end
    function core:Peut(route,droit)
        assert(route==1 and droit=='maps.editer')
        attendre('droits')
        return s.refus~=true
    end
    function core:UpdateWeapons(_,_,autorise)
        attendre('remise')
        if not autorise or autorise() then s.arme=true end
    end
    sb = F.sandbox({resource='gf_domination', exports={gf_db=db,gf_core=core}, globals={
        print = function() end,
        GetResourceState = function() return s.panne and 'stopped' or 'started' end,
        GetInvokingResource = function() return s.appelant or 'gf_lobby' end,
        GetPlayerName = function(route) if not s.absents[route] then return 'J'..route end end,
        GetPlayerIdentifiers = function(route) return {'fivem:'..(10000+s.uid[route])} end,
        SetRoutingBucketPopulationEnabled = function() end,
        SetPlayerRoutingBucket = function(route, monde) s.mondes[route] = monde end,
        GetPlayerRoutingBucket = function(route) return s.mondes[route] end,
        GetPlayerPed = function(route) return route end, GetEntityHealth = function() return 200 end,
        GetEntityCoords = function() return {x=0,y=0,z=0} end,
    }})
    if releve then sb.files['survey.local']='on' end
    sb.env.Wait = coroutine.yield
    for _, chemin in ipairs({'gf_db/participants','gf_domination/config','gf_domination/rules','gf_domination/server'}) do
        sb:load('server-data/resources/[sol]/'..chemin..'.lua')
    end
    for _, nom in ipairs({'gf:matchStarted','gf:modeKill','gf:participationRetiree','gf:matchAborted'}) do
        sb.env.AddEventHandler(nom, function(fait) s.faits[nom] = fait end)
    end
    local tour = coroutine.wrap(sb.threads[1])
    assert(tour()==250)
    function s.tic(ms) sb:advance(ms) return tour() end
    function s.reserver(groupes, force) return sb.provided.PrepareMatch(groupes,'nuketown',force~=false) end
    function s.entrer(route)
        s.modes[route]='domination'
        sb:emit('gf:modeJoined',route,'domination')
    end
    function s.quitter(route) core:SetMode(route,'lobby') end
    function s.reprendre(route)
        s.panne = false
        s.jetons[route]='renouvelée'
        sb:emit('gf_db:sessionRouverte',route,db:Session(route))
    end
    function s.tuer(victime, tueur) sb:emit('gf:playerKilled',victime,tueur,0,'domination') end
    s.sb, s.api = sb, sb.provided
    return s
end

for nom, groupes in pairs({
    vide={}, groupeVide={{1},{}}, doublon={{1},{1}}, interne={{1,1}}, manque={{1,5}},
    trou={{[1]=1,[3]=2}}, milieu={{1,nil,2,3}}, cle={g={1},{2}}, indice={{[0]=1,2}},
    fraction={{[1.5]=1,2}}, adresse={{'1'}}, decimale={{1.5}}, mauvais={1}, scalaire=1,
}) do
    local s=serveur()
    local ok, accepte=pcall(s.reserver, groupes)
    T.check(ok and accepte==false, 'refus explicite de la composition '..nom)
    T.check(s.reserver({{1},{2}}), 'aucune place prise après '..nom)
end
do
    local s=serveur()
    s.uid[3]=2
    T.check(not s.reserver({{1},{3}}), 'deux adresses pour un seul UID')
    s.uid[3]=3
    s.uid[1.5]=4
    T.check(not s.reserver({{1.5}}),'adresse décimale refusée même si le registre répond')
    s.comptes={'fivem:8','fivem:8'}
    T.check(not s.reserver({{1},{2}}), 'deux UID pour le même compte')
    s.comptes=nil
    T.check(not s.reserver({{1},{2}},false), 'seuil hors lancement forcé')
    s.appelant='autre'
    T.check(not s.reserver({{1},{2}}), 'seul le lobby réserve')
    s.appelant=nil
    s.modes[1]='attack'
    T.check(not s.reserver({{1},{2}}), 'aucune réservation hors du lobby')
    s.modes[1]='lobby'
    s.interrompre=2
    T.check(not s.reserver({{1},{2}}), 'composition entière revérifiée après la dernière lecture du mode')
    T.check(s.reserver({{1},{2}}), 'aucun effet d’une demande incomplète')
end

for _,cas in ipairs({'registre indisponible','visite remplacée','réservation concurrente'}) do
    local s=serveur()
    if cas=='registre indisponible' then s.erreur=true
    elseif cas=='visite remplacée' then s.pendantMode=function() s.jetons[1]='remplacement' end
    else
        s.pendantMode=function()
            s.modes[1]='lobby'
            assert(s.reserver({{1}}))
            s.modes[1]='domination'
        end
    end
    s.entrer(1)
    T.equal(s.modes[1],'domination','pas de transfert sur un ancien constat, '..cas)
    T.equal(#s.apparitions,0,'pas de personnage sans autorisation, '..cas)
    if cas=='réservation concurrente' then
        s.entrer(1)
        T.equal(#s.apparitions,1,'la dernière réservation est toujours valable')
    end
end

do
    local s=serveur()
    assert(s.reserver({{1},{2}}))
    s.entrer(2)
    s.tic(1000)
    s.jetons[1]='nouvelle'
    assert(s.reserver({{1},{3}}))
    s.tic(4000)
    T.check(not s.reserver({{1}}),'la fin du premier transfert conserve la réservation suivante')
    s.entrer(1)
    s.entrer(3)
    s.tic(1000)
    T.check(s.api.AllowDamage(1,3),'les membres de la deuxième partie se retrouvent')
    T.check(not s.api.AllowDamage(1,2),'aucune interaction avec la première partie')
    s.sb:emit('gf:playerKilled',1,3,0,'autre')
    T.equal(s.faits['gf:modeKill'],nil,'un fait d’un autre mode ne clôt pas la vie')
    s.tuer(4,3)
    T.equal(s.faits['gf:modeKill'],nil,'aucune attribution pour un joueur non inscrit')
end

for _,cas in ipairs({'UID différent','compte différent','compte et UID différents'}) do
    local s=serveur()
    assert(s.reserver({{1},{2}}))
    s.entrer(1)
    s.entrer(2)
    s.tic(5000)
    if cas~='compte différent' then s.uid[1]=4 end
    s.comptes={cas=='UID différent' and 'fivem:10002' or 'fivem:10004'}
    s.reprendre(1)
    T.check(not s.api.AllowDamage(1,2),'pas de reprise quand '..cas)
    s.tic(250)
    local retrait=s.faits['gf:participationRetiree']
    T.equal(retrait and retrait.joueur.uid,2,'sortie de la visite originale, '..cas)
end

do
    local s=serveur()
    assert(s.reserver({{1},{2}}))
    s.entrer(1)
    s.entrer(2)
    s.tic(2500)
    s.panne=true
    s.tic(4000)
    s.panne=false
    T.check(not s.api.AllowDamage(1,2),'pause effective avant la première confirmation commune')
    s.tic(250)
    T.check(not s.api.AllowDamage(1,2),'le compte à rebours a été suspendu')
    s.tic(2250)
    T.check(s.api.AllowDamage(1,2),'le compte à rebours reprend au même point')
    s.panne=true
    s.tic(250)
    s.panne=false
    T.check(not s.api.AllowDamage(1,2),'aucun tir avant la confirmation commune en pleine manche')
    s.tic(250)
    T.check(s.api.AllowDamage(1,2),'tir rétabli au premier pas confirmé')
    s.sb:emit('onResourceStop','gf_core')
    T.equal(s.modes[1],'domination','aucun appel de retour au noyau arrêté')
    T.check(not s.api.AllowDamage(1,2),'plus de participation après l’arrêt du noyau')
end

do
    local s=serveur()
    s.entrer(1)
    T.equal(s.modes[1],'lobby','retour sans réservation')
    assert(s.reserver({{1}}))
    s.panne=true
    s.entrer(1)
    T.equal(#s.apparitions,0,'aucun transfert sans preuve du registre')
    s.reprendre(1)
    T.equal(s.modes[1],'lobby','aucun joueur bloqué après un transfert interrompu')
    T.check(s.reserver({{1}}),'nouvelle demande après interruption')
end

do
    local s=serveur()
    assert(s.reserver({{1},{2}}))
    s.attente='casier'
    local entree=coroutine.wrap(function() s.entrer(1) end)
    assert(entree()=='casier')
    s.entrer(2)
    s.tic(5000)
    T.check(not s.api.AllowDamage(1,2), 'aucun tir avant la première apparition')
    T.check(not s.api.AllowDamage(2,1), 'aucune cible pendant le chargement du casier')
    s.tuer(1,2)
    T.equal(s.faits['gf:modeKill'],nil,'pas de mort avant la première apparition')
    T.deepEqual(s.apparitions,{{2,'visite'}},'aucune réapparition concurrente pendant le chargement')
    entree()
    s.tic(250)
    T.deepEqual(s.apparitions,{{2,'visite'},{1,'visite'}},'une seule lecture par entrée')
    T.check(s.api.AllowDamage(1,2),'tir possible une fois équipé')
end

for _, changement in ipairs({'reconnexion','autre compte','réouverture'}) do
    local s=serveur()
    assert(s.reserver({{1}}))
    T.check(not s.reserver({{1}}), 'réservation courante exclusive')
    s.panne=true
    T.check(not s.reserver({{1}}), 'réservation incertaine protégée')
    s.panne=false
    T.check(not s.reserver({{1}}), 'réservation maintenue si le jeton reste valide')
    if changement=='autre compte' then s.uid[1]=4
    elseif changement=='réouverture' then s.reprendre(1)
    else s.jetons[1]='autre visite' end
    T.check(not s.reserver({{1},{5}}), 'aucune demande partielle')
    T.check(s.reserver({{1},{2}}), 'nouvelle demande validée, '..changement)
    s.entrer(1)
    s.entrer(2)
    s.tic(5000)
    T.check(s.api.AllowDamage(1,2), 'la première instance ne peut plus libérer la deuxième')
    T.equal(#s.apparitions, 2, 'deux joueurs sur le même terrain')
    T.equal(s.mondes[1],s.mondes[2],'instance commune')
end

do
    local s=serveur()
    assert(s.reserver({{1},{2}}))
    s.reprendre(1)
    s.entrer(1)
    T.equal(s.modes[1], 'lobby', 'aucune prolongation d’un ancien transfert')
    T.equal(#s.apparitions, 0, 'aucune apparition sans nouvelle réservation')
    T.check(not s.reserver({{2}}), 'la place de l’équipier est indépendante')
end

do
    local s=serveur()
    assert(s.reserver({{1},{2}}))
    s.entrer(2)
    s.entrer(1)
    s.tic(5000)
    T.deepEqual(s.apparitions, {{2,'visite'},{1,'visite'}}, 'livraison aux seules adresses confirmées')
    T.equal(s.equipes[1],1,'le premier groupe reste premier malgré les UID inversés')
    T.equal(s.equipes[2],2,'le second groupe reste second')
    T.check(s.api.AllowDamage(2,1),'adversaires confirmés')
    s.tuer(1,2)
    local mort=s.faits['gf:modeKill']
    T.equal(mort.victim.uid,2,'identité de la victime')
    T.equal(mort.killer.uid,1,'identité du tireur')
    T.equal(mort.victim.route,nil,'aucune adresse dans le résultat')
    T.equal(mort.forced,true,'le traitement des statistiques distingue la partie forcée')
    s.tic(2000)
    T.deepEqual(s.apparitions[3],{1,'visite'},'bonne adresse au retour')
end

for _, point in ipairs({'casier','accessoires'}) do
    for _, cas in ipairs({'reconnexion','autre compte','nouvelle partie','renouvellement','arrêt'}) do
        local s=serveur()
        assert(s.reserver({{1}}))
        s.attente=point
        local entree=coroutine.wrap(function() s.entrer(1) end)
        assert(entree()==point)
        local nb=#s.listes
        if cas=='autre compte' then s.uid[1]=4
        elseif cas=='nouvelle partie' then
            s.quitter(1)
            assert(s.reserver({{1}}))
            s.entrer(1)
            nb=nb+1
        elseif cas=='renouvellement' then s.reprendre(1)
        elseif cas=='arrêt' then s.panne=true
        else s.jetons[1]='reconnexion' end
        local titre=point..', '..cas
        entree()
        T.equal(#s.listes,nb,'lecture ancienne arrêtée dès la suspension, '..titre)
        T.equal(#s.apparitions,cas=='nouvelle partie' and 1 or 0,'aucun équipement tardif, '..titre)
        if cas=='arrêt' then s.reprendre(1) end
        s.tic(250)
        if cas=='renouvellement' or cas=='arrêt' then
            T.deepEqual(s.apparitions, {{1,'renouvelée'}}, 'nouvelle sélection après reprise, '..titre)
            s.tic(250)
            T.equal(#s.apparitions,1,'une réapparition unique, '..titre)
        elseif cas~='nouvelle partie' then
            T.equal(#s.sb.sent,0,'aucun HUD au remplaçant, '..titre)
            T.equal(#s.apparitions,0,'aucun rappel au remplaçant, '..titre)
        end
    end
    -- Une réapparition effectue le même travail dans le fil du pas de jeu.
    -- La visite peut disparaître avant la diffusion de ce pas.
    local s=serveur()
    assert(s.reserver({{1},{2}}))
    s.entrer(1)
    s.entrer(2)
    s.tic(5000)
    s.tuer(1,2)
    s.attente=point
    assert(s.tic(2000)==point)
    s.jetons[1]='autre visite'
    s.sb.sent={}
    s.tic(0)
    T.equal(#s.apparitions,2,'pas de réapparition tardive après '..point)
    local fuites=0
    for _, envoi in ipairs(s.sb.sent) do if envoi.cible==1 then fuites=fuites+1 end end
    T.equal(fuites,0,'aucun HUD après changement pendant '..point)
    s.tic(250)
    local retrait=s.faits['gf:participationRetiree']
    T.equal(retrait and retrait.joueur.uid,2,'seule la fiche de la victime est retirée')
end

do
    local s=serveur()
    for _,valeur in ipairs({'true',1,{}}) do
        T.check(not s.api.PrepareMatch({{1}},'nuketown',valeur), 'le drapeau forcé doit être un booléen')
    end
    T.check(s.reserver({{1}}), 'la commande valide est toujours disponible')
end
do
    local s=serveur()
    assert(s.reserver({{1}}))
    -- L'UID 2 revient sur une autre adresse. Tant que l'ancienne
    -- n'est pas réattribuée, la confirmation reste indécise.
    s.uid[4]=2
    s.jetons[4]='nouvelle'
    T.check(not s.reserver({{4}}),'une autre adresse seule ne suffit pas pour prendre une place')
    s.uid[1]=99
    T.check(s.reserver({{4}}),'l’UID peut reprendre une réservation définitivement périmée ailleurs')
    s.entrer(4)
    T.deepEqual(s.apparitions,{{4,'nouvelle'}},'seule la nouvelle route reçoit l’équipement')
end
for _,tailles in ipairs({{11},{10,10,1},{10,10},{10,2}}) do
    local s=serveur()
    local groupes,n={},0
    for i,taille in ipairs(tailles) do
        groupes[i]={}
        for j=1,taille do
            n=n+1
            s.uid[n]=100+n
            groupes[i][j]=n
        end
    end
    T.equal(s.reserver(groupes), tailles[1]<=10 and n<=20, 'plafond des escouades '..table.concat(tailles,'+'))
end
for _,cas in ipairs({'stable','lobby','mort','réapparition','renouvellement','autre compte','refus'}) do
    for _,action in ipairs({'start','add','armes'}) do
        local s=serveur(true)
        local sb=s.sb
        local env=sb.env
        local function trace(ordre) sb:emit('gf_domination:trace',ordre) end
        env.GetEntityCoords=function() return {x=6000,y=10000,z=13} end
        env.json={decode=function() return {} end,encode=function(liste) return tostring(#liste) end}
        assert(s.reserver({{1}}))
        s.entrer(1)
        s.tic(5000)
        if action=='add' then trace('start') s.tic(250) end
        s.attente=action=='armes' and 'remise' or 'droits'
        local rappel=coroutine.wrap(function()
            if action=='armes' then sb:emit('gf_inventory:selectionChanged',1)
            else trace(action) end
        end)
        local attente=s.attente
        assert(rappel()==attente)
        if cas=='mort' or cas=='réapparition' then
            s.tuer(1)
            if cas=='réapparition' then s.tic(2250) end
        elseif cas=='lobby' then s.quitter(1)
        elseif cas=='renouvellement' then s.reprendre(1)
        elseif cas=='autre compte' then s.uid[1]=99 s.reprendre(1)
        elseif cas=='refus' then s.refus=true end
        sb.sent={}
        rappel()
        local titre=action..', '..cas
        if action=='armes' then
            T.equal(s.arme==true,cas=='stable' or cas=='refus','équipement de la vie initiale, '..titre)
        else
            T.equal(#sb.sent,(cas=='stable' or cas=='refus') and 1 or 0,'réponse au même joueur, '..titre)
            T.equal(sb.files['perimetre-brouillon.json'],action=='add' and cas=='stable' and '1' or nil,
                'aucune écriture retardée, '..titre)
        end
    end
end
do
    local s=serveur(true)
    local groupes={}
    for i=1,12 do s.uid[i]=100+i groupes[i]={i} end
    assert(s.reserver(groupes,false))
    s.entrer(1)
    s.attente='remise'
    local fil=coroutine.wrap(function() s.sb:emit('gf_inventory:selectionChanged',1) end)
    assert(fil()=='remise')
    s.tic(5000)
    assert(s.faits['gf:matchAborted'])
    fil()
    T.check(not s.arme,'aucune remise en fin de partie avant la sortie du monde')
    s.tuer(1)
    T.equal(s.faits['gf:modeKill'],nil,'aucune mort en fin de partie')
    s.jetons[1]='remplacement'
    s.modes[1]='lobby'
    s.tic(5000)
    T.check(s.reserver({{1}}),'un joueur remplacé à la fermeture ne bloque pas la suite')
end

for _,cas in ipairs({'sans partie','deux camps','hors monde','mort','refus différé','nouvelle visite'}) do
    local s=serveur(true)
    local sb=s.sb
    sb.env.GetEntityCoords=function() return {x=6000,y=10000,z=13} end
    sb.env.json={decode=function() return {} end,encode=function() return 'points' end}
    if cas~='sans partie' then
        assert(s.reserver(cas=='deux camps' and {{1},{2}} or {{1}}))
        s.entrer(1)
        if cas=='deux camps' then s.entrer(2) end
        s.tic(5000)
    end
    if cas=='hors monde' then
        sb:emit('gf_domination:trace','start')
        s.tic(250)
        s.mondes[1]=0
    elseif cas=='mort' then s.tuer(1)
    elseif cas=='nouvelle visite' then s.jetons[1]='autre' end
    sb.sent={}
    s.attente='droits'
    local fil=coroutine.wrap(function() sb:emit('gf_domination:trace',cas=='hors monde' and 'add' or 'start') end)
    local debut=fil()
    if cas=='refus différé' then
        assert(debut=='droits')
        s.refus=true
        s.tuer(1)
        s.tic(2250)
        sb.sent={}
        fil()
    elseif cas=='hors monde' then
        assert(debut=='droits')
        fil()
    else T.equal(debut,nil,'contrôle de droit inutile, '..cas) end
    T.equal(#sb.sent,cas=='deux camps' and 1 or 0,'pas de retour tardif ou hors mode, '..cas)
    T.equal(sb.files['perimetre-brouillon.json'],nil,'aucun point hors conditions, '..cas)
end
do
    local s=serveur()
    assert(s.reserver({{1}}))
    s.absents[1],s.uid[4],s.jetons[4]=true,2,'nouvelle'
    T.check(s.reserver({{4}}),'le même UID est admis ailleurs après le départ confirmé')
    s.entrer(4)
    T.deepEqual(s.apparitions,{{4,'nouvelle'}},'seule la nouvelle route reçoit les armes')
    s.entrer(1)
    T.equal(s.mondes[1],nil,'aucun monde sans identité')
    s.absents[1],s.uid[1]=nil,99
    s.reprendre(1)
    T.equal(s.modes[1],'lobby','l’ancienne route ne peut revenir')
end
T.finish('Domination, réservations et remises')
