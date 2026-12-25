-- Réservations et effets suspendus avec les vrais modes et le cœur. Le
-- titulaire de l'UID 31 emprunte l'adresse 7 et réciproquement.
local T = dofile('tests/lua/lib/assert.lua')
local M = dofile('tests/lua/lib/monde.lua')

local function ouvrir(victoires, file)
    local s = { uid = {[7]=31,[31]=7}, jetons = {}, comptes = {}, commandes = {}, absents = {} }
    local function session(src)
        if s.panne or s.absents[src] or src==0 then return end
        local uid = s.uid[src] or (src and src + 5000)
        if not uid then return end
        return s.comptes[src] or 'fivem:'..(500000+uid), s.jetons[src] or 'initial', uid, true
    end
    local db = { Session=session }
    function db.MemeSession(src,compte,jeton)
        local c,t = session(src)
        return c == compte and t == jeton
    end
    function db.Route(uid)
        for id,numero in pairs(s.uid) do if numero == uid then return id end end
        return uid - 5000
    end
    local function attendre(nom,src)
        if s.attente == nom and src == (s.cible or 7) then
            s.attente, s.suspendu = nil, true
            coroutine.yield(s.delai or 900)
            s.suspendu, s.retour = false, true
        end
    end
    local inv = {
        GetEquipped = function(src)
            local choix = s.jetons[src] and 'appistol' or 'dbcarrot'
            attendre('casier',src)
            return { choix }
        end,
        GetObtained = function(src,filtre)
            attendre(filtre and 'sélection' or 'armes',src)
            return {'dbcarrot'}
        end,
        GetWeaponAccessories = function(src)
            attendre('accessoires',src)
            return {}, {}
        end,
    }
    local m = M.nouveau({'gf_core','gf_attack'}, {
        exports={gf_db=db,gf_inventory=inv,gf_lobby=file and {
            ForceLaunchQueue=function(_,_,cle) s.cle=cle return 2 end,
        } or nil},
        config={gf_attack=function(c) c.WinRounds=victoires or c.WinRounds end},
        globals={
            gf_attack={RegisterCommand=function(nom,fn) s.commandes[nom]=fn end},
            gf_core={IsPlayerAceAllowed=function() return true end},
        },
        identifiants=function(src)
            return {'fivem:'..(500000+(s.uid[src] or src+5000))}
        end,
    })
    function s.ajouter(src)
        m:joueur(src)
        assert(m:mode(src,'lobby'))
    end
    function s.reserver(groupes,force,carte)
        m.appelant = 'gf_lobby'
        local r = m:exporte('gf_attack','PrepareMatch',groupes,carte or 'secours_1',force)
        m.appelant = nil
        return r
    end
    function s.rouvrir(src)
        s.jetons[src] = 'reprise'
        m:natif('gf_db:sessionRouverte',src,session(src))
    end
    function s.entrer()
        assert(s.reserver({{7},{31}},true))
        for _,id in ipairs({7,31}) do assert(m:mode(id,'attack')) end
    end
    function s.verifier(titre)
        T.equal(table.concat(m.erreurs,' | '),'','sans erreur, '..titre)
    end
    s.ajouter(7)
    s.ajouter(31)
    return m, s
end

local function liste(n)
    local groupes = {}
    for i=1,n do groupes[i]={i} end
    return groupes
end

for _,api in ipairs({'PrepareMatch','RegisterSquads'}) do
    for _,cas in ipairs({
        {'sans joueur',{}}, {'sous-liste vide',{{7},{}}}, {'non-table',true}, {'type',{true}},
        {'trou',{{7},[3]={31}}}, {'membre manquant',{{7,nil,31}}}, {'hors liste',{{7,z=31}}},
        {'doublon',{{7},{7}}}, {'adresse invalide',{{0}}}, {'adresse texte',{{'7'}}},
        {'drapeau',{{7}},'false'}, {'trop de joueurs',liste(31)}, {'escouade de onze',{{1,2,3,4,5,6,7,8,9,10,11}}},
        {'même compte',{{7},{31}}}, {'même UID',{{7},{31}}}, {'absent',{{7},{31}}},
    }) do
        local m,s = ouvrir()
        for i=1,30 do if i~=7 then s.ajouter(i) end end
        local titre = api..' '..cas[1]
        if cas[1]=='même compte' then s.comptes[31]='fivem:500031' end
        if cas[1]=='même UID' then s.uid[31],s.comptes[31]=31,'fivem:500007' end
        if cas[1]=='absent' then s.absents[31]=true end
        local ok,result = pcall(function()
            if api=='PrepareMatch' then return s.reserver(cas[2],cas[3]) end
            return m:exporte('gf_attack',api,cas[2],cas[3])
        end)
        T.check(ok and result==false,'refus explicite '..titre)
        T.equal(s.reserver({{7}},true),true,'aucune réservation partielle '..titre)
        s.verifier(titre)
    end
