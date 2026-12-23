-- =============================================================================
--  gf_attack - RÈGLES DU MATCH (module serveur pur)
--
--  Ce module ne contient AUCUNE native FiveM, aucune horloge interne et aucun
--  hasard maison : toutes les dépendances sont injectées.
--    - la configuration est fournie à AttackRules.nouveau(config, aleatoire) ;
--    - le temps est fourni à chaque appel sous forme de millisecondes ;
--    - le hasard vient de aleatoire(n), qui rend un entier entre 1 et n.
--
--  Les durées de `config` sont DÉJÀ en millisecondes :
--    SelectTimeMs, PlacementTimeMs, RoundTimeMs, MaxPauseMs (chrono.lua),
--    EndDelayMs, MatchEndDelayMs.
--
--  Chaque fonction publique renvoie une liste ORDONNÉE d'effets. Le serveur
--  (server.lua) est le seul à interpréter ces effets (appels natives, timers,
--  messages réseau). Les états sont mutables et gérés par l'appelant.
-- =============================================================================

AttackRules = {}

-- ---------------------------------------------------------------------------
--  Utilitaires internes (tous locaux : `AttackRules` est la seule globale).
-- ---------------------------------------------------------------------------

local function autreCamp(camp)
    return camp == 'A' and 'B' or 'A'
end

