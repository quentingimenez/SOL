-- Trajectoires complètes, avec les gestionnaires réels des deux ressources.
local T = dofile('tests/lua/lib/assert.lua')
local M = dofile('tests/lua/lib/monde.lua')

local function monde()
    return M.nouveau({'gf_core','gf_attack'}, { config = {
        gf_attack = function(c) c.WinRounds = 1 end,
    } })
end

local function lancer(m, premier, n, force)
    local groupes = {}
    for id = premier, premier + n - 1 do
        m:joueur(id)
        m:mode(id, 'lobby')
        groupes[#groupes + 1] = {id}
    end
    assert(m:exporte('gf_attack','PrepareMatch',groupes,'secours_1',force))
    for _,g in ipairs(groupes) do assert(m:mode(g[1], 'attack')) end
    m:avancer(1000)
end

local function sortir(m, premier, n)
    for id = premier, premier + n - 1 do m:quitter(id) end
    m:avancer(1000)
end

local function cycle(m)
    local types = {}
    for _,e in ipairs(m.evenements) do
        if e.nom:match('^gf:match') then
            local d = e.args[1]
            types[#types + 1] = e.nom:sub(9) .. d.instance
        end
    end
    return table.concat(types, ' ')
end

for _,delai in ipairs({0, 13000}) do
    local m = monde()
    lancer(m,1,20,false)
    m:avancer(delai)
    sortir(m,1,20)
    lancer(m,101,20,false)
    T.equal(cycle(m),'Started101 Aborted101 Started101','monde réutilisé après départ en sélection ou placement')
    m:natif('onResourceStop','gf_attack')
    m:natif('onResourceStop','gf_core')
    T.equal(cycle(m),'Started101 Aborted101 Started101 Aborted101','arrêts successifs')
    T.equal(table.concat(m.erreurs,' '),'','aucune erreur de script')
end

do
    local m = monde()
    lancer(m,1,2,true)
    lancer(m,101,20,false)
    m:avancer(26000)
    local tableaux = m:recus('gf_ui:scoreboard', 2)
    local enVie = 0
    for _, donnee in ipairs(tableaux) do
        for _, ligne in ipairs(donnee[1] and donnee[1].rows or {}) do
            if ligne.cells[5] == 'En vie' then enVie = enVie + 1 end
        end
    end
    T.check(enVie >= 2, 'les joueurs vivants figurent au classement')
    m:natif('gf:playerKilled',1,2,0,'attack')
    sortir(m,1,2)
    T.equal(cycle(m),'Started101 Started102 Ended101 Results101','aucun abandon après clôture')
    for _,nom in ipairs({'gf:matchStarted','gf:modeKill','gf:roundEnded','gf:matchEnded','gf:matchResults'}) do
        local d = (m:emis(nom)[1] or {})[1] or {}
        T.equal(d.forced,true,nom .. ' en essai')
        T.equal(d.instance,101,nom .. ' dans la bonne instance')
    end
    local fin = m:emis('gf:matchEnded')[1][1]
    T.equal(#fin.participants,2,'les deux inscrits restent dans le bilan avant leur départ')
    for _,p in ipairs(fin.participants) do
        T.equal(p.src,nil,'aucune adresse dans le résultat')
        T.equal(p.compte,'fivem:'..(100000+p.uid),'UID et compte dans la même inscription')
    end
    for _, envoi in ipairs(m:recus('gf_ui:match_results', 2)) do
        if envoi[1] then
            local mien = 0
            for _, ligne in ipairs(envoi[1].rows) do
                T.check(not ligne.compte and not ligne.jeton and not ligne.route,'identité privée absente du tableau')
                if ligne.mine then mien=mien+1 end
            end
            T.equal(mien,1,'une ligne pour le joueur')
        end
    end
    T.check(#m:recus('gf_ui:match_results', 2)>0,'bilan remis à la bonne adresse')
    local public = ((m:emis('gf:matchStarted')[2] or {})[1] or {})
    T.check(not public.forced,'aucun effet sur la partie publique')
    m:natif('onResourceStop','gf_core')
    T.equal(cycle(m),'Started101 Started102 Ended101 Results101 Aborted102','une seule interruption')
    T.equal(table.concat(m.erreurs,' '),'','deux mondes sans erreur')
end

do
    local m = monde()
    for i=1,2 do m:joueur(i) m:mode(i,'attack') end
    assert(m:exporte('gf_attack','StartTestRound',0))
    m:avancer(26000)
    m:natif('gf:playerKilled',1,2,0,'attack')
    for _,nom in ipairs({'gf:matchStarted','gf:modeKill','gf:matchEnded','gf:matchResults'}) do
        T.equal(((m:emis(nom)[1] or {})[1] or {}).forced,true,nom .. ' via la console')
    end
    m:quitter(1)
    m:quitter(2)
    T.equal(#m:emis('gf:matchAborted'),0,'aucun double abandon en mode historique')
end

do
    local m = monde()
    m:joueur(1)
    m:mode(1,'attack')
    m:natif('gf:playerKilled',1,nil,0,'attack')
    m:quitter(1)
    m:joueur(1)
    m:mode(1,'attack')
    m:vider()
    m:avancer(2300)
    T.equal(#m:recus('gf_core:spawn',1),0,'rappel de placement annulé pour le remplaçant')
end

for _, delai in ipairs({9000, 24000}) do
    local m=monde()
    lancer(m,1,20,false)
    m:avancer(delai)
    m:vider()
    m:natif('gf:playerKilled',1,nil,0,'attack')
    m:avancer(2100)
    T.equal(#m:recus('gf_core:spawn',1),1,'mort avant le changement de phase, délai '..delai)
end

for _,lesDeux in ipairs({true,false}) do
    local m=monde()
    lancer(m,1,2,true)
    m:avancer(26000)
    m:vider()
    m:joueur(1)
    if lesDeux then m:joueur(2) end
    m:natif('gf:playerKilled',2,nil,0,'attack')
    T.equal(#m:emis('gf:modeKill'),0,'aucun point après la clôture')
    if lesDeux then
        T.equal(cycle(m),'Aborted101','abandon seul quand les deux visites ont changé')
    else
        local fin = ((m:emis('gf:matchEnded')[1] or {})[1] or {}).participants or {}
        T.equal(#fin,1,'seul le joueur encore inscrit termine')
        T.equal((fin[1] or {}).won,true,'forfait de la visite remplacée avant la mort')
        local bilan = (m:emis('gf:matchResults')[1] or {})[1] or {}
        T.equal(#(bilan.rows or {}),2,'le classement reprend le joueur parti')
    end
    T.equal(#m:emis('gf:participationRetiree'),lesDeux and 2 or 1,'départ sans attendre le tic')
    T.equal(#m.erreurs,0,'fin de manche sans erreur')
end

local function registre(mode, avecIdentifiants)
    local actif, jetons, reprise = true, {}, false
    local function session(src)
        if actif and (not reprise or jetons[src]) then return 'fivem:'..(300+src),jetons[src] or 'initial',src+1000 end
    end
    local db = {Session=session,MemeSession=function(id,compte,j)
        local c, jeton = session(id)
        return actif and c==compte and jeton==j
    end}
    local m=M.nouveau({'gf_core',mode or 'gf_attack'},{
        exports={gf_db=db},
        identifiants=avecIdentifiants and function(id) return { 'fivem:'..(300+id) } end or nil,
    })
    local function suspendre()
        if actif and avecIdentifiants then
            m:natif('onResourceStop', 'gf_db')
            reprise, jetons = true, {}
        end
        actif = false
    end
    return m, suspendre, function(id)
        actif,jetons[id] = true,'reprise'
        m:natif('gf_db:sessionRouverte',id,session(id))
    end
end

do
    local m,suspendre,rouvrir=registre()
    lancer(m,1,20,false)
    m:client(2,'gf_attack:radio',true)
    m:vider()
    suspendre()
    m:avancer(14000)
    T.equal(#m:recus('gf_attack:radioState',2),0,'pas de diffusion sans autorisation du registre')
    T.equal(#m:recus('gf_ui:loadout_close',1),0,'placement suspendu sans visite active')
    T.equal(#m:emis('gf:participationRetiree'),0,'aucune exclusion sur panne du registre')
    rouvrir(1)
    rouvrir(1)
    local canal = m:recus('gf_attack:radioState',1)
    T.equal(#canal,1,'réouverture unique du canal de la même inscription')
    T.equal((canal[1] or {})[1], m:etat(1,'gf_team'), 'la radio reste dans le camp attribué')
    m:avancer(1000)
    T.equal(#m:recus('gf_ui:loadout_close',1),1,'le placement reprend à la réouverture')
    T.equal(#m:recus('gf_ui:loadout_close',2),1,'le reste de l’équipe reste inscrit')
    local retour = m:recus('gf_attack:radioState',2)
    T.equal(#((retour[#retour] or {})[3] or {false}),0,'la voix précédente a expiré pendant la coupure')
    m:vider()
    m:client(2,'gf_attack:radio',true)
    local remis = m:recus('gf_attack:radioState',2)
    T.equal(#remis,1,'réouverture possible du micro avec le jeton initial')
    T.equal((((remis[1] or {})[3] or {})[1] or {}).id,1002,'la voix appartient à l’inscription confirmée')
end

-- Un arrêt réel du registre renouvelle toutes les visites, alors qu'une
-- panne de lecture seule peut rétablir les jetons d'origine.
do
    local m,suspendre,rouvrir=registre(nil,true)
    lancer(m,1,20,false)
    m:client(2,'gf_attack:radio',true)
    m:vider()
    suspendre()
    m:avancer(14000)
    T.equal(#m:recus('gf_ui:loadout_close',1),0,'l’arrêt suspend le placement')
    rouvrir(1)
    m:avancer(1000)
    for id=1,20 do
        T.equal(#m:recus('gf_ui:loadout_close',id),0,'réouverture incomplète, attente du compte '..id)
    end
    for id=2,20 do rouvrir(id) end
    m:avancer(1000)
    for id=1,20 do
        T.equal(#m:recus('gf_ui:loadout_close',id),1,'le placement reprend pour le compte '..id)
    end
    T.equal(#m:emis('gf:participationRetiree'),0,'aucun remplacement sur un arrêt du registre')
    local retour=m:recus('gf_attack:radioState',2)
    T.equal(#((retour[#retour] or {})[3] or {false}),0,'la voix précédente a expiré après arrêt')
    m:vider()
    m:client(2,'gf_attack:radio',true)
    local remis=m:recus('gf_attack:radioState',2)
    T.equal(#remis,1,'réouverture du micro avec le nouveau jeton')
    T.equal((((remis[1] or {})[3] or {})[1] or {}).id,1002,'le canal reprend le même UID')
    T.equal(#m.erreurs,0,'arrêt et réouverture sans erreur')
end

for _, delai in ipairs({0, 26000}) do
    for _, avant in ipairs({false,true}) do
        local m,suspendre,rouvrir=registre()
        lancer(m,1,20,false)
        m:avancer(delai)
        m:vider()
        if avant then suspendre() end
        m:natif('gf:playerKilled',1,nil,0,'attack')
        suspendre()
        m:avancer(3100)
        T.equal(#m:recus('gf_core:spawn',1),0,'rappel suspendu')
        rouvrir(1)
        rouvrir(1)
        m:avancer(3200)
        T.equal(#m:recus('gf_core:spawn',1),1,'reprise unique de la visite, délai '..delai)
        T.equal(#m.erreurs,0,'aucune erreur de script')
        if delai==26000 then
            T.equal(m:etat(1,'gf_alive'),false,'vie synchronisée après réouverture')
        end
        local departs = m:emis('gf:modeKill')
        T.equal(#departs, avant and 0 or 1, 'journal cohérent avec l’admission')
        local liste = m:recus('gf_ui:scoreboard',1)
        local dernier = liste[#liste] and liste[#liste][1]
        local deces
        for _, ligne in ipairs(dernier and dernier.rows or {}) do
            if ligne.cells[1]=='Joueur1' then deces=ligne.cells[4] end
        end
        T.equal(deces, avant and 0 or 1, 'même décompte au retour du registre')
    end
end

do
    local m,suspendre,rouvrir=registre()
    m:joueur(1)
    m:mode(1,'lobby')
    assert(m:exporte('gf_attack','PrepareMatch',{{1}},'secours_1',true))
    suspendre()
    rouvrir(1)
    m:mode(1,'attack')
    T.equal(m:exporte('gf_core','GetMode',1),'lobby','ancienne réservation invalide')
end

do
    local m,suspendre,rouvrir=registre(nil,true)
    m:joueur(1)
    m:mode(1,'lobby')
    m:avancer(4000)
    m:vider()
    suspendre()
    m.joueurs[1].sante=0
    m:client(1,'baseevents:onPlayerDied')
    m:avancer(3100)
    T.equal(#m:recus('gf_core:spawn',1),0,'lobby, attente de réouverture')
    rouvrir(1)
    rouvrir(1)
    m:avancer(2000)
    T.equal(#m:recus('gf_core:spawn',1),1,'lobby, retour de la même visite')
end

-- Le passage automatique au lobby doit fonctionner même au milieu de
-- l'arrêt de la base. La seconde lecture de santé peut tomber dans le délai.
for _, transition in ipairs({true,false}) do
    for _, annonce in ipairs({'avant','pendant','après'}) do
        local m,suspendre,rouvrir=registre(nil,true)
        m:joueur(1)
        m:mode(1,transition and 'attack' or 'lobby')
        m:avancer(4000)
        if annonce == 'avant' then m:client(1,'baseevents:onPlayerDied') end
        suspendre()
        if transition then m:mode(1,'lobby') end
        m:avancer(4000)
        m:vider()
        if annonce == 'après' then rouvrir(1) end
        if annonce ~= 'avant' or transition then m:client(1,'baseevents:onPlayerDied') end
        m.joueurs[1].sante=0
        m:avancer(150)
        if annonce ~= 'après' then rouvrir(1) end
        m:avancer(4100)
        T.equal(#m:recus('gf_core:spawn',1),1,'annonce '..annonce..', transition '..tostring(transition))
        T.equal(#m.erreurs,0,'aucune erreur de script')
    end
end

do
    local m,suspendre,rouvrir=registre(nil,true)
    m:joueur(1)
    m:mode(1,'lobby')
    m:avancer(4000)
    suspendre()
    m:client(1,'baseevents:onPlayerDied')
    m.joueurs[1].sante=0
    m:avancer(200)
    m:quitter(1)
    m:joueur(1)
    rouvrir(1)
    m:mode(1,'lobby')
    m:vider()
    m:avancer(4100)
    T.equal(#m:recus('gf_core:spawn',1),0,'aucune mort reportée sur le remplaçant')
end

-- Ni registre ni identifiants moteur. Aucun événement de l'adresse
-- ne suffit à choisir un compte ou à déplacer son personnage.
do
    local m,suspendre,rouvrir=registre()
    m:joueur(1)
    assert(m:mode(1,'lobby'))
    m:avancer(4000)
    m:vider()
    suspendre()
    T.check(not m:mode(1,'attack'),'pas de transition sans preuve du compte')
    m.joueurs[1].sante=0
    m:client(1,'baseevents:onPlayerDied')
    m:avancer(3100)
    rouvrir(1)
    m:avancer(3000)
    T.equal(m:exporte('gf_core','GetMode',1),'lobby','le mode du compte reste intact')
    T.equal(#m:recus('gf_core:spawn',1),0,'une mort sans preuve ne peut pas être reportée')
    m.joueurs[1].sante=200
    T.check(m:mode(1,'attack'),'la même transition est possible une fois le compte confirmé')
    T.equal(m:exporte('gf_core','GetMode',1),'attack','la destination demandée est ouverte')
end

-- Le noyau écoute sessionRouverte avant les modes. Les deux doivent avoir
-- repris le jeton avant qu'une seconde lecture de santé confirme le décès.
local function verifierReprise(mode, delai)
    local m,suspendre,rouvrir=registre('gf_'..mode,true)
    m:joueur(1)
    m:mode(1,'lobby')
    if mode=='domination' then
        m.appelant='gf_lobby'
        assert(m:exporte('gf_domination','PrepareMatch',{{1}},'nuketown',true))
        m.appelant=nil
    else
        suspendre()
    end
    assert(m:mode(1,mode))
    m:avancer(6100)
    m:vider()
    m:client(1,'baseevents:onPlayerDied')
    suspendre()
    m.joueurs[1].sante=0
    m:avancer(delai)
    rouvrir(1)
    m:avancer(4500)
    T.equal(#m:emis('gf:playerKilled'),1,mode..' mort unique après réouverture')
    T.equal(#m:recus('gf_core:spawn',1),1,mode..' reprise après tous les écouteurs')
    T.equal(table.concat(m.erreurs,' | '),'',mode..' sans erreur')
end

for _,mode in ipairs({'domination','redzone'}) do
    verifierReprise(mode, 200)
    verifierReprise(mode, 300)
end

for _,force in ipairs({true,false}) do
    local m=monde()
    m:joueur(1)
    m:mode(1,'lobby')
    assert(m:exporte('gf_attack','PrepareMatch',{{1}},'secours_1',force))
    m:mode(1,'attack')
    m.joueurs[1].sante=0
    m:client(1,'baseevents:onPlayerDied')
    local mort=((m:emis('gf:modeKill')[1] or {})[1] or {})
    T.equal(mort.victim.compte,'fivem:188001','compte de la personne inscrite, avant la sélection')
    T.equal(mort.victim.src,nil,'aucune adresse dans le résultat')
    T.equal(mort.forced,force,'mort entre arrivée et premier pointage, essai '..tostring(force))
    if force then
        m:avancer(1000)
        local partie = (m:emis('gf:matchStarted')[1] or {})[1] or {}
        local initial = (partie.joueurs or {})[1] or {}
        T.equal(initial.uid,88001,'UID du participant')
        T.equal(initial.src,nil,'aucune adresse au début de la partie')
        T.equal(initial.deaths,1,'mort en attente reprise dans le bilan initial')
    end
end

do
    local m=monde()
    lancer(m,1,20,false)
    m:vider()
    m:joueur(1)
    m:natif('gf:playerKilled',1,2,0,'attack')
    T.equal(#m:emis('gf:modeKill'),0,'une nouvelle visite ne reprend pas la place de la victime')
    m:avancer(1000)
    T.equal(#m:recus('gf_ui:hud',1),0,'aucune statistique transmise au remplaçant')
    T.equal(#m:recus('gf_ui:scoreboard',1),0,'aucun tableau transmis au remplaçant')
    m:natif('gf:playerKilled',2,3,0,'attack')
    m:avancer(1000)
    local tableaux=m:recus('gf_ui:scoreboard',3)
    local premier=tableaux[#tableaux] and tableaux[#tableaux][1]
    T.equal(premier and #premier.rows,19,'le remplaçant ne représente pas une inscription')
    m:avancer(12000)
    T.equal(#m:recus('gf_ui:loadout_close',1),0,'le placement ne ferme aucun menu du remplaçant')
    T.equal(#m:recus('gf_ui:announce',1),0,'le remplaçant ne reçoit pas de consigne')
    local indications = m:recus('gf_ui:hud',2)
    local hud = indications[#indications][1]
    local function taille(cote) return tonumber(cote.sub:match('/ (%d+)')) end
    T.equal(taille(hud.left)+taille(hud.right),19,'même effectif dans le HUD et les scores')
    local sorties = m:emis('gf:participationRetiree')
    T.equal(#sorties,1,'une seule sortie pour la visite remplacée')
    local sortie = (sorties[1] or {})[1] or {}
    T.equal((sortie.joueur or {}).compte,'fivem:188001','compte de la visite remplacée')
    T.equal(#m.erreurs,0,'visite remplacée sans erreur')
end
for _, nom in ipairs({ ('é'):rep(80), '\255' }) do
    local m=monde()
    m:joueur(1).nom=nom
    m:joueur(2)
    for i=1,2 do m:mode(i,'attack') end
    assert(m:exporte('gf_attack','StartTestRound',0))
    m:avancer(26000)
    m:quitter(1)
    m:avancer(1000)
    local rows = ((m:emis('gf:matchResults')[1] or {})[1] or {}).rows or {}
    T.equal(#rows,2,'le départ laisse deux noms au classement')
    local attendu = utf8.len(nom) and ('é'):rep(64) or '?'
    for _, row in ipairs(rows) do
        T.check(row.name == attendu or row.name=='Joueur2','même nom validé, même après le départ')
    end
end
-- Un événement moteur de la visite antérieure peut arriver avant le
-- transfert, entre les deux arrivées, ou au milieu de la sélection.
for _, etape in ipairs({ 'réservation', 'entrée', 'sélection' }) do
    local absents = {}
    local function session(src)
        if not absents[src] then return 'fivem:'..(9000+src),'nouveau-'..src,1700+src,true end
    end
    local db = { Session = session, MemeSession = function(id,compte,jeton)
        local nom,actuel=session(id)
        return nom==compte and jeton==actuel
    end }
    local m=M.nouveau({'gf_core','gf_attack'}, {exports={gf_db=db}})
    for i=1,2 do m:joueur(i) m:mode(i,'lobby') end
    assert(m:exporte('gf_attack','PrepareMatch',{{1},{2}},'secours_1',true))
    local function ancien(quand)
        if etape~=quand then return end
        m:client(1,'playerDropped','départ antérieur')
        m:avancer(1)
    end
    ancien('réservation')
    m:mode(1,'attack')
    ancien('entrée')
    m:mode(2,'attack')
    m:avancer(1000)
    ancien('sélection')
    local partie = (m:emis('gf:matchStarted')[1] or {})[1] or {}
    T.equal(#(partie.joueurs or {}),2,'aucune réservation perdue, '..etape)
    T.equal(partie.instance,101,'même instance pour les deux joueurs, '..etape)
    m:vider()
    m:client(1,'gf_attack:radio',true)
    local radio=m:recus('gf_attack:radioState',1)
    local voix=radio[1] and radio[1][3]
    T.equal(voix and voix[1] and voix[1].id,1701,'radio du joueur resté en place, '..etape)
    m:natif('gf:playerKilled',1,2,0,'attack')
    T.equal(#m:emis('gf:modeKill'),1,'participation intacte, '..etape)
    for i=1,2 do m:quitter(i) absents[i]=true end
    m:avancer(1000)
    T.equal(#m:emis('gf:matchAborted'),1,'une seule clôture au départ réel, '..etape)
    T.equal(table.concat(m.erreurs,' | '),'','aucune erreur de script, '..etape)
end

do
    local m, suspendre, rouvrir = registre(nil, true)
    lancer(m, 1, 2, true)
    m:vider()
    suspendre()
    m:client(1,'playerDropped','départ antérieur')
    rouvrir(1)
    rouvrir(2)
    m:avancer(1)
    m:natif('gf:playerKilled',1,2,0,'attack')
    T.equal(#m:emis('gf:modeKill'), 1, 'le rappel différé conserve la visite déjà renouvelée')
    T.equal(#m:emis('gf:participationRetiree'), 0, 'aucune fermeture du nouveau jeton')
    T.equal(#m.erreurs, 0, 'réouverture pendant le rappel')
end

-- Une sortie effective peut aussi précéder le premier transfert. La
-- réservation doit être libérée dès la confirmation, avant le prochain tic.
do
    local jeton = 'avant'
    local function session()
        if jeton then return 'fivem:650', jeton, 17, true end
    end
    local db = { Session = session, MemeSession = function(_, compte, cle)
        return compte == 'fivem:650' and cle == jeton
    end }
    local m = M.nouveau({'gf_core','gf_attack'}, {exports={gf_db=db}})
    m:joueur(1)
    m:mode(1,'lobby')
    assert(m:exporte('gf_attack','PrepareMatch',{{1}},'secours_1',true))
    m:quitter(1)
    jeton = nil
    m:avancer(1)
    jeton = 'après'
    m:joueur(1)
    m:mode(1,'lobby')
    T.check(m:exporte('gf_attack','PrepareMatch',{{1}},'secours_1',true), 'réservation libérée dès le départ réel')
    T.equal(table.concat(m.erreurs,' | '),'','aucune erreur au départ avant transfert')
end

T.finish('Cycle de l’Attaque')