end

for _,delai in ipairs({0,1100,4999,5000,5100}) do
    for _,transition in ipairs({'identique','reconnexion','réouverture','autre compte'}) do
        local m,s = ouvrir()
        local titre = transition..' à '..delai..' ms'
        assert(s.reserver({{7}},true))
        if transition=='réouverture' then
            s.rouvrir(7)
        elseif transition~='identique' then
            if transition=='autre compte' then s.uid[7]=82 end
            s.jetons[7]='suivant'
            s.ajouter(7)
        end
        m:avancer(delai)
        m:vider()
        m:mode(7,'attack')
        m:natif('gf:playerKilled',7,nil,0,'attack')
        local mort = (m:emis('gf:modeKill')[1] or {})[1]
        local valide = transition=='identique' and delai<5000
        T.equal(m:exporte('gf_core','GetMode',7),valide and 'attack' or 'lobby','transfert '..titre)
        T.equal(mort and mort.instance,valide and 101 or nil,'instance réservée '..titre)
        T.equal(mort and mort.forced,valide or nil,'essai avant le départ '..titre)
        if valide then T.equal(mort.killer,false,'mort sans tueur, '..titre) end
        m:avancer(1001)
        local debut = (m:emis('gf:matchStarted')[1] or {})[1]
        T.equal(debut and debut.instance,valide and 101 or nil,'début '..titre)
        s.verifier(titre)
    end
end