local function ajouter(liste, effet)
    liste[#liste + 1] = effet
end

-- L'ordre d'entrée rend les effets reproductibles indépendamment des routes.
local function listeJoueurs(etat)
    local uids = {}
    for uid in pairs(etat.equipes) do uids[#uids + 1] = uid end
    table.sort(uids, function(a, b) return etat.stats[a].ordre < etat.stats[b].ordre end)
    return uids
end

local function copieScore(score)
    return { A = score.A, B = score.B }
end

-- Forfait : ne rend un camp que si exactement une équipe est vide. Le camp
-- rendu est celui qui reste, quel que soit le camp gagnant initialement prévu.
local function campRestant(etat)
    local a = AttackRules.compter(etat, 'A')
    local b = AttackRules.compter(etat, 'B')
    if a == 0 and b > 0 then return 'B' end
    if b == 0 and a > 0 then return 'A' end
    return nil
end

-- Participants encore présents + joueurs partis + score : construit une seule
-- fois l'effet `finMatch`, qu'il vienne d'une manche ou d'un forfait en pause.
local function effetFinMatch(etat, gagnant)
    local participants = {}
    for _, uid in ipairs(listeJoueurs(etat)) do
        local st = etat.stats[uid] or { kills = 0, deaths = 0 }
        participants[#participants + 1] = {
            uid = uid, nom = st.nom, equipe = etat.equipes[uid], kills = st.kills, deaths = st.deaths,
        }
    end
    local partis = {}
    for i, entree in ipairs(etat.partis) do
        partis[i] = {
            nom = entree.nom, equipe = entree.equipe,
            kills = entree.kills, deaths = entree.deaths,
        }
    end
    return {
        type = 'finMatch', gagnant = gagnant, score = copieScore(etat.score),
        participants = participants, partis = partis,
    }
end

-- Les joueurs, les participants et les effets ciblés utilisent uniquement
-- les UID publics. Les règles ne connaissent aucune adresse de connexion.
local function estUidValide(uid)
    return type(uid) == 'number' and uid % 1 == 0 and uid > 0 and uid <= 4294967295
end

-- Sans escouade explicite, la fiche de la visite constitue un groupe.
local function cleGroupe(etat, uid)
    return etat.groupes[uid] or etat.stats[uid]
end

-- ---------------------------------------------------------------------------
--  Placement d'un joueur selon la phase courante (arrivée, /setteam, soin).
--  On rend systématiquement l'effet `vivant` avant l'apparition, pour que
--  le serveur mette à jour le state bag gf_alive du client.
-- ---------------------------------------------------------------------------

local function placementSelonPhase(etat, liste, uid)
    local phase = etat.phase
    if phase == 'select' then
        etat.vivants[uid] = true
        ajouter(liste, { type = 'vivant', uid = uid, vivant = true })
        ajouter(liste, { type = 'apparition', uid = uid, mode = 'select' })
        ajouter(liste, { type = 'menuArmes', uid = uid })
        ajouter(liste, { type = 'objets', uid = uid, action = 'reset' })
        ajouter(liste, { type = 'zone', uid = uid })
    elseif phase == 'place' then
        etat.vivants[uid] = true
        ajouter(liste, { type = 'vivant', uid = uid, vivant = true })
        ajouter(liste, { type = 'apparition', uid = uid, mode = 'place' })
        ajouter(liste, { type = 'objets', uid = uid, action = 'reset' })
        ajouter(liste, { type = 'zone', uid = uid })
    elseif phase == 'live' then
        etat.vivants[uid] = false
        ajouter(liste, { type = 'vivant', uid = uid, vivant = false })
        ajouter(liste, { type = 'spectateur', uid = uid })
        ajouter(liste, { type = 'annonce', modele = 'mancheEnCours', uid = uid, dureeMs = 4000 })
        ajouter(liste, { type = 'zone', uid = uid })
    else
        etat.vivants[uid] = false
        ajouter(liste, { type = 'vivant', uid = uid, vivant = false })
        ajouter(liste, { type = 'apparition', uid = uid, mode = 'attente' })
        ajouter(liste, { type = 'zone', uid = uid })
    end
end

-- ---------------------------------------------------------------------------
-- Une étape par escouade. Pour chaque effectif possible du camp A,
-- retenir l'affectation qui change le moins de joueurs de camp. Au final
-- on minimise d'abord l'écart puis ces changements, à escouades intactes.
local function autobalance(etat, liste)
    local groupes, ordre = {}, {}
    local joueurs = listeJoueurs(etat)
    for _, uid in ipairs(joueurs) do
        local cle = cleGroupe(etat, uid)
        if not groupes[cle] then
            groupes[cle] = { membres = {}, A = 0, B = 0 }
            ordre[#ordre + 1] = groupes[cle]
        end
        local g, camp = groupes[cle], etat.equipes[uid]
        g.membres[#g.membres + 1] = uid
        g[camp] = g[camp] + 1
    end

    local options = { [0] = { cout = 0 } }
    for _, groupe in ipairs(ordre) do
        local suite = {}
        for n = 0, #joueurs do
            local avant = options[n]
            if avant then
                for _, camp in ipairs({'A', 'B'}) do
                    local effectif = n + (camp == 'A' and #groupe.membres or 0)
                    local cout = avant.cout + groupe[autreCamp(camp)]
                    if not suite[effectif] or cout < suite[effectif].cout then
                        suite[effectif] = { cout = cout, camp = camp, avant = avant }
                    end
                end
            end
        end
        options = suite
    end
    local meilleur, ecart
    for n = 0, #joueurs do
        local option, d = options[n], math.abs(#joueurs - 2*n)
        if option and (not meilleur or d < ecart or (d == ecart and option.cout < meilleur.cout)) then
            meilleur, ecart = option, d
        end
    end
    for i = #ordre, 1, -1 do
        local groupe, camp = ordre[i].membres, meilleur.camp
        for _, uid in ipairs(groupe) do
            if etat.equipes[uid] ~= camp then
                etat.equipes[uid] = camp
                ajouter(liste, { type = 'equipe', uid = uid, equipe = camp })
                ajouter(liste, { type = 'notifier', modele = 'equilibrage', uid = uid,
                    equipe = camp, escouade = #groupe > 1 })
            end
        end
        meilleur = meilleur.avant
    end
end

local function peutDemarrer(etat)
    local a = AttackRules.compter(etat, 'A')
    local b = AttackRules.compter(etat, 'B')
    return a >= 1 and b >= 1 and a + b >= etat.config.PlayersToStart
end

-- ---------------------------------------------------------------------------
--  Transitions de phase internes.
-- ---------------------------------------------------------------------------

local function demarrerSelection(etat, liste, maintenantMs)
    -- Début de match : on recharge la carte puis on équilibre avant la manche 1.
    if etat.manche == 0 then
        ajouter(liste, { type = 'chargerCarte', mode = 'recharger' })
        autobalance(etat, liste)
    end

    -- Dernier passage avant la première apparition, jamais à l'arrivée d'un joueur isolé.
    ajouter(liste, { type = 'nettoyerVehicules' })
    etat.manche = etat.manche + 1
    etat.phase = 'select'
    etat.echeance = maintenantMs + etat.config.SelectTimeMs
    etat.solo = AttackRules.compter(etat, 'A') == 0 or AttackRules.compter(etat, 'B') == 0
    -- Forfait : un match commencé à deux reste un match à deux, même si une
    -- équipe se vide ensuite. Calculé après équilibrage, sur la manche 1.
    if etat.manche == 1 then etat.matchADeux = not etat.solo end

    local dureeAnnonce = etat.echangeDeCamp and 4500 or 4000
    for _, uid in ipairs(listeJoueurs(etat)) do
        etat.vivants[uid] = true
        ajouter(liste, { type = 'vivant', uid = uid, vivant = true })
        ajouter(liste, { type = 'apparition', uid = uid, mode = 'select' })
        ajouter(liste, { type = 'menuArmes', uid = uid })
        ajouter(liste, { type = 'objets', uid = uid, action = 'reset' })
        ajouter(liste, {
            type = 'annonce', modele = 'debutManche', uid = uid,
            manche = etat.manche, role = AttackRules.roleDe(etat, uid),
            changementDeCamp = etat.echangeDeCamp, dureeMs = dureeAnnonce,
        })
    end
    etat.echangeDeCamp = false

    if etat.solo then
        ajouter(liste, { type = 'annonce', modele = 'debutMancheTest', manche = etat.manche, dureeMs = 5000 })
    end

    ajouter(liste, { type = 'phase', phase = 'select' })
    ajouter(liste, { type = 'classement' })
end

local function demarrerPlacement(etat, liste, maintenantMs)
    etat.phase = 'place'
    etat.echeance = maintenantMs + etat.config.PlacementTimeMs

    for _, uid in ipairs(listeJoueurs(etat)) do
        ajouter(liste, { type = 'fermerMenuArmes', uid = uid })
        if etat.vivants[uid] then
            ajouter(liste, { type = 'armes', uid = uid })
            ajouter(liste, { type = 'degeler', uid = uid })
            ajouter(liste, {
                type = 'annonce', modele = 'placement', uid = uid,
                role = AttackRules.roleDe(etat, uid),
                secondes = math.floor(etat.config.PlacementTimeMs / 1000), dureeMs = 3000,
            })
        end
    end
    ajouter(liste, { type = 'phase', phase = 'place' })
end

local verifierVictoire

local function demarrerLive(etat, liste, maintenantMs)
    etat.phase = 'live'
    AttackChrono.demarrer(etat, maintenantMs)

    for _, uid in ipairs(listeJoueurs(etat)) do
        if etat.vivants[uid] then
            ajouter(liste, { type = 'protection', uid = uid, protege = false })
        end
    end
    ajouter(liste, { type = 'annonce', modele = 'go', dureeMs = 2500 })
    ajouter(liste, { type = 'phase', phase = 'live' })
    -- Un départ pendant select/place peut avoir vidé une équipe : la victoire
    -- doit être constatée dès le passage en live, sans attendre le chrono.
    verifierVictoire(etat, liste, maintenantMs)
end

local function terminerManche(etat, liste, gagnant, raison, maintenantMs)
    if etat.phase ~= 'live' then return end

    -- Forfait : si un match à deux perd une équipe, le camp restant gagne
    -- quelle que soit la victoire de manche calculée par l'appelant.
    local restant = etat.matchADeux and campRestant(etat) or nil
    if restant then
        gagnant = restant
        raison = 'L’équipe adverse a quitté la partie'
        etat.forfait = true
    end

    etat.phase = 'ended'
    etat.score[gagnant] = etat.score[gagnant] + 1
    etat.echeance = maintenantMs + etat.config.EndDelayMs

    for _, uid in ipairs(listeJoueurs(etat)) do
        ajouter(liste, { type = 'protection', uid = uid, protege = true })
    end

    local matchOver = etat.score[gagnant] >= etat.config.WinRounds or etat.forfait
    if matchOver then
        etat.matchOver = true
        etat.echeance = maintenantMs + etat.config.MatchEndDelayMs
    end

    local score = copieScore(etat.score)
    ajouter(liste, {
        type = 'finManche', gagnant = gagnant, raison = raison,
        score = score, matchOver = matchOver, dureeMs = etat.config.EndDelayMs - 1000,
    })

    if matchOver then
        ajouter(liste, effetFinMatch(etat, gagnant))
    end

    ajouter(liste, { type = 'phase', phase = 'ended' })
    ajouter(liste, { type = 'classement' })
end

-- Attaquants d'abord, comme dans l'ancien checkWin.
function verifierVictoire(etat, liste, maintenantMs)
    if etat.phase ~= 'live' or etat.solo then return end

    local att = etat.attaquants
    local def = autreCamp(att)
    local a = AttackRules.compterVivants(etat, att)
    local d = AttackRules.compterVivants(etat, def)

    if a == 0 then
        terminerManche(etat, liste, def, 'Tous les attaquants ont été éliminés', maintenantMs)
    elseif d == 0 then
        terminerManche(etat, liste, att, 'Tous les défenseurs ont été éliminés', maintenantMs)
    end
end

local function mancheSuivante(etat, liste, maintenantMs)
    if etat.matchOver then
        for _, uid in ipairs(listeJoueurs(etat)) do
            ajouter(liste, { type = 'retourLobby', uid = uid })
        end
        AttackRules.reinitialiser(etat)
        ajouter(liste, { type = 'chargerCarte', mode = 'suivante' })
        return
    end

    -- Forfait pendant la pause : le match se termine sans nouvelle manche,
    -- sans finManche et sans annonce (aucun modèle serveur dédié). Le score
    -- reste inchangé, les résultats sont envoyés avec les joueurs/partis.
    local restant = etat.matchADeux and campRestant(etat) or nil
    if restant then
        etat.matchOver = true
        etat.forfait = true
        etat.echeance = maintenantMs + etat.config.MatchEndDelayMs
        ajouter(liste, effetFinMatch(etat, restant))
        return
    end

    if etat.config.SwapSidesEveryRound then
        etat.attaquants = autreCamp(etat.attaquants)
        etat.echangeDeCamp = true
    end
    demarrerSelection(etat, liste, maintenantMs)
end

-- ---------------------------------------------------------------------------
--  API publique : requêtes.
-- ---------------------------------------------------------------------------

function AttackRules.compter(etat, equipe)
    local n = 0
    for _, camp in pairs(etat.equipes) do
        if camp == equipe then n = n + 1 end
    end
    return n
end

function AttackRules.compterVivants(etat, equipe)
    local n = 0
    for uid, camp in pairs(etat.equipes) do
        if camp == equipe and etat.vivants[uid] then n = n + 1 end
    end
    return n
end

function AttackRules.nombreJoueurs(etat)
    return AttackRules.compter(etat, 'A') + AttackRules.compter(etat, 'B')
end

function AttackRules.estOuvert(etat)
    return etat.phase == 'waiting'
end

function AttackRules.peutRejoindre(etat)
    return AttackRules.estOuvert(etat) and AttackRules.nombreJoueurs(etat) < etat.config.MaxPlayers
end

function AttackRules.roleEquipe(etat, equipe)
    return equipe == etat.attaquants and 'attack' or 'defense'
end

function AttackRules.roleDe(etat, uid)
    return AttackRules.roleEquipe(etat, etat.equipes[uid])
end

-- ---------------------------------------------------------------------------
--  API publique : création et remises à zéro.
-- ---------------------------------------------------------------------------

function AttackRules.nouveau(config, aleatoire)
    return {
        config = config,
        aleatoire = aleatoire,
        phase = 'waiting',
        equipes = {},
        groupes = {},          -- [uid] = clé de groupe (entier > 0)
        prochainGroupe = 0,
        vivants = {},
        stats = {},
        partis = {},
        score = { A = 0, B = 0 },
        attaquants = 'A',
        manche = 0,
        echeance = 0,          -- millisecondes, 0 si aucune
        chronoEnPause = false,
        chronoMisAJourA = 0,   -- millisecondes du dernier tic pendant 'live'
        pauseCumuleeMs = 0,    -- pause déjà accordée dans la manche
        solo = false,
        matchOver = false,
        matchADeux = false,
        forfait = false,
        echangeDeCamp = false,
    }
end

function AttackRules.reinitialiser(etat)
    etat.phase, etat.essai = 'waiting', false
    etat.equipes = {}
    etat.groupes = {}
    -- `prochainGroupe` continue : les clés déjà distribuées ne sont pas réutilisées.
    etat.vivants = {}
    etat.stats = {}
    etat.partis = {}
    etat.score = { A = 0, B = 0 }
    etat.attaquants = 'A'
    etat.manche = 0
    AttackChrono.arreter(etat)
    etat.solo = false
    etat.matchOver = false
    etat.matchADeux = false
    etat.forfait = false
    etat.echangeDeCamp = false
end

-- Affecte une clé de groupe à chaque escouade. Peut être appelé avant
-- l'arrivée des joueurs (cas normal) ou pendant qu'ils sont déjà dans le mode :
-- un UID déjà affecté est simplement réaffecté. Les entrées invalides sont
-- ignorées sans erreur. Aucun effet : les escouades ne changent pas de camp.
function AttackRules.definirGroupes(etat, escouades)
    if type(escouades) ~= 'table' then return {} end
    for _, escouade in ipairs(escouades) do
        if type(escouade) == 'table' then
            local valides = {}
            for _, uid in ipairs(escouade) do
                if estUidValide(uid) then valides[#valides + 1] = uid end
            end
            if #valides > 0 then
                etat.prochainGroupe = etat.prochainGroupe + 1
                local cle = etat.prochainGroupe
                for _, uid in ipairs(valides) do
                    etat.groupes[uid] = cle
                end
            end
        end
    end
    return {}
end

-- ---------------------------------------------------------------------------
--  API publique : entrées, sorties, morts et déplacements.
-- ---------------------------------------------------------------------------

function AttackRules.arrivee(etat, uid, nom)
    local liste = {}
    local camp

    -- Un membre d'escouade rejoint toujours le camp de son escouade, même si
    -- ce camp est déjà le plus rempli.
    if etat.groupes[uid] then
        local cle = cleGroupe(etat, uid)
        for _, s in ipairs(listeJoueurs(etat)) do
            if s ~= uid and cleGroupe(etat, s) == cle and etat.equipes[s] then
                camp = etat.equipes[s]
                break
            end
        end
    end

    if not camp then
        -- Sinon, camp le moins rempli, ou tirage au sort en cas d'égalité.
        local a = AttackRules.compter(etat, 'A')
        local b = AttackRules.compter(etat, 'B')
        if a < b then
            camp = 'A'
        elseif b < a then
            camp = 'B'
        else
            camp = etat.aleatoire(2) == 1 and 'A' or 'B'
        end
    end

    etat.equipes[uid] = camp
    etat.arrivees = (etat.arrivees or 0) + 1
    etat.stats[uid] = { nom = nom, ordre = etat.arrivees, kills = 0, deaths = 0 }
    ajouter(liste, { type = 'equipe', uid = uid, equipe = camp })
    ajouter(liste, { type = 'notifier', modele = 'rejoint', uid = uid, equipe = camp })
    placementSelonPhase(etat, liste, uid)
    ajouter(liste, { type = 'classement' })
    return liste
end

function AttackRules.placer(etat, uid)
    if not etat.equipes[uid] then return {} end
    local liste = {}
    placementSelonPhase(etat, liste, uid)
    return liste
end

function AttackRules.depart(etat, uid, maintenantMs, differerVictoire)
    if not etat.equipes[uid] then return {} end

    local liste = {}
    ajouter(liste, { type = 'objets', uid = uid, action = 'clear' })

    if etat.manche > 0 and not etat.matchOver then
        local st = etat.stats[uid]
        if st then
            etat.partis[#etat.partis + 1] = {
                nom = st.nom, equipe = etat.equipes[uid], kills = st.kills, deaths = st.deaths,
            }
        end
    end

    ajouter(liste, { type = 'effacerResultats', uid = uid })
    ajouter(liste, { type = 'nettoyerJoueur', uid = uid })
    etat.equipes[uid] = nil
    etat.groupes[uid] = nil
    etat.vivants[uid] = nil
    etat.stats[uid] = nil
    ajouter(liste, { type = 'classement' })

    if AttackRules.nombreJoueurs(etat) == 0 and etat.phase ~= 'waiting' then
        AttackRules.reinitialiser(etat)
        return liste
    end

    if not differerVictoire then verifierVictoire(etat, liste, maintenantMs) end
    return liste
end

-- Un départ volontaire ne réapparaît pas. Sans identité vérifiable, seule
-- la transition de vie est jouée, les compteurs restent ceux du journal.
function AttackRules.mort(etat, victime, tueur, maintenantMs, depart, sansScore)
    if not etat.equipes[victime] then return {} end

    local liste = {}
    local stVictime = etat.stats[victime]
    if stVictime and not sansScore then stVictime.deaths = stVictime.deaths + 1 end

    local credited = false
    if not sansScore and tueur and etat.equipes[tueur] and etat.equipes[tueur] ~= etat.equipes[victime] and etat.stats[tueur] then
        credited = true
        etat.stats[tueur].kills = etat.stats[tueur].kills + 1
        if etat.vivants[tueur] then
            ajouter(liste, { type = 'recompenseKevlar', uid = tueur })
        end
    end

    if not sansScore then
        ajouter(liste, { type = 'statistiquesKill', victime = victime, tueur = credited and tueur or false })
    end
    ajouter(liste, { type = 'classement' })

    if etat.phase == 'live' and etat.vivants[victime] then
        etat.vivants[victime] = false
        ajouter(liste, { type = 'vivant', uid = victime, vivant = false })
        if not depart then ajouter(liste, { type = 'annonce', modele = 'elimine', uid = victime, dureeMs = 3000 }) end
        if not depart then ajouter(liste, { type = 'spectateurDiffere', uid = victime, delaiMs = 3000 }) end
        verifierVictoire(etat, liste, maintenantMs)
    else
        if not depart then ajouter(liste, { type = 'placementDiffere', uid = victime, delaiMs = 2000 }) end
    end
    return liste
end

function AttackRules.changerEquipe(etat, uid, equipe, maintenantMs)
    if not etat.equipes[uid] or (equipe ~= 'A' and equipe ~= 'B') then return {} end

    local liste = {}
    etat.equipes[uid] = equipe
    ajouter(liste, { type = 'equipe', uid = uid, equipe = equipe })
    placementSelonPhase(etat, liste, uid)
    ajouter(liste, { type = 'classement' })
    verifierVictoire(etat, liste, maintenantMs)
    return liste
end

-- ---------------------------------------------------------------------------
--  API publique : horloge et commandes serveur.
-- ---------------------------------------------------------------------------

function AttackRules.tic(etat, maintenantMs, attaquantDansZone)
    local liste = {}
    local phase = etat.phase

    if phase == 'waiting' then
        if peutDemarrer(etat) then demarrerSelection(etat, liste, maintenantMs) end
    elseif phase == 'select' then
        if maintenantMs >= etat.echeance then demarrerPlacement(etat, liste, maintenantMs) end
    elseif phase == 'place' then
        if maintenantMs >= etat.echeance then demarrerLive(etat, liste, maintenantMs) end
    elseif phase == 'live' then
        if AttackChrono.avancer(etat, maintenantMs, attaquantDansZone) then
            if etat.solo and AttackRules.compter(etat, etat.attaquants) > 0 then
                terminerManche(etat, liste, etat.attaquants, 'Temps écoulé : manche de test terminée', maintenantMs)
            else
                terminerManche(etat, liste, autreCamp(etat.attaquants), 'Temps écoulé : la défense a tenu la zone', maintenantMs)
            end
        end
    elseif phase == 'ended' then
        if maintenantMs >= etat.echeance then mancheSuivante(etat, liste, maintenantMs) end
    end

    return liste
end

function AttackRules.debutTest(etat, maintenantMs)
    if etat.phase ~= 'waiting' or AttackRules.nombreJoueurs(etat) == 0 then return {} end
    local liste = {}
    etat.essai = true
    demarrerSelection(etat, liste, maintenantMs)
    return liste
end

function AttackRules.finMatch(etat)
    etat.essai = false
    local liste = {}
    local joueurs = listeJoueurs(etat)

    etat.score = { A = 0, B = 0 }
    etat.partis = {}
    for _, uid in ipairs(joueurs) do
        local st = etat.stats[uid]
        if st then st.kills, st.deaths = 0, 0 end
    end
    etat.manche = 0
    etat.matchOver = false
    etat.matchADeux = false
    etat.forfait = false
    etat.attaquants = 'A'
    AttackChrono.arreter(etat)
    etat.phase = 'waiting'
    etat.solo = false
    etat.echangeDeCamp = false

    for _, uid in ipairs(joueurs) do
        ajouter(liste, { type = 'effacerResultats', uid = uid })
        etat.vivants[uid] = false
        ajouter(liste, { type = 'vivant', uid = uid, vivant = false })
        ajouter(liste, { type = 'apparition', uid = uid, mode = 'attente' })
    end
    ajouter(liste, { type = 'phase', phase = 'waiting' })
    -- L'ancien /endmatch annonçait « Match arrêté » une seule fois : c'est
    -- l'effet matchArrete que le serveur interprète, sans effet annonce doublon.
    ajouter(liste, { type = 'matchArrete' })
    ajouter(liste, { type = 'classement' })
    return liste
end

function AttackRules.allerEnAttente(etat)
    etat.phase = 'waiting'
    etat.echeance = 0

    local liste = {}
    for _, uid in ipairs(listeJoueurs(etat)) do
        etat.vivants[uid] = false
        ajouter(liste, { type = 'vivant', uid = uid, vivant = false })
        ajouter(liste, { type = 'apparition', uid = uid, mode = 'attente' })
    end
    ajouter(liste, { type = 'phase', phase = 'waiting' })
    return liste
end
