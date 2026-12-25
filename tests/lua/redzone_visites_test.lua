-- Le classement, la vitesse et les retours ne suivent pas le numéro moteur.
-- Les UID des deux participants ont volontairement leurs adresses inversées.
local T=dofile('tests/lua/lib/assert.lua')
local M=dofile('tests/lua/lib/monde.lua')

local function ouvrir()
    local s={uid={[7]=31,[31]=7},jetons={},commandes={},absents={},temps=1000}
    local function session(src)
        if s.panne or s.absents[src] then return end
        local uid=s.uid[src]
        if uid then return 'fivem:'..(500000+uid),s.jetons[src] or 'visite',uid,true end
    end
    local db={Session=session}
    function db.MemeSession(src,compte,jeton)
        local id,cle=session(src)
        return id and compte==id and jeton==cle
    end
    function db.Route(uid)
        for src,numero in pairs(s.uid) do if numero==uid then return src end end
    end
    local function attendre(point,src)
        if s.point==point and (src==7 or s.premier) then
            s.point,s.suspendu,s.route=nil,true,src
            coroutine.yield(900)
            s.suspendu,s.retour=false,true
        end
    end
    local inv={
        GetEquipped=function(src)
            local choix=s.choix or (s.jetons[src] and 'appistol' or 'dbcarrot')
            attendre('casier',src)
            return {choix}
        end,
        GetObtained=function(src)
            attendre('sélection',src)
            return {'dbcarrot'}
        end,
        GetWeaponAccessories=function(src)
            attendre('accessoires',src)
            return {},{}
        end,
    }
    local m=M.nouveau({'gf_core','gf_redzone'},{
        exports={gf_db=db,gf_inventory=inv},
        identifiants=function(src)
            local id=s.uid[src]
            return id and {'fivem:'..(500000+id)} or {}
        end,
        globals={gf_redzone={
            RegisterCommand=function(nom,fn) s.commandes[nom]=fn end,
            os=setmetatable({time=function() return s.temps end},{__index=os}),
        }},
    })
    function s.ajouter(src)
        m:joueur(src)
        assert(m:mode(src,'lobby'))
    end
    function s.rouvrir(src)
        s.jetons[src]='réouverture'
        m:natif('gf_db:sessionRouverte',src,session(src))
    end
    function s.entrer(src)
        assert(m:mode(src,'redzone'))
        local cartes=m:recus('gf_redzone:map',src)
        local carte=cartes[#cartes]
        if carte then s.carte=carte[1] end
    end
    function s.placer(src,distance)
        local pos=m.joueurs[src].pos
        pos.x,pos.y=s.carte.center.x+distance,s.carte.center.y
    end
    function s.verifier(titre)
        T.equal(table.concat(m.erreurs,' | '),'','sans erreur, '..titre)
    end
    s.ajouter(7)
    s.ajouter(31)
    return m,s
end

local function changer(m,s,cas)
    if cas=='lobby' or cas=='autre place' then
        assert(m:mode(7,'lobby'))
        if cas=='autre place' then s.entrer(7) end
    elseif cas=='reconnexion' or cas=='autre compte' then
        m:quitter(7)
        if cas=='autre compte' then s.uid[7]=910 end
        s.jetons[7]='nouveau'
        s.ajouter(7)
    elseif cas=='réouverture' then s.rouvrir(7)
    elseif cas=='panne' then
        s.panne=true
        m:natif('onResourceStop','gf_db')
    elseif cas=='mort' then m:natif('gf:playerKilled',7,31,0,'redzone')
    elseif cas=='apparition' then m:exporte('gf_core','Spawn',7,{x=1,y=2,z=3})
    elseif cas=='rotation' then s.commandes.nextmap(0,{})
    elseif cas=='podium' then s.commandes.endgame(0,{})
    elseif cas=='zone' then s.placer(7,0) end
end

local function achever(m,s,cas,titre)
    m:avancer(910)
    T.check(s.retour,'fin de lecture '..titre)
    if cas=='panne' then
        T.equal(#m:recus('gf_core:spawn',7),0,'rien pendant la panne '..titre)
        T.equal(#m:recus('gf_ui:announce',7),0,'pas d’annonce pendant la panne '..titre)
        s.panne=false
        s.rouvrir(31)
        s.rouvrir(7)
        s.rouvrir(7)
        m:avancer(1000)
    end
end

for _,etape in ipairs({'premier','entrée','retour'}) do
    for _,point in ipairs({'casier','sélection','accessoires'}) do
        for _,cas in ipairs({'témoin','lobby','autre place','reconnexion','autre compte',
            'réouverture','panne','mort','apparition','rotation','podium'}) do
            local m,s=ouvrir()
            local titre=etape..', '..point..', '..cas
            if etape~='premier' then s.entrer(31) end
            if etape=='retour' then
                s.entrer(7)
                m:natif('gf:playerKilled',7,31,0,'redzone')
                s.point=point
                m:avancer(3050)
            else
                s.point=point
                s.entrer(7)
            end
            T.check(s.suspendu,'suspension '..titre)
            if cas=='réouverture' then m:vider() end
            changer(m,s,cas)
            if cas~='réouverture' then m:vider() end
            achever(m,s,cas,titre)
            local apparitions=m:recus('gf_core:spawn',7)
            local reprise=cas=='panne' or cas=='réouverture'
            local actif=cas=='témoin' or reprise
            T.equal(#apparitions,actif and 1 or 0,'apparition pour la bonne vie '..titre)
            if actif then
                local options=(apparitions[1] or {})[1] or {}
                T.equal(((options.weapons or {})[1] or {}).name,reprise and 'WEAPON_APPISTOL' or 'WEAPON_DBCARROT',
                    'choix confirmé '..titre)
                T.equal(options.protected,false,'nouvelle vie jouable '..titre)
            elseif cas=='lobby' or cas=='reconnexion' or cas=='autre compte' or cas=='podium' then
                T.equal(m:etat(7,'gf_protected'),true,'protection conservée '..titre)
            end
            T.equal(#m:recus('gf_ui:announce',7),actif and etape~='retour' and 1 or 0,'annonce '..titre)
            T.equal(#m:recus('gf_ui:notify',7),actif and etape=='entrée' and 1 or 0,'rappel des commandes '..titre)
            s.verifier(titre)
        end
    end
end

for _,point in ipairs({'casier','sélection','accessoires'}) do
    for _,cas in ipairs({'témoin','lobby','autre place','reconnexion','autre compte','réouverture',
        'panne','mort','apparition','rotation','podium','zone'}) do
        local m,s=ouvrir()
        local titre='équipement '..point..', '..cas
        s.entrer(7)
        s.placer(7,s.carte.radius+2)
        s.point=point
        m:natif('gf_inventory:selectionChanged',7)
        T.check(s.suspendu,'suspension '..titre)
        changer(m,s,cas)
        m:vider()
        achever(m,s,cas,titre)
        T.equal(#m:recus('gf_core:updateWeapons',7),cas=='témoin' and 1 or 0,'remise immédiate '..titre)
        s.verifier(titre)
    end
end

do
    local m,s=ouvrir()
    s.entrer(7)
    s.entrer(31)
    s.placer(31,0)
    s.placer(7,s.carte.radius-2)
    m:avancer(100)
    s.placer(7,s.carte.radius-0.5)
    m:avancer(100)
    local function tir() return m:exporte('gf_redzone','AllowDamage',31,7) end
    T.equal(tir(),false,'la victime sort rapidement')
    m:exporte('gf_core','Spawn',7,{x=4,y=4,z=3})
    T.equal(tir(),true,'aucune vitesse de la vie précédente')
    s.placer(7,s.carte.radius+3)
    s.jetons[7]='nouvelle'
    T.equal(m:exporte('gf_redzone','CanChangeWeapons',7),false,'aucun casier pour une autre visite')
    s.placer(7,0)
    T.equal(tir(),false,'aucun tir sur la visite suivante')
    s.jetons[7]=nil
    s.jetons[31]='nouvelle'
    T.equal(tir(),false,'aucun tir de la visite suivante')
    s.jetons[31]=nil
    m:vider()
    m:natif('gf:playerKilled',7,31,0,'redzone')
    local mort=(m:emis('gf:modeKill')[1] or {})[1] or {}
    T.equal((mort.victim or {}).uid,31,'UID de la victime')
    T.equal((mort.killer or {}).uid,7,'UID du tueur')
    m:avancer(1000)
    local tableau=((m:recus('gf_ui:scoreboard',31)[1] or {})[1] or {})
    T.equal(tableau.myRank,1,'le bon classement pour la bonne route')
    T.equal(tableau.comptes,nil,'aucun compte sur le réseau')
    s.commandes.endgame(0,{})
    local fin=(m:emis('gf:matchEnded')[1] or {})[1] or {}
    T.equal(((fin.participants or {})[1] or {}).uid,7,'premier du bilan')
    s.verifier('vitesse et podium')
end

-- Une rotation peut s'interrompre avant le deuxième destinataire. Une
-- participation créée entre-temps doit avoir sa propre apparition.
for _,cas in ipairs({'stable','sortie','nouvelle entrée','remplacement','reprise','carte','fin','mort'}) do
    local m,s=ouvrir()
    s.entrer(7)
    s.entrer(31)
    m:vider()
    s.premier,s.point=true,'casier'
    local tourner=coroutine.wrap(function() s.commandes.nextmap(0,{}) end)
    T.equal(tourner(),900,'première lecture suspendue '..cas)
    local premier=s.route
    local second=premier==7 and 31 or 7
    local carte=m:emis('gf:matchStarted')[1][1].map
    T.equal(#m:recus('gf_redzone:map',second),0,'second encore en attente '..cas)
    if cas=='sortie' or cas=='nouvelle entrée' then
        assert(m:mode(second,'lobby'))
        if cas=='nouvelle entrée' then s.entrer(second) end
    elseif cas=='remplacement' then s.jetons[second]='autre'
    elseif cas=='reprise' then s.rouvrir(second)
    elseif cas=='carte' then s.commandes.nextmap(0,{})
    elseif cas=='fin' then s.commandes.endgame(0,{})
    elseif cas=='mort' then m:natif('gf:playerKilled',second,premier,0,'redzone') end
    local deja=#m:recus('gf_core:spawn',second)
    local cartesAvant=m:recus('gf_redzone:map',second)
    local annoncesAvant=#m:recus('gf_ui:announce',second)
    m:vider()
    tourner()
    T.check(s.retour,'la lecture s’est terminée '..cas)
    local courante=cas~='carte' and cas~='fin'
    T.equal(#m:recus('gf_core:spawn',premier),courante and 1 or 0,'premier de la rotation '..cas)
    local deuxieme=cas=='stable' or cas=='reprise' and deja==0
    T.equal(#m:recus('gf_core:spawn',second),deuxieme and 1 or 0,'deuxième de la rotation '..cas)
    T.equal(#m:recus('gf_ui:announce',second),deuxieme and 1 or 0,'annonce au deuxième '..cas)
    if cas=='stable' or cas=='reprise' then
        local cartesApres=m:recus('gf_redzone:map',second)
        T.equal(#cartesAvant+#cartesApres,1,'une seule carte sur la rotation '..cas)
        T.equal(annoncesAvant+#m:recus('gf_ui:announce',second),1,'une annonce en tout '..cas)
        local map=cartesAvant[1] or cartesApres[1]
        T.equal(((map or {})[1] or {}).name,carte,'carte et journal '..cas)
    end
    if cas=='reprise' then T.equal(deja+#m:recus('gf_core:spawn',second),1,'une seule reprise') end
    if cas=='mort' then
        m:avancer(3050)
        T.equal(#m:recus('gf_core:spawn',second),1,'le véritable retour différé')
    end
    s.verifier('rotation '..cas)
end

do
    local m,s=ouvrir()
    s.entrer(7)
    s.entrer(31)
    s.placer(7,0)
    m:natif('gf:playerKilled',31,7,0,'redzone')
    s.absents[7],s.uid[7],m.joueurs[7].present=true,nil,false
    s.uid[19],s.jetons[19]=31,'nouvelle visite'
    s.ajouter(19)
    m:vider()
    s.entrer(19)
    m:avancer(1000)
    T.equal(#m:recus('gf_redzone:map',19),1,'carte sur la nouvelle adresse de cet UID')
    T.equal(#m:recus('gf_core:spawn',19),1,'apparition pour la nouvelle inscription')
    T.equal(#m:recus('gf_ui:hud',7),0,'rien à l’ancienne adresse')
    local retraits=m:emis('gf:participationRetiree')
    T.equal(#retraits,1,'une seule clôture pour la présence précédente')
    T.equal(((((retraits[1] or {})[1] or {}).joueur or {}).jeton),'visite','seule l’ancienne visite sort')
    local tableaux=m:recus('gf_ui:scoreboard',19)
    local tableau=(tableaux[#tableaux] or {})[1] or {}
    T.equal(tableau.total,2,'un seul joueur par UID')
    local ligne=(tableau.rows or {})[tableau.myRank]
    T.equal(ligne and ligne.cells[3],0,'aucune élimination héritée de l’inscription précédente')
    s.verifier('changement d’adresse')
end

for _,point in ipairs({'casier','sélection','accessoires'}) do
    local m,s=ouvrir()
    s.entrer(7)
    s.placer(7,s.carte.radius+2)
    s.point=point
    m:vider()
    m:natif('gf_inventory:selectionChanged',7)
    T.check(s.suspendu,'premier choix en attente '..point)
    s.choix='appistol'
    m:natif('gf_inventory:selectionChanged',7)
    local armes=m:recus('gf_core:updateWeapons',7)
    T.equal(#armes,1,'le second choix est immédiatement remis '..point)
    T.equal(((((armes[1] or {})[1] or {})[1] or {}).name),'WEAPON_APPISTOL','bonne sélection '..point)
    m:avancer(910)
    T.check(s.retour,'fin de la lecture du premier choix '..point)
    T.equal(#m:recus('gf_core:updateWeapons',7),1,'le premier choix ne remplace pas le second '..point)
    s.verifier('deux choix, '..point)
end

-- Une annonce de mort peut arriver avant la santé à zéro. L'ordre
-- d'entrée du mode ne doit pas annuler la relecture déjà prévue par le cœur.
for _,etape in ipairs({'registre','casier'}) do
    for _,issue in ipairs({'mort','refus','sortie'}) do
        local m,s=ouvrir()
        local titre=etape..', '..issue
        if etape=='registre' then
            s.panne=true
            m:natif('onResourceStop','gf_db')
        else
            s.point='casier'
        end
        m:vider()
        s.entrer(7)
        m:avancer(etape=='casier' and 800 or 6100)
        T.equal(#m:recus('gf_core:spawn',7),0,'l’entrée attend '..titre)
        m:client(7,'baseevents:onPlayerDied')
        if issue~='refus' then m.joueurs[7].sante=0 end
        if etape=='registre' then
            m:avancer(75)
            s.panne=false
            s.rouvrir(7)
        end
        m:avancer(120)
        T.equal(#m:recus('gf_core:spawn',7),0,'attendre le verdict du cœur '..titre)
        if issue=='sortie' then
            assert(m:mode(7,'lobby'))
            m:vider()
        end
        m:avancer(4500)
        T.equal(#m:emis('gf:playerKilled'),issue=='mort' and 1 or 0,'une mort uniquement si confirmée '..titre)
        T.equal(#m:emis('gf:modeKill'),issue=='mort' and 1 or 0,'cohérence du bilan '..titre)
        T.equal(#m:recus('gf_core:spawn',7),issue=='sortie' and 0 or 1,'un seul retour en jeu '..titre)
        s.verifier(titre)
    end
end

-- Une mort signalée sur la carte précédente n'appartient jamais à la
-- suivante. La préparation du second joueur peut attendre le premier.
for _,cas in ipairs({'immédiat','retard','réouverture'}) do
    local m,s=ouvrir()
    s.entrer(7)
    s.entrer(31)
    m:avancer(6100)
    m:vider()
    for _,src in ipairs({7,31}) do
        m:client(src,'baseevents:onPlayerDied')
        T.equal(m:exporte('gf_core','IsDeathPending',src),true,'annonce avant rotation '..cas)
        m.joueurs[src].sante=0
    end
    if cas=='retard' then s.premier,s.point=true,'casier' end
    if cas=='réouverture' then
        s.panne=true
        m:natif('onResourceStop','gf_db')
    end
    local tourner=coroutine.wrap(function() s.commandes.nextmap(0,{}) end)
    local delai=tourner()
    if cas=='réouverture' then
        m:avancer(300)
        s.panne=false
        s.rouvrir(31)
        s.rouvrir(7)
    end
    if cas=='retard' then
        T.equal(delai,900,'premier casier suspendu')
        m:avancer(900)
        tourner()
    end
    m:avancer(300)
    T.equal(#m:emis('gf:modeKill'),0,'aucun décès reporté dans les scores '..cas)
    T.equal(#m:emis('gf:playerKilled'),0,'aucun ancien décès dans la nouvelle manche '..cas)
    for _,src in ipairs({7,31}) do
        T.equal(#m:recus('gf_core:spawn',src),1,'une apparition sur la bonne carte '..cas)
        T.equal(m:exporte('gf_core','IsDeathPending',src),false,'ancienne vérification annulée '..cas)
    end
    s.commandes.endgame(0,{})
    local bilan=(m:emis('gf:matchResults')[1] or {})[1] or {}
    T.equal(#(bilan.rows or {}),2,'podium de la seconde carte '..cas)
    for _,ligne in ipairs(bilan.rows or {}) do T.equal(ligne.deaths,0,'aucun décès au podium '..cas) end
    s.verifier('vie précédente '..cas)
end

for _,mort in ipairs({true,false}) do
    local m,s=ouvrir()
    s.uid[19]=99
    m:joueur(19)
    s.premier,s.point=true,'casier'
    s.entrer(19)
    m:avancer(800)
    m:client(19,'baseevents:onPlayerDied')
    T.equal(m:exporte('gf_core','IsDeathPending',19),true,'annonce avant la première vie')
    if mort then m.joueurs[19].sante=0 end
    s.panne=true
    m:natif('onResourceStop','gf_db')
    m:avancer(300)
    s.panne=false
    s.rouvrir(19)
    m:avancer(4500)
    T.equal(m:exporte('gf_core','IsDeathPending',19),false,'relecture terminée même avant la première vie')
    T.equal(#m:emis('gf:playerKilled'),mort and 1 or 0,'verdict avant la première apparition')
    T.equal(#m:recus('gf_core:spawn',19),1,'une première apparition')
    s.verifier('entrée directe sans ancienne vie')
end

do
    local m,s=ouvrir()
    s.entrer(7)
    m:avancer(6100)
    m:client(7,'baseevents:onPlayerDied')
    T.equal(m:exporte('gf_core','CloseLife',7),false,'aucun appelant')
    m.appelant='gf_attack'
    T.equal(m:exporte('gf_core','CloseLife',7),false,'aucune clôture par un autre mode')
    m.appelant='gf_redzone'
    T.equal(m:exporte('gf_core','CloseLife',31),false,'la vie du lobby est indépendante')
    T.equal(m:exporte('gf_core','CloseLife',999),false,'aucune visite')
    m.appelant=nil
    T.equal(m:exporte('gf_core','IsDeathPending',7),true,'aucune vérification perdue')
    m.joueurs[7].sante=0
    m:avancer(300)
    T.equal(#m:emis('gf:playerKilled'),1,'le décès confirmé reste traité')
    s.verifier('clôture par le seul mode en cours')
end

-- L'annonce réseau de la vie précédente peut suivre l'ordre de la nouvelle
-- carte. Le moteur expose encore l'ancienne santé pendant cet intervalle.
for _,cas in ipairs({'constat','annonce','en attente','sans annonce'}) do
    local m,s=ouvrir()
    s.entrer(7)
    m:avancer(9100)
    if cas=='en attente' then m:client(7,'baseevents:onPlayerDied') end
    m.joueurs[7].sante=0
    if cas=='annonce' then m:client(7,'baseevents:onPlayerDied') end
    if cas=='constat' then m:avancer(1100) end
    T.equal(#m:emis('gf:playerKilled'),(cas=='constat' or cas=='annonce') and 1 or 0,'ancienne vie '..cas)
    m:vider()
    s.commandes.nextmap(0,{})
    m:avancer(10)
    m:client(7,'baseevents:onPlayerDied')
    m:client(7,'baseevents:onPlayerKilled')
    m.joueurs[7].sante=200
    m:avancer(3500)
    T.equal(#m:emis('gf:playerKilled'),0,'annonce tardive ignorée '..cas)
    T.equal(#m:emis('gf:modeKill'),0,'aucun score tardif '..cas)
    T.equal(#m:recus('gf_core:spawn',7),1,'une apparition à la rotation '..cas)
    s.commandes.endgame(0,{})
    local resultat=(m:emis('gf:matchResults')[1] or {})[1] or {}
    T.equal(((resultat.rows or {})[1] or {}).deaths,0,'podium sans ancienne mort '..cas)
    s.verifier('annonce tardive '..cas)
end

do
    local m,s=ouvrir()
    s.entrer(7)
    m:avancer(3100)
    s.commandes.nextmap(0,{})
    -- Rendre observable le retour sur la nouvelle carte. Le simulateur ne
    -- déplace pas le personnage automatiquement lors d'un envoi au client.
    local envois=m:recus('gf_core:spawn',7)
    local ordre=envois[#envois][1]
    local pos=m.joueurs[7].pos
    pos.x,pos.y,pos.z=ordre.x,ordre.y,ordre.z
    m:avancer(1100)
    m:vider()
    m.joueurs[7].sante=0
    m:client(7,'baseevents:onPlayerDied')
    T.equal(#m:emis('gf:modeKill'),1,'une nouvelle mort après vie confirmée')
    s.verifier('mort de la nouvelle vie')
end

for _,cas in ipairs({'vue','rejouée'}) do
    local m,s=ouvrir()
    s.entrer(7)
    if cas=='vue' then
        local envois=m:recus('gf_core:spawn',7)
        local pos=envois[#envois][1]
        m.joueurs[7].pos.x,m.joueurs[7].pos.y,m.joueurs[7].pos.z=pos.x,pos.y,pos.z
    end
    m:avancer(3100)
    local avant=#m:recus('gf_core:spawn',7)
    m:client(7,'gf_core:ready')
    T.equal(#m:recus('gf_core:spawn',7)-avant,cas=='vue' and 0 or 1,'première carte '..cas)
    m:avancer(3100)
    m:vider()
    s.commandes.nextmap(0,{})
    m:avancer(3100)
    m:client(7,'gf_core:ready')
    T.equal(#m:recus('gf_core:spawn',7),1,'pas de second rejeu après rotation '..cas)
    s.verifier('rappel après rotation '..cas)
end

for _,seul in ipairs({true,false}) do
    local m,s=ouvrir()
    if not seul then s.entrer(31) end
    m:avancer(3100)
    s.point='casier'
    m:vider()
    s.entrer(7)
    m:client(7,'gf_core:ready')
    T.equal(#m:recus('gf_core:spawn',7),0,'le lobby ne peut plus réapparaître')
    m:avancer(910)
    local envois=m:recus('gf_core:spawn',7)
    local opts=(envois[1] or {})[1] or {}
    T.equal(#envois,1,'une apparition après la lecture')
    T.equal(opts.protected,false,'joueur dans la partie')
    T.equal(((opts.weapons or {})[1] or {}).name,'WEAPON_DBCARROT','casier du joueur')
    T.equal(#m:recus('gf_ui:announce',7),1,'annonce du mode')
    s.verifier('rappel pendant la lecture')
end

dofile('server-data/resources/[sol]/gf_core/shot_validation.lua')
for _,cas in ipairs({'tireur','cible','après'}) do
    local m,s=ouvrir()
    m.configs.gf_redzone.Zones={m.configs.gf_redzone.Zones[1]}
    s.entrer(7)
    s.placer(7,0)
    m:avancer(9100)
    m:vider()
    s.point='casier'
    local tourner=coroutine.wrap(function() s.commandes.nextmap(0,{}) end)
    T.equal(tourner(),900,'casier retardé pour le test de tir '..cas)
    s.entrer(31)
    s.placer(31,0)
    local function finir()
        m:avancer(900)
        tourner()
        s.placer(7,0)
    end
    if cas=='après' then finir() end
    local tireur,cible=7,31
    if cas=='cible' then tireur,cible=31,7 end
    m:toucher(tireur,cible,ShotValidation.joaat('WEAPON_DBCARROT'))
    local touche=(m:emis('gf:hit')[1] or {})[1] or {}
    T.equal(touche.accepted,cas=='après','dégâts et apparition '..cas)
    if cas~='cible' then
        m.joueurs[31].sante=0
        m:client(31,'baseevents:onPlayerDied')
        local bilan=(m:emis('gf:modeKill')[1] or {})[1] or {}
        T.equal(bilan.killer and bilan.killer.uid or false,cas=='après' and 31 or false,'élimination '..cas)
    end
    if cas~='après' then finir() end
    s.commandes.endgame(0,{})
    local resultat=(m:emis('gf:matchResults')[1] or {})[1] or {}
    local total=0
    for _,ligne in ipairs(resultat.rows or {}) do total=total+ligne.kills end
    T.equal(total,cas=='après' and 1 or 0,'éliminations au podium '..cas)
    s.verifier('dégâts et apparition '..cas)
end

for _,signal in ipairs({'constat','annonce'}) do
    local m,s=ouvrir()
    m.configs.gf_redzone.Zones={m.configs.gf_redzone.Zones[1]}
    s.entrer(7)
    s.entrer(31)
    s.placer(7,0)
    s.placer(31,0)
    m:avancer(9100)
    m:toucher(7,31,ShotValidation.joaat('WEAPON_DBCARROT'))
    T.equal(m:emis('gf:hit')[1][1].accepted,true,'tir de la première carte '..signal)
    m:vider()
    s.panne=true
    m:natif('onResourceStop','gf_db')
    s.commandes.nextmap(0,{})
    m.joueurs[31].sante=0
    if signal=='annonce' then m:client(31,'baseevents:onPlayerDied') end
    m:avancer(1100)
    T.equal(#m:emis('gf:playerKilled'),0,'ancienne mort pendant la coupure '..signal)
    T.equal(#m:emis('gf:modeKill'),0,'ancien tir pendant la coupure '..signal)
    s.panne=false
    s.rouvrir(31)
    s.rouvrir(7)
    m:avancer(10)
    m.joueurs[31].sante=200
    m:avancer(1600)
    T.equal(#m:recus('gf_core:spawn',31),1,'retour après rotation hors ligne '..signal)
    s.commandes.endgame(0,{})
    local resultat=(m:emis('gf:matchResults')[1] or {})[1] or {}
    T.equal(#(resultat.rows or {}),2,'deux présents après reprise '..signal)
    for _,ligne in ipairs(resultat.rows or {}) do
        T.equal(ligne.deaths+ligne.kills,0,'aucun score de la vie précédente '..signal)
    end
    s.verifier('panne entre les cartes '..signal)
end

for _,cas in ipairs({'départ','sans événement','sortie','nouvelle visite','incertaine'}) do
    local m,s=ouvrir()
    s.entrer(7)
    s.entrer(31)
    s.absents[7],s.uid[7]=true,nil
    s.uid[19],s.jetons[19]=31,'nouvelle visite'
    s.ajouter(19)
    m:vider()
    s.entrer(19)
    T.equal(#m:recus('gf_core:spawn',19),0,'l’ancienne présence reste incertaine '..cas)
    m:avancer(100)
    if cas=='sortie' then
        assert(m:mode(19,'lobby'))
        m:vider()
    elseif cas=='nouvelle visite' then
        s.jetons[19]='nouvelle entrée'
        m:vider()
    end
    if cas=='départ' then m:quitter(7)
    elseif cas~='incertaine' then m.joueurs[7].present=false end
    m:avancer(10000)
    local inscrit=cas=='départ' or cas=='sans événement'
    T.equal(#m:recus('gf_redzone:map',19),inscrit and 1 or 0,'carte après changement d’adresse '..cas)
    if cas~='incertaine' then
        T.equal(#m:recus('gf_core:spawn',19),inscrit and 1 or 0,'apparition après changement d’adresse '..cas)
    else
        T.equal(m:exporte('gf_core','GetMode',19),'lobby','retour propre si la première présence reste incertaine')
    end
    s.commandes.endgame(0,{})
    local resultat=(m:emis('gf:matchResults')[1] or {})[1] or {}
    T.equal(#(resultat.rows or {}),inscrit and 2 or 1,'effectif à la fin '..cas)
    s.verifier('ancienne adresse libérée en retard '..cas)
end

-- Aucun état de rotation ne doit survivre dans le lobby, que la surveillance
-- des morts en partie ignore.
do
    local m,s=ouvrir()
    s.entrer(7)
    m:avancer(9100)
    s.commandes.nextmap(0,{})
    assert(m:mode(7,'lobby'))
    m:avancer(3100)
    m:vider()
    m.joueurs[7].sante=0
    m:client(7,'baseevents:onPlayerDied')
    m:avancer(2100)
    T.equal(#m:recus('gf_core:spawn',7),1,'le lobby continue à recevoir ses morts')
    s.verifier('sortie après rotation')
end

do
    local m,s=ouvrir()
    s.entrer(7)
    m:avancer(9100)
    m.appelant='gf_redzone'
    for _,v in ipairs({
        {compte='fivem:500031',uid=31,jeton='autre'},
        {compte='fivem:500007',uid=31,jeton='visite'},
        {compte='fivem:500031',uid=7,jeton='visite'},
    }) do
        T.equal(m:exporte('gf_core','CloseLife',7,v),false,'la fiche complète est requise')
    end
    m.appelant=nil
    m.joueurs[7].sante=0
    m:client(7,'baseevents:onPlayerDied')
    T.equal(#m:emis('gf:modeKill'),1,'la bonne visite est restée en partie')
    s.verifier('fiche de clôture')
end

do
    local m,s=ouvrir()
    s.entrer(7)
    s.entrer(31)
    s.absents[7],s.uid[7]=true,nil
    s.uid[19],s.jetons[19]=31,'nouvelle visite'
    s.ajouter(19)
    m:vider()
    s.entrer(19)
    s.absents[19]=true
    m:avancer(400)
    s.absents[19],m.joueurs[7].present=nil,false
    m:avancer(1500)
    T.equal(#m:recus('gf_redzone:map',19),1,'une lecture indisponible ne perd pas la nouvelle demande')
    T.equal(#m:recus('gf_core:spawn',19),1,'la demande reprend une fois sur la même visite')
    s.verifier('relecture de la nouvelle demande')
end

for _,cas in ipairs({'tir','attente','mort','coupure','casier'}) do
    local m,s=ouvrir()
    s.entrer(31)
    s.entrer(7)
    s.placer(31,0)
    s.placer(7,0)
    m:avancer(9100)
    m:vider()
    m:toucher(31,7,ShotValidation.joaat('WEAPON_DBCARROT'))
    T.equal(m:emis('gf:hit')[1][1].accepted,true,'tir avant le rappel '..cas)
    if cas=='attente' then
        m:client(7,'baseevents:onPlayerDied')
    elseif cas~='tir' then
        m.joueurs[7].sante=0
        m:client(7,'baseevents:onPlayerDied')
    end
    if cas=='coupure' then
        s.panne=true
        m:natif('onResourceStop','gf_db')
    elseif cas=='casier' then
        s.choix='appistol'
        s.point='casier'
        m:avancer(3010)
    end
    m:client(7,'gf_core:ready')
    T.equal(#m:recus('gf_core:spawn',7),0,'rappel sans effet en combat '..cas)
    if cas=='attente' then T.equal(m:exporte('gf_core','IsDeathPending',7),true,'vérification de santé conservée') end
    if cas=='coupure' then
        s.panne=false
        s.rouvrir(31)
        s.rouvrir(7)
    end
    m.joueurs[7].sante=0
    if cas=='tir' then m:client(7,'baseevents:onPlayerDied') end
    m:avancer(4000)
    local bilan=(m:emis('gf:modeKill')[1] or {})[1] or {}
    T.equal(#m:emis('gf:modeKill'),1,'une mort avec rappel '..cas)
    T.equal(bilan.killer and bilan.killer.uid,7,'tir conservé '..cas)
    T.equal(#m:recus('gf_redzone:heal',31),1,'un soin avec rappel '..cas)
    local envois=m:recus('gf_core:spawn',7)
    T.equal(#envois,1,'un retour effectif après rappel '..cas)
    if cas=='casier' then
        local options=(envois[1] or {})[1] or {}
        T.equal(((options.weapons or {})[1] or {}).name,'WEAPON_APPISTOL','le rappel ne restitue pas l’ancien casier')
    end
    s.verifier('rejeu en combat '..cas)
end

for _,cas in ipairs({'nouveau','surveillance','tir','tireur','même personnage','sans surveillance'}) do
    local m,s=ouvrir()
    m.configs.gf_redzone.Zones={m.configs.gf_redzone.Zones[1]}
    if cas=='sans surveillance' then m.configs.gf_core.DeathWatch.enabled=false end
    s.entrer(7)
    s.entrer(31)
    m:avancer(9100)
    m:vider()
    s.commandes.nextmap(0,{})
    local ordre=m:recus('gf_core:spawn',7)[1][1]
    local j=m.joueurs[7]
    if cas~='même personnage' and cas~='tir' and cas~='tireur' then j.ped=1207 end
    j.pos.x,j.pos.y,j.pos.z=ordre.x,ordre.y,ordre.z
    m:avancer(10)
    if cas=='tir' or cas=='tireur' then
        s.placer(7,0)
        s.placer(31,0)
        local a,b=31,7
        if cas=='tireur' then a,b=7,31 end
        m:toucher(a,b,ShotValidation.joaat('WEAPON_DBCARROT'))
        T.equal(m:emis('gf:hit')[1][1].accepted,true,'tir avant le premier échantillon')
    end
    j.sante=0
    if cas~='surveillance' then m:client(7,'baseevents:onPlayerDied') end
    m:avancer(15000)
    T.equal(#m:emis('gf:playerKilled'),1,'mort avant le premier échantillon '..cas)
    T.equal(#m:emis('gf:modeKill'),1,'score avant le premier échantillon '..cas)
    T.equal(#m:recus('gf_core:spawn',7),2,'retour après la mort immédiate '..cas)
    T.equal(#m:recus('gf_redzone:heal',31),cas=='tir' and 1 or 0,'soin du tireur '..cas)
    s.verifier('premier échantillon '..cas)
end

for _,delai in ipairs({10,450,1900}) do
    for _,surveiller in ipairs({true,false}) do
        local m,s=ouvrir()
        m.configs.gf_core.DeathWatch.enabled=surveiller
        s.entrer(7)
        m:avancer(9100)
        m:vider()
        s.commandes.nextmap(0,{})
        m:avancer(delai)
        m.joueurs[7].sante=0
        m:client(7,'baseevents:onPlayerDied')
        m:avancer(100)
        m.joueurs[7].sante=200
        m:avancer(4300)
        T.equal(#m:emis('gf:modeKill'),0,'ancienne position inchangée '..delai..' '..tostring(surveiller))
        T.equal(#m:recus('gf_core:spawn',7),1,'aucun rejeu sans nouvelle vie '..delai..' '..tostring(surveiller))
        s.verifier('ancienne position')
    end
end

for _,annonce in ipairs({true,false}) do
    local m,s=ouvrir()
    s.entrer(7)
    m:avancer(9100)
    m.joueurs[7].sante=0
    if annonce then m:client(7,'baseevents:onPlayerDied') else m:avancer(1100) end
    T.equal(#m:emis('gf:playerKilled'),1,'décès avant changement de carte')
    m.configs.gf_core.DeathWatch.enabled=false
    m:vider()
    s.commandes.nextmap(0,{})
    local ordre=m:recus('gf_core:spawn',7)[1][1]
    local j=m.joueurs[7]
    j.ped,j.sante=1207,200
    j.pos.x,j.pos.y,j.pos.z=ordre.x,ordre.y,ordre.z
    m:avancer(10)
    j.sante=0
    m:client(7,'baseevents:onPlayerDied')
    m:client(7,'baseevents:onPlayerDied')
    m:avancer(4100)
    T.equal(#m:emis('gf:modeKill'),1,'vie suivante confirmée sans doublon '..tostring(annonce))
    T.equal(#m:recus('gf_core:spawn',7),2,'une seule réapparition sur la nouvelle carte')
    s.verifier('deux décès de deux personnages')
end

for _,cas in ipairs({'rotation','annonce'}) do
    local m,s=ouvrir()
    s.entrer(7)
    s.entrer(31)
    m:avancer(9100)
    m:vider()
    local j=m.joueurs[7]
    j.positionEnErreur=cas=='rotation'
    local ok=pcall(s.commandes.nextmap,0,{})
    j.positionEnErreur=cas=='annonce'
    m:client(7,'baseevents:onPlayerDied')
    j.positionEnErreur=nil
    m:avancer(6100)
    T.check(ok,'rotation sans coordonnées '..cas)
    for _,src in ipairs({7,31}) do
        T.equal(#m:recus('gf_core:spawn',src),1,'une apparition malgré la position indisponible '..cas)
    end
    T.equal(#m:emis('gf:modeKill'),0,'aucune attribution si la position est indisponible '..cas)
    s.verifier('position indisponible '..cas)
end

for _,delai in ipairs({10,1550}) do
    local m,s=ouvrir()
    m.configs.gf_redzone.Zones={m.configs.gf_redzone.Zones[1]}
    s.entrer(7)
    local ordres=m:recus('gf_core:spawn',7)
    local c,o=s.carte.center,ordres[#ordres][1]
    local j=m.joueurs[7]
    j.pos.x,j.pos.y,j.pos.z=c.x+(o.x-c.x)*0.45,c.y+(o.y-c.y)*0.45,o.z
    m:avancer(9100)
    j.sante=0
    if delai==1550 then m:client(7,'baseevents:onPlayerDied') end
    m:vider()
    s.commandes.nextmap(0,{})
    m:avancer(delai)
    j.pos.x=j.pos.x+0.2
    m:client(7,'baseevents:onPlayerDied')
    j.sante=200
    m:avancer(4100)
    T.equal(#m:emis('gf:modeKill'),0,'une dérive minime ne prouve pas une nouvelle vie')
    T.equal(#m:recus('gf_core:spawn',7),1,'aucune apparition de plus si petit déplacement')
    s.verifier('corps en mouvement')
end

for _,cas in ipairs({'vie à zéro','touche ancienne','tireur'}) do
    local m,s=ouvrir()
    s.entrer(31)
    s.entrer(7)
    local j=m.joueurs[7]
    local ordres=m:recus('gf_core:spawn',7)
    local o=ordres[#ordres][1]
    j.ped=0
    m:avancer(3100)
    j.ped=1007
    j.pos.x,j.pos.y,j.pos.z=o.x,o.y,o.z
    m:avancer(750)
    s.placer(7,0)
    s.placer(31,0)
    m:avancer(6000)
    m:vider()
    if cas=='vie à zéro' then
        j.sante=0
    else
        local tireur,cible=31,7
        if cas=='tireur' then tireur,cible=7,31 end
        m:toucher(tireur,cible,ShotValidation.joaat('WEAPON_DBCARROT'))
        T.equal(m:emis('gf:hit')[1][1].accepted,true,'preuve du combat '..cas)
        m.joueurs[cible].sante=125
        m:avancer(10010)
    end
    m:client(7,'gf_core:ready')
    T.equal(#m:recus('gf_core:spawn',7),0,'rappel sans soin '..cas)
    if cas=='vie à zéro' then
        m:client(7,'baseevents:onPlayerDied')
        T.equal(#m:emis('gf:modeKill'),1,'le décès reste observable')
    end
    s.verifier('première position manquée '..cas)
end

-- Sur une carte réutilisée, le tirage peut replacer le même personnage au
-- même endroit. Une vie observée après la livraison doit alors suffire.
for _,cas in ipairs({'proche','identique','déplacement','rapide','décalage','position voisine','coordonnées absentes','personnage absent'}) do
    for _,surveiller in ipairs({true,false}) do
        local m,s=ouvrir()
        m.configs.gf_core.DeathWatch.enabled=surveiller
        m.configs.gf_redzone.Zones={m.configs.gf_redzone.Zones[1]}
        math.randomseed(cas=='identique' and 1 or 6)
        s.entrer(7)
        local j=m.joueurs[7]
        local function placer()
            local liste=m:recus('gf_core:spawn',7)
            local o=liste[#liste][1]
            j.pos.x,j.pos.y,j.pos.z=o.x,o.y,o.z
        end
        placer()
        m:avancer(9100)
        local vivant=cas~='personnage absent' and cas~='coordonnées absentes'
        if cas=='décalage' then j.sante=125 end
        if not vivant then
            j.sante=0
            m:client(7,'baseevents:onPlayerDied')
            T.equal(#m:emis('gf:modeKill'),1,'décès avant le défaut de lecture '..cas)
        end
        local ped=j.ped
        if cas=='coordonnées absentes' then j.positionEnErreur=true end
        if cas=='personnage absent' then j.ped=0 end
        m:vider()
        if cas=='identique' then math.randomseed(1) end
        s.commandes.nextmap(0,{})
        j.ped,j.positionEnErreur=ped,nil
        if vivant then
            placer()
            if cas=='décalage' then j.sante,j.pos.x=200,j.pos.x+0.3 end
            if cas=='position voisine' then j.pos.x=j.pos.x+0.6 end
            m:avancer(1000)
            if cas=='déplacement' then j.pos.x=j.pos.x+8 end
            m:avancer(cas=='rapide' and 100 or 8100)
            j.sante=0
        else
            m:avancer(10)
        end
        m:client(7,'baseevents:onPlayerDied')
        if not vivant then j.sante=200 end
        m:avancer(15000)
        local titre=cas..', surveillance '..tostring(surveiller)
        T.equal(#m:emis('gf:modeKill'),vivant and 1 or 0,'bon décès après rotation '..titre)
        T.equal(#m:recus('gf_core:spawn',7),vivant and 2 or 1,'nombre de rappels '..titre)
        s.verifier(titre)
    end
end

-- Le premier relevé de la nouvelle vie peut précéder la fin du délai
-- de fondu. Le joueur aura déjà quitté le point lors du contrôle suivant.
for _,graine in ipairs({1,6,7}) do
    for _,surveiller in ipairs({true,false}) do
        for _,delai in ipairs({400,1200}) do
            local m,s=ouvrir()
            m.configs.gf_core.DeathWatch.enabled=surveiller
            m.configs.gf_redzone.Zones={m.configs.gf_redzone.Zones[1]}
            math.randomseed(graine)
            s.entrer(7)
            local j=m.joueurs[7]
            local deja=m:recus('gf_core:spawn',7)
            local o=deja[#deja][1]
            j.pos.x,j.pos.y,j.pos.z=o.x,o.y,o.z
            m:avancer(9100)
            m:vider()
            if graine==1 then math.randomseed(1) end
            s.commandes.nextmap(0,{})
            local n=m:recus('gf_core:spawn',7)[1][1]
            m:avancer(delai)
            j.pos.x,j.pos.y,j.pos.z=n.x,n.y,n.z
            m:avancer(400)
            for i=1,40 do
                m:avancer(100)
                j.pos.x=n.x+0.15*i
            end
            m:avancer(4300)
            j.sante=0
            m:client(7,'baseevents:onPlayerDied')
            m:avancer(15100)
            local titre='départ à pied, graine '..graine..' '..delai..' ms '..tostring(surveiller)
            T.equal(#m:emis('gf:modeKill'),1,'décès après arrivée '..titre)
            T.equal(#m:recus('gf_core:spawn',7),2,'rappel après arrivée '..titre)
            s.verifier(titre)
        end
    end
end

for _,graine in ipairs({1,6,7}) do
    for _,annonce in ipairs({true,false}) do
        for _,surveiller in ipairs({true,false}) do
            for _,delai in ipairs({251,260,450,1250}) do
                local m,s=ouvrir()
                m.configs.gf_core.DeathWatch.enabled=surveiller
                m.configs.gf_redzone.Zones={m.configs.gf_redzone.Zones[1]}
                math.randomseed(graine)
                s.entrer(7)
                local j=m.joueurs[7]
                local function placer()
                    local liste=m:recus('gf_core:spawn',7)
                    local o=liste[#liste][1]
                    j.pos.x,j.pos.y,j.pos.z=o.x,o.y,o.z
                end
                placer()
                m:avancer(9100)
                j.sante=125
                if annonce then
                    m:client(7,'baseevents:onPlayerDied')
                    T.equal(m:exporte('gf_core','IsDeathPending',7),true,'anciennes blessures à confirmer')
                end
                m:vider()
                s.commandes.nextmap(0,{})
                if delai==260 then
                    m:avancer(100)
                    j.pos.x=j.pos.x-0.02 -- une foulée pendant le fondu
                    m:avancer(160)
                else
                    m:avancer(delai)
                end
                j.sante=0
                m:client(7,'baseevents:onPlayerDied')
                m:avancer(100)
                placer()
                j.sante=200
                m:avancer(5100)
                local titre='ancienne position proche, graine '..graine..', '..delai..' ms, '..tostring(annonce)..' '..tostring(surveiller)
                T.equal(#m:emis('gf:modeKill'),0,'aucun décès en transit '..titre)
                T.equal(#m:recus('gf_core:spawn',7),1,'une apparition '..titre)
                s.verifier(titre)
            end
        end
    end
end

for _,surveiller in ipairs({true,false}) do
    for _,cas in ipairs({'déjà parti','sol ajusté'}) do
        local m,s=ouvrir()
        m.configs.gf_core.DeathWatch.enabled=surveiller
        m.configs.gf_redzone.Zones={m.configs.gf_redzone.Zones[1]}
        math.randomseed(1)
        s.entrer(7)
        local j=m.joueurs[7]
        s.placer(7,0)
        m:avancer(9100)
        m:vider()
        s.commandes.nextmap(0,{})
        m:avancer(400)
        local o=m:recus('gf_core:spawn',7)[1][1]
        j.pos.x,j.pos.y,j.pos.z=o.x,o.y,o.z+(cas=='sol ajusté' and 6 or 0)
        m:avancer(1600)
        if cas=='déjà parti' then j.pos.x=j.pos.x+8 end
        m:avancer(7100)
        j.sante=0
        m:client(7,'baseevents:onPlayerDied')
        m:avancer(4100)
        local titre=cas..', surveillance '..tostring(surveiller)
        T.equal(#m:emis('gf:modeKill'),1,'décès après arrivée à 400 ms, '..titre)
        T.equal(#m:recus('gf_core:spawn',7),2,'rappel après arrivée à 400 ms, '..titre)
        s.verifier(titre)
    end
end

do
    local m,s=ouvrir()
    s.entrer(7)
    s.entrer(31)
    m:avancer(4100)
    s.placer(31,0)
    s.placer(7,0)
    m.joueurs[7].positionEnErreur=true
    m:avancer(510)
    T.equal(m:exporte('gf_redzone','AllowDamage',31,7),false,'cible sans position')
    T.equal(m:exporte('gf_redzone','CanChangeWeapons',7),false,'aucun changement sans position')
    m.joueurs[7].positionEnErreur=nil
    m:avancer(510)
    T.equal(m:exporte('gf_redzone','AllowDamage',31,7),true,'retour des positions')
    s.verifier('échantillonnage interrompu')
end

T.finish('Visites en Redzone')