for _,delai in ipairs({0,1100,4999,5100}) do
    for _,transition in ipairs({'identique','réouverture','autre compte'}) do
        local m,s = ouvrir()
        local titre = transition..' après '..delai..' ms'
        assert(s.reserver({{7}},true))
        m:avancer(delai)
        if transition=='réouverture' then s.rouvrir(7)
        elseif transition=='autre compte' then
            s.uid[7]=90
            s.jetons[7]='différent'
            s.ajouter(7)
        end
        local nouvelle = transition~='identique' or delai>=5000
        T.equal(s.reserver({{7},{31}},true),nouvelle,'seconde réservation '..titre)
        m:mode(7,'attack')
        if nouvelle then m:mode(31,'attack') end
        m:avancer(1001)
        local debut = (m:emis('gf:matchStarted')[1] or {})[1] or {}
        T.equal(#(debut.joueurs or {}),nouvelle and 2 or 1,'effectif retenu '..titre)
        T.equal(debut.forced,true,'essai toujours marqué '..titre)
        T.equal(#m:emis('gf:matchStarted'),1,'un seul départ '..titre)
        s.verifier(titre)
    end
end

do
    local m,s=ouvrir()
    assert(s.reserver({{7},{31}},true))
    m:mode(7,'attack')
    m:avancer(1100)
    T.equal(#m:emis('gf:matchStarted'),0,'attendre le second transfert')
    m:mode(31,'attack')
    m:avancer(1000)
    local debut = (m:emis('gf:matchStarted')[1] or {})[1] or {}
    T.equal(#(debut.joueurs or {}),2,'aucun oublié au lancement')
    T.check(m:etat(7,'gf_team')~=m:etat(31,'gf_team'),'camps distincts')
    T.equal(#m:recus('gf_ui:loadout_open',31),1,'le second joueur reçoit sa sélection')
    s.verifier('arrivée échelonnée')
end

local function changer(m,s,transition)
    if transition=='lobby' then
        assert(m:mode(7,'lobby'))
    elseif transition=='reconnexion' or transition=='autre compte' then
        m:quitter(7)
        if transition=='autre compte' then s.uid[7]=180 end
        s.jetons[7]='suivant'
        s.ajouter(7)
    elseif transition=='réouverture' then
        s.rouvrir(7)
    elseif transition=='panne' then
        s.panne=true
        m:natif('onResourceStop','gf_db')
    elseif transition=='mort' then
        m:natif('gf:playerKilled',7,31,0,'attack')
    elseif transition=='apparition' then
        m:exporte('gf_core','Spawn',7,{x=1,y=2,z=3})
    elseif transition=='arrêt' then
        s.commandes.endmatch(7,{})
    elseif transition=='autre partie' then
        assert(m:mode(7,'lobby'))
        s.ajouter(9)
        assert(s.reserver({{7},{9}},true))
        assert(m:mode(7,'attack'))
    end
end

local function reprendre(m,s,transition)
    if transition~='panne' then return end
    s.panne=false
    s.rouvrir(7)
    s.rouvrir(31)
    m:avancer(1100)
end

local function premiereArme(m)
    local liste = (m:recus('gf_core:giveWeapons',7)[1] or {})[1] or {}
    return liste[1] and liste[1].name
end

for _,phase in ipairs({'choix','placement'}) do
    local points = phase=='choix' and {'armes','casier','sélection'} or {'casier','sélection','accessoires'}
    for _,point in ipairs(points) do
        for _,transition in ipairs({'témoin','lobby','mort','apparition','autre partie','reconnexion',
            'autre compte','réouverture','panne','arrêt'}) do
            local m,s = ouvrir()
            s.entrer()
            if phase=='placement' then m:avancer(10000) end
            s.attente=point
            m:avancer(1100)
            local titre=phase..', '..point..', '..transition
            T.check(s.suspendu,'suspension '..titre)
            changer(m,s,transition)
            if transition=='arrêt' then
                T.equal(m:exporte('gf_core','GetMode',7),'lobby','commande de fin '..titre)
            end
            m:vider()
            m:avancer(810)
            T.check(s.retour,'reprise de la lecture '..titre)
            local nom = phase=='choix' and 'gf_ui:loadout_open' or 'gf_core:giveWeapons'
            if transition=='panne' then
                T.equal(#m:recus(nom,7),0,'rien pendant la panne '..titre)
                T.equal(#m:recus(nom,31),0,'rien au joueur suivant '..titre)
                reprendre(m,s,transition)
            end
            local reprise=transition=='réouverture' or transition=='panne'
            local actif=transition=='témoin' or reprise
            T.equal(#m:recus(nom,7),actif and 1 or 0,'remise unique '..titre)
            if phase=='choix' then
                if actif then
                    local menu=(m:recus(nom,7)[1] or {})[1] or {}
                    T.equal((menu.selected or {})[1],reprise and 'appistol' or 'dbcarrot','casier courant '..titre)
                end
                T.equal(#m:recus('gf_attack:items',7),actif and 1 or 0,'objets '..titre)
            else
                if actif then
                    T.equal(premiereArme(m),reprise and 'WEAPON_APPISTOL' or 'WEAPON_DBCARROT','armes courantes '..titre)
                end
                T.equal(#m:recus('gf_core:freeze',7),actif and 1 or 0,'dégel '..titre)
            end
            T.equal(#m:recus('gf_ui:announce',7),actif and 1 or 0,'annonce '..titre)
            if transition=='arrêt' and phase=='choix' then
                T.equal(#m:emis('gf:matchStarted'),0,'aucun match rouvert après arrêt '..titre)
            end
            s.verifier(titre)
        end
    end
end

-- Le résultat du premier choix est rendu après la demande suivante. Une
-- reprise technique ne confirme jamais un clic de l'ancien jeton.
for _,cas in ipairs({'témoin','deuxième','vie','réouverture','retour','manche'}) do
    local m,s=ouvrir()
    s.entrer()
    m:avancer(cas=='manche' and 10800 or 2000)
    s.attente='sélection'
    m:client(7,'gf:loadoutChosen',{cas=='réouverture' and 'special' or 'appistol'})
    T.check(s.suspendu,'choix en attente '..cas)
    if cas=='deuxième' then m:client(7,'gf:loadoutChosen',{'special'})
    elseif cas=='vie' then changer(m,s,'apparition')
    elseif cas=='réouverture' then changer(m,s,'réouverture')
    elseif cas=='retour' then
        changer(m,s,'autre partie')
        assert(m:mode(9,'attack'))
    end
    m:vider()
    m:avancer(cas=='retour' and 11100 or 10100)
    T.check(s.retour,'lecture du choix terminée '..cas)
    local attendue=({['témoin']='WEAPON_APPISTOL',['deuxième']='WEAPON_SPECIALCARBINE',
        ['réouverture']='WEAPON_APPISTOL'})[cas] or 'WEAPON_DBCARROT'
    T.equal(premiereArme(m),attendue,'choix de la participation courante '..cas)
    if cas=='manche' then
        m:avancer(5200)
        m:natif('gf:playerKilled',7,31,0,'attack')
        m:avancer(16000)
        local menus=m:recus('gf_ui:loadout_open',7)
        T.equal((((menus[1] or {})[1] or {}).selected or {})[1],'dbcarrot','aucun choix échu dans la manche suivante')
    end
    s.verifier('choix '..cas)
end

do
    local m,s=ouvrir(1)
    s.entrer()
    m:avancer(27000)
    m:vider()
    m:client(7,'gf_attack:useItem','kevlar')
    m:client(7,'gf_attack:useItem','bandage')
    m:client(31,'gf_attack:useItem','bandage')
    T.equal(#m:recus('gf_attack:applyItem',7),1,'une seule utilisation par joueur')
    T.equal(#m:recus('gf_attack:applyItem',31),1,'le second joueur reste libre')
    m:natif('gf:playerKilled',31,7,0,'attack')
    local mort = (m:emis('gf:modeKill')[1] or {})[1] or {}
    T.equal((mort.victim or {}).uid,7,'UID de la victime')
    T.equal((mort.killer or {}).uid,31,'UID du tueur')
    T.equal(mort.forced,true,'essai sans gain')
    local don = (m:recus('gf_attack:items',7)[2] or {})[1] or {}
    T.equal(don.kevlar,2,'kevlar rendu au bon compte')
    local rows = ((m:recus('gf_ui:match_results',7)[1] or {})[1] or {}).rows or {}
    T.equal(rows[1] and rows[1].mine,true,'classement du tueur')
    T.equal(rows[2] and rows[2].mine,false,'classement de la victime')
    s.verifier('objets et classement')
end

-- Une mort en préparation donne droit à une réapparition. La lecture
-- d'accessoires peut terminer juste après l'ouverture de la zone.
for _,point in ipairs({'casier','sélection','accessoires'}) do
    for _,cas in ipairs({'témoin','lobby','mort','apparition','réouverture','panne','arrêt','combat'}) do
        local m,s=ouvrir()
        s.entrer()
        m:avancer(cas=='combat' and 23800 or 16000)
        m:natif('gf:playerKilled',7,31,0,'attack')
        s.attente=point
        m:avancer(2100)
        local titre=point..', retour en préparation, '..cas
        T.check(s.suspendu,'suspension '..titre)
        changer(m,s,cas)
        m:vider()
        m:avancer(810)
        T.check(s.retour,'reprise de la lecture '..titre)
        if cas=='panne' then
            T.equal(#m:recus('gf_core:spawn',7),0,'aucune apparition sans registre')
            reprendre(m,s,cas)
        end
        local retours=m:recus('gf_core:spawn',7)
        local reprise=cas=='panne' or cas=='réouverture'
        local attendu=cas=='témoin' or cas=='combat' or reprise
        T.equal(#retours,attendu and 1 or 0,'apparition unique '..titre)
        if attendu then
            local opts=(retours[1] or {})[1] or {}
            T.equal(((opts.weapons or {})[1] or {}).name,reprise and 'WEAPON_APPISTOL' or 'WEAPON_DBCARROT',
                'casier de la vie courante '..titre)
            T.equal(opts.protected,cas~='combat','protection de la phase courante '..titre)
        end
        s.verifier(titre)
    end
end

do
    local m,s=ouvrir()
    s.entrer()
    m:client(7,'gf:loadoutChosen',{'special'})
    m:avancer(1000)
    local menu=(m:recus('gf_ui:loadout_open',7)[1] or {})[1] or {}
    T.equal((menu.selected or {})[1],'dbcarrot','un clic avant la sélection ne choisit aucune arme')
    local function utiliser(item)
        m:client(7,'gf_attack:useItem',item)
        return #m:recus('gf_attack:applyItem',7)
    end
    T.equal(utiliser('bandage'),0,'aucun soin pendant la sélection')
    m:avancer(10000)
    T.equal(utiliser('inconnu'),0,'objet inconnu refusé')
    T.equal(utiliser({}),0,'format d’objet inconnu')
    m:natif('gf:playerKilled',31,7,0,'autre')
    s.absents[7]=true
    T.equal(utiliser('bandage'),0,'aucun soin sans visite')
    s.absents[7]=nil
    T.equal(utiliser('bandage'),1,'soin en placement')
    m:avancer(2999)
    T.equal(utiliser('bandage'),1,'temporisation encore active')
    m:avancer(1)
    T.equal(utiliser('bandage'),2,'second bandage à la limite du délai')
    m:avancer(3000)
    T.equal(utiliser('bandage'),2,'stock épuisé')
    T.equal(#m:emis('gf:itemUsed'),2,'deux soins autorisés')
    m:avancer(1000)
    s.rouvrir(7)
    T.equal(utiliser('bandage'),2,'le registre ne réapprovisionne pas')
    T.equal(utiliser('kevlar'),3,'le kevlar est indépendant')
    s.verifier('limites des soins')
end

for _,instant in ipairs({18000,27000}) do
    local m,s=ouvrir()
    s.ajouter(8)
    s.ajouter(9)
    assert(s.reserver({{7,8},{31,9}},true))
    for _,src in ipairs({7,8,31,9}) do m:mode(src,'attack') end
    m:avancer(instant)
    s.panne=true
    m:natif('onResourceStop','gf_db')
    m:vider()
    m:natif('gf:playerKilled',7,31,0,'attack')
    local spectateur=instant==27000
    local delai=spectateur and 3000 or 2000
    m:avancer(delai-1)
    T.equal(#m:recus('gf_core:spawn',7),0,'rappel en attente du registre')
    s.panne=false
    for _,src in ipairs({7,8,31,9}) do s.rouvrir(src) end
    T.equal(#m:recus('gf_core:spawn',7),0,'le registre ne raccourcit pas le délai')
    m:avancer(1)
    local retours=m:recus('gf_core:spawn',7)
    T.equal(#retours,1,'rappel à l’échéance prévue malgré l’interruption')
    local opts=(retours[1] or {})[1] or {}
    T.equal(opts.spectator==true,spectateur,'rôle après réouverture')
    if spectateur then
        T.equal(opts.keepVehicle,true,'la voiture du spectateur reste en place')
        T.equal((m:recus('gf_attack:spectate',7)[1] or {})[1],true,'activation de la vue spectateur')
        T.equal(m:etat(7,'gf_alive'),false,'vie close du spectateur')
        m:client(7,'gf_attack:useItem','kevlar')
        T.equal(#m:recus('gf_attack:applyItem',7),0,'un spectateur ne peut pas se soigner')
    end
    s.verifier('départ du rappel pendant une panne')
end

do
    local m,s=ouvrir()
    s.entrer()
    m:avancer(25000)
    m:natif('gf:playerKilled',7,31,0,'attack')
    m:avancer(1050)
    m:natif('gf:playerKilled',31,7,0,'attack')
    m:vider()
    m:avancer(1000)
    T.equal(#m:recus('gf_core:spawn',7),0,'un retour en préparation ne survit pas à la fin de manche')
    s.verifier('fin avant rappel')
end

-- Une commande de lancement et la réouverture peuvent livrer les effets
-- sur un autre fil que le tic de la partie. Aucun tic ne doit sauter la
-- fin de la sélection, même si le premier menu dépasse le temps prévu.
for _,cas in ipairs({'commande','réouverture','interruption'}) do
    local direct=cas~='réouverture'
    local m,s=ouvrir(1,direct)
    if direct then
        assert(m:exporte('gf_attack','StartTestRound',0))
        assert(m:exporte('gf_attack','RegisterSquads',{{7},{31}},true,s.cle))
        for _,id in ipairs({7,31}) do assert(m:mode(id,'attack')) end
    else
        s.entrer()
    end
    m:vider()
    s.attente='armes'
    if direct then
        s.delai=11000
        m:avancer(2600)
    else
        m:avancer(1100)
        s.panne=true
        m:natif('onResourceStop','gf_db')
        m:avancer(10500)
        s.panne,s.attente,s.retour=false,'armes',nil
        s.rouvrir(31)
        s.rouvrir(7)
    end
    T.check(s.suspendu,'menu retardé, '..cas)
    if cas=='interruption' then s.commandes.endmatch(0,{}) end
    m:avancer(direct and 10500 or 450)
    T.equal(#m:recus('gf_core:giveWeapons'),0,'aucun placement avant la fin des menus, '..cas)
    m:avancer(2200)
    T.check(s.retour,'menu terminé, '..cas)
    if cas=='interruption' then
        T.equal(#m:emis('gf:matchStarted'),0,'le rappel respecte la fin administrative')
        T.equal(#m:recus('gf_ui:loadout_open'),0,'aucun menu après la commande de fin')
    else
        T.equal(#m:emis('gf:matchStarted'),1,'début unique, '..cas)
        for _,id in ipairs({7,31}) do
            T.equal(#m:recus('gf_attack:items',id),1,'objets de '..id..', '..cas)
            T.equal(#m:recus('gf_ui:loadout_open',id),1,'menu de '..id..', '..cas)
            T.equal(#m:recus('gf_core:giveWeapons',id),1,'remise à '..id..', '..cas)
            T.equal((m:recus('gf_core:freeze',id)[1] or {})[1],false,'dégel de '..id..', '..cas)
            T.equal(m:etat(id,'gf_alive'),true,'vie de '..id..', '..cas)
        end
        m:avancer(16000)
        m:natif('gf:playerKilled',7,31,0,'attack')
        T.equal(#m:emis('gf:matchEnded'),1,'fin unique, '..cas)
        T.equal(#m:emis('gf:matchResults'),1,'un classement, '..cas)
    end
    s.verifier('phase sur un autre fil, '..cas)
end

-- Une lecture temporairement indisponible peut se rétablir avec le
-- même jeton, sans signal de redémarrage du registre.
do
    local m,s=ouvrir()
    s.entrer()
    s.attente='armes'
    m:avancer(1100)
    T.check(s.suspendu,'lecture des armes en cours')
    s.panne=true
    m:avancer(1000)
    T.check(s.retour,'échec de lecture sans arrêt du registre')
    T.equal(#m:recus('gf_ui:loadout_open',7),0,'rien à une visite incertaine')
    s.panne=false
    m:avancer(3000)
    T.equal(#m:recus('gf_ui:loadout_open',7),1,'reprise unique au tic suivant')
    T.equal(#m:recus('gf_attack:items',7),1,'les objets suivent le menu')
    s.verifier('panne momentanée')
end

-- La partie publique conserve la carte du vote. Le mode historique
-- recharge sa configuration au début de la sélection.
for _,principale in ipairs({true,false}) do
    local m,s=ouvrir()
    local zone=m.configs.gf_attack.Zones[1]
    local initial=zone.name
    if not principale then assert(s.reserver({{7}},true)) end
    assert(m:mode(7,'attack'))
    zone.name='Carte actualisée'
    if principale then assert(m:exporte('gf_attack','StartTestRound',31)) end
    m:avancer(1000)
    local debut=(m:emis('gf:matchStarted')[1] or {})[1] or {}
    T.equal(debut.map,principale and zone.name or initial,'carte du bon lancement')
    s.verifier('choix de carte')
end

do
    local m,s=ouvrir()
    s.entrer()
    m:avancer(1000)
    m:vider()
    s.comptes[7]='fivem:500031'
    s.uid[7]=330
    s.rouvrir(7)
    m:avancer(1000)
    T.equal(#m:emis('gf:participationRetiree'),1,'le même compte avec un autre UID ne reprend pas la place')
    T.equal(#m:recus('gf_ui:hud',7),0,'aucun HUD au nouvel UID')
    s.verifier('écart entre le compte et l’UID')
end

do
    local m,s=ouvrir()
    assert(m:mode(7,'attack'))
    assert(m:exporte('gf_attack','StartTestRound',31))
    assert(m:mode(31,'attack'))
    m:vider()
    m:avancer(10000)
    T.equal(#m:recus('gf_core:giveWeapons',31),1,'le nouvel inscrit en sélection est vivant au placement')
    T.equal((m:recus('gf_core:freeze',31)[1] or {})[1],false,'le nouvel inscrit peut se placer')
    s.verifier('arrivée en sélection')
end

do
    local m,s=ouvrir()
    assert(s.reserver({{7}},true))
    s.uid[7],s.absents[7],m.joueurs[7].present=nil,true,false
    s.uid[19],s.jetons[19]=31,'nouvelle'
    s.ajouter(19)
    m:vider()
    T.check(s.reserver({{19}},true),'retour du même UID à une nouvelle adresse confirmée')
    assert(m:mode(19,'attack'))
    m:natif('gf:playerKilled',19,nil,0,'attack')
    local mort=(m:emis('gf:modeKill')[1] or {})[1] or {}
    T.equal(mort.instance,102,'une nouvelle instance, pas un ancien transfert')
    T.equal(mort.forced,true,'le marqueur d’essai reste attaché à la bonne demande')
    s.absents[7],s.uid[7],s.jetons[7]=nil,703,'autre'
    s.ajouter(7)
    m:mode(7,'attack')
    T.equal(m:exporte('gf_core','GetMode',7),'lobby','aucun transfert de l’ancienne adresse')
    s.verifier('changement d’adresse')
end

T.finish('Visites en Attaque')
