-- =============================================================================
--  Tests du module pur gf_audit/position.lua : déplacements impossibles.
--  Lancement (depuis la racine du dépôt) : lua5.4 tests/lua/audit_position_test.lua
--  Les seuils viennent du vrai config.lua : un réglage trop serré pour un joueur
--  honnête, ou trop large pour voir une triche, fait échouer ce test.
-- =============================================================================

local racine = os.getenv('GF_ROOT') or '.'
package.path = racine .. '/tests/lua/lib/?.lua;' .. package.path
local T = require('assert')

local base = racine .. '/server-data/resources/[sol]/gf_audit/'
local env = setmetatable({}, { __index = _G })
assert(loadfile(base .. 'config.lua', 't', env))()
assert(loadfile(base .. 'position.lua', 't', env))()
local AuditPosition, REGLES = env.AuditPosition, env.Config.Audit.position

-- ---------------------------------------------------------------- Harnais
-- Un joueur simulé : sa vraie position, et ce que le serveur en voit.
local function nouveau()
    local s = { etat = AuditPosition.nouveau(), t = 100000, x = 500.0, y = -800.0, anomalies = {} }
    function s.relever(options)
        options = options or {}
        local a = AuditPosition.mesure(s.etat, 1, {
            x = options.x or s.x, y = options.y or s.y, z = options.z,
            vehicule = s.vehicule == true, mort = s.mort == true,
            silenceMs = options.silenceMs or 30,
        }, s.t, REGLES)
        if a then s.anomalies[#s.anomalies + 1] = a end
        return a
    end
    -- Avance de n secondes à `vitesse` m/s, un relevé par seconde.
    function s.avancer(secondes, vitesse, options)
        for _ = 1, secondes do
            s.t = s.t + 1000
            s.x = s.x + (vitesse or 0)
            s.relever(options)
        end
        return s
    end
    function s.apparaitre() AuditPosition.apparition(s.etat, 1, s.t, REGLES) return s end
    function s.sauter(metres) s.x = s.x + metres return s end
    s.relever()
    return s
end

local function honnete(s, message)
    T.equal(#s.anomalies, 0, message)
end
local function triche(s, nombre, message)
    T.equal(#s.anomalies, nombre, message)
end

-- =========================================================== Joueurs honnêtes
do
    local s = nouveau().avancer(300, 7.2)
    honnete(s, 'sprint pendant 5 minutes')

    s = nouveau()
    s.vehicule = true
    s.avancer(120, 121)
    honnete(s, 'véhicule le plus rapide du dépôt (keyhawk, 121 m/s) pendant 2 minutes')

    -- Sortie en marche : le joueur garde son élan quelques secondes.
    s = nouveau()
    s.vehicule = true
    s.avancer(10, 60)
    s.vehicule = false
    s.avancer(1, 60).avancer(1, 40).avancer(1, 20).avancer(1, 10).avancer(30, 7.2)
    honnete(s, 'sortie de véhicule à 216 km/h puis course')

    s = nouveau()
    s.avancer(5, 5)
    s.vehicule = true
    s.avancer(20, 90)
    s.vehicule = false
    s.avancer(60, 5)
    honnete(s, 'entrée puis sortie de véhicule')

    -- Chute : la hauteur ne compte pas, le ped garde une vitesse à plat.
    s = nouveau().avancer(4, 25).avancer(20, 6)
    honnete(s, 'chute avec 25 m/s à plat pendant 4 secondes')

    -- Réseau irrégulier : un relevé immobile, le suivant double.
    s = nouveau()
    for _ = 1, 60 do s.avancer(1, 0).avancer(1, 14.4) end
    honnete(s, 'relevés un sur deux en retard')

    -- Le serveur a figé 8 secondes : le relevé suivant couvre 8 secondes.
    s = nouveau()
    s.vehicule = true
    s.avancer(5, 80)
    s.t, s.x = s.t + 8000, s.x + 8 * 80
    s.relever()
    s.avancer(5, 80)
    honnete(s, 'relevé du serveur en retard de 8 secondes')
end

-- Apparition : le client se déplace dès qu'il est prêt, vite ou tard.
for _, delai in ipairs({ 0, 1, 3, 8, 15, 19 }) do
    local s = nouveau().avancer(30, 5).apparaitre().avancer(delai, 0).sauter(3500).avancer(40, 7)
    honnete(s, ('apparition suivie %d s plus tard'):format(delai))
end

do
    -- Deux apparitions rapprochées (attente puis début de manche).
    local s = nouveau().apparaitre().avancer(1, 0).apparaitre().avancer(1, 0)
    s.sauter(2000).avancer(6, 0).sauter(-1500).avancer(30, 7)
    honnete(s, 'deux apparitions de suite, deux sauts')

    -- Le client corrige sa position juste après le saut.
    s = nouveau().apparaitre().avancer(1, 0).sauter(2000).avancer(1, 0)
    s.sauter(300).avancer(1, 0).sauter(150).avancer(1, 0).sauter(200).avancer(30, 7)
    honnete(s, 'corrections pendant les 3 s après une apparition')

    -- Mort, corps déplacé, puis réapparition loin.
    s = nouveau().avancer(20, 6)
    s.mort = true
    s.avancer(4, 40).apparaitre().avancer(1, 0)
    s.mort = false
    s.sauter(700).avancer(30, 7)
    honnete(s, 'mort puis réapparition')

    -- Réanimé un relevé avant que sa nouvelle position n'arrive.
    s = nouveau().avancer(20, 6)
    s.mort = true
    s.avancer(3, 0).apparaitre().avancer(1, 0)
    s.mort = false
    s.avancer(1, 0).sauter(700).avancer(30, 7)
    honnete(s, 'réapparition : vie reçue avant la position')

    -- Réapparition lente : le serveur voit encore le mort 12 secondes.
    s = nouveau().avancer(20, 6)
    s.mort = true
    s.avancer(1, 0).apparaitre().avancer(12, 0)
    s.mort = false
    s.sauter(700).avancer(30, 7)
    honnete(s, 'réapparition lente après une killcam')

    -- Une mort ancienne ne consomme pas le saut de l'apparition suivante.
    s = nouveau().avancer(20, 6)
    s.mort = true
    s.avancer(3, 0).apparaitre().avancer(1, 0)
    s.mort = false
    s.sauter(700).avancer(40, 7).apparaitre().avancer(8, 0).sauter(2000).avancer(30, 7)
    honnete(s, 'nouvelle manche 40 s après une réapparition')

    -- Spectateur (mort en Attaque, vue admin) puis manche suivante.
    s = nouveau().avancer(20, 6)
    s.mort = true
    s.avancer(3, 0).apparaitre()
    AuditPosition.observateur(s.etat, 1, true, s.t, REGLES)
    s.avancer(1, 0)
    s.mort = false
    for _ = 1, 30 do s.sauter(400).avancer(1, 0) end
    honnete(s, 'spectateur déplacé par le jeu')
    s.apparaitre().avancer(6, 0).sauter(-5000).avancer(30, 7)
    honnete(s, 'retour en jeu après le mode spectateur')

    -- Fin d'une vue admin : le ped est remis à sa place.
    s = nouveau()
    AuditPosition.observateur(s.etat, 1, true, s.t, REGLES)
    for _ = 1, 10 do s.sauter(400).avancer(1, 0) end
    AuditPosition.observateur(s.etat, 1, false, s.t, REGLES)
    s.avancer(1, 0).sauter(-4000).avancer(30, 7)
    honnete(s, 'fin de la vue spectateur')

    -- Téléportation décidée par le serveur (goto, bring).
    s = nouveau().avancer(5, 5)
    AuditPosition.sautPrevu(s.etat, 1, s.t, REGLES)
    s.avancer(2, 0).sauter(900).avancer(30, 7)
    honnete(s, 'téléportation par un administrateur')

    -- Coupure réseau de 10 s : le joueur court, le serveur voit tout d'un coup.
    s = nouveau().avancer(10, 7)
    local vu = s.x
    for i = 1, 10 do s.avancer(1, 7, { x = vu, silenceMs = 1000 + i * 1000 }) end
    s.avancer(30, 7)
    honnete(s, 'coupure réseau de 10 s à pied')

    -- Même chose en voiture ; la position arrive un relevé après la reprise.
    s = nouveau()
    s.vehicule = true
    s.avancer(10, 70)
    vu = s.x
    for i = 1, 10 do s.avancer(1, 70, { x = vu, silenceMs = 1000 + i * 1000 }) end
    s.avancer(1, 70, { x = vu })
    s.avancer(30, 70)
    honnete(s, 'coupure réseau de 10 s en voiture, position reçue après')

    -- Ped pas encore connu du serveur : position nulle, puis retour.
    s = nouveau().avancer(5, 5).avancer(1, 0, { x = 0.0, y = 0.0 }).avancer(10, 5)
    honnete(s, 'position (0, 0) ignorée')
end

-- =================================================================== Triche
do
    local s = nouveau().avancer(30, 5).sauter(500).avancer(1, 0)
    triche(s, 1, 'téléportation de 500 m à pied')
    local a = s.anomalies[1] or {}
    T.equal(a.type, 'deplacement-impossible', 'type de l’anomalie')
    T.equal(a.distance, 500.0, 'distance mesurée')
    T.equal(a.dureeMs, 1000, 'durée mesurée')
    T.equal(a.vitesse, 500.0, 'vitesse en m/s')
    T.equal(a.permis, REGLES.reservePied + REGLES.vitessePied, 'distance permise')
    T.equal(a.vehicule, false, 'à pied')
    T.equal(a.de, '650 -800', 'départ')
    T.equal(a.vers, '1150 -800', 'arrivée')
    s.avancer(60, 5)
    triche(s, 1, 'une téléportation = une seule anomalie')

    triche(nouveau().avancer(30, 5).sauter(90).avancer(1, 0), 1, 'téléportation de 90 m à pied')

    s = nouveau()
    s.y = s.y + 500
    s.avancer(1, 0)
    triche(s, 1, 'téléportation vers le nord')

    s = nouveau().avancer(5, 30)
    T.check(#s.anomalies >= 1, 'noclip à 30 m/s vu en 5 secondes')

    s = nouveau().avancer(10, 20)
    T.check(#s.anomalies >= 1, 'course à 20 m/s vue en 10 secondes')

    -- Rester immobile ne permet pas de mettre de la distance de côté.
    triche(nouveau().avancer(600, 0).sauter(90).avancer(1, 0), 1, 'téléportation après 10 minutes immobile')

    s = nouveau()
    s.vehicule = true
    triche(s.avancer(60, 0).sauter(400).avancer(1, 0), 1, 'téléportation de 400 m en véhicule')
    T.equal(s.anomalies[1] and s.anomalies[1].vehicule, true, 'en véhicule')

    s = nouveau()
    s.vehicule = true
    T.check(#s.avancer(10, 200).anomalies >= 1, 'véhicule à 720 km/h vu en 10 secondes')

    -- Passé la transition, les limites à pied reviennent, réserve comprise.
    s = nouveau()
    s.vehicule = true
    s.avancer(30, 0)
    s.vehicule = false
    triche(s.avancer(5, 0).sauter(90).avancer(1, 0), 1, 'téléportation 6 s après la sortie du véhicule')

    -- Limites exactes de la transition : 4 s comprises, plus rien à 5 s.
    s = nouveau()
    s.vehicule = true
    s.avancer(30, 0)
    s.vehicule = false
    honnete(s.avancer(3, 0).sauter(90).avancer(1, 0), '90 m, 4 s après la sortie : élan toléré')
    s = nouveau()
    s.vehicule = true
    s.avancer(30, 0)
    s.vehicule = false
    triche(s.avancer(4, 0).sauter(90).avancer(1, 0), 1, '90 m, 5 s après la sortie')

    -- Le saut d'une apparition ne sert qu'une fois.
    s = nouveau().apparaitre().avancer(1, 0).sauter(2000).avancer(5, 0).sauter(500).avancer(1, 0)
    triche(s, 1, 'téléportation après le saut de l’apparition')

    s = nouveau().apparaitre().avancer(1, 0).sauter(2000).avancer(4, 0).sauter(500).avancer(1, 0)
    triche(s, 1, 'téléportation 4 s après le saut : la grâce est finie')

    -- Une réapparition après une mort consomme son saut d'office.
    s = nouveau().avancer(20, 6)
    s.mort = true
    s.avancer(3, 0).apparaitre().avancer(1, 0)
    s.mort = false
    s.sauter(700).avancer(5, 5).sauter(150).avancer(1, 0)
    triche(s, 1, 'téléportation vers la zone 5 s après la réapparition')

    -- L'autorisation finit par expirer.
    s = nouveau().apparaitre().avancer(21, 0).sauter(500).avancer(1, 0)
    triche(s, 1, 'saut 21 s après une apparition')
    s = nouveau().apparaitre().avancer(21, 0).apparaitre().avancer(1, 0)
    s.sauter(2000).avancer(5, 0).sauter(2000).avancer(1, 0)
    triche(s, 1, 'un saut expiré ne s’ajoute pas au suivant')

    -- Couper son réseau ne donne que le temps de la coupure.
    s = nouveau().avancer(10, 7)
    local vu = s.x
    for i = 1, 3 do s.avancer(1, 0, { x = vu, silenceMs = 1000 + i * 1000 }) end
    s.sauter(500).avancer(3, 0)
    triche(s, 1, 'téléportation cachée derrière une coupure réseau')

    -- Un mort qui se relève et se téléporte sans apparition décidée par le serveur.
    s = nouveau()
    s.mort = true
    s.avancer(3, 0)
    s.mort = false
    triche(s.avancer(2, 0).sauter(500).avancer(1, 0), 1, 'téléportation après une fausse mort')

    -- Le mode spectateur s'arrête à l'apparition suivante.
    s = nouveau()
    AuditPosition.observateur(s.etat, 1, true, s.t, REGLES)
    s.apparaitre().avancer(1, 0).sauter(2000).avancer(5, 0).sauter(500).avancer(1, 0)
    triche(s, 1, 'contrôle rétabli après le mode spectateur')

    -- Mort vue avant de passer spectateur : le saut du retour en jeu n'est pas doublé.
    s = nouveau()
    s.mort = true
    s.avancer(1, 0)
    AuditPosition.observateur(s.etat, 1, true, s.t, REGLES)
    s.mort = false
    s.avancer(30, 0).apparaitre().avancer(1, 0).sauter(2000).avancer(5, 0).sauter(500).avancer(1, 0)
    triche(s, 1, 'un seul saut au retour en jeu d’un spectateur')

    -- Un joueur ne profite pas des autorisations d'un autre.
    s = nouveau()
    AuditPosition.apparition(s.etat, 2, s.t, REGLES)
    AuditPosition.observateur(s.etat, 3, true, s.t, REGLES)
    triche(s.sauter(500).avancer(1, 0), 1, 'autorisation d’un autre joueur')
end

-- ================================================== Entrées invalides, oubli
do
    local s = nouveau().avancer(5, 5)
    local avant = s.etat[1].x
    local mauvais = { 0 / 0, math.huge, -math.huge, '12', true, {} }
    for _, valeur in ipairs(mauvais) do
        T.equal(s.relever({ x = valeur }), nil, 'x invalide : aucune anomalie')
        T.equal(s.relever({ y = valeur }), nil, 'y invalide : aucune anomalie')
    end
    T.equal(s.etat[1].x, avant, 'référence inchangée')
    T.equal(AuditPosition.mesure(nil, 1, { x = 1, y = 1 }, 0, REGLES), nil, 'état absent')
    T.equal(AuditPosition.mesure(s.etat, '1', { x = 1, y = 1 }, 0, REGLES), nil, 'joueur invalide')
    T.equal(s.etat['1'], nil, 'joueur invalide : aucun état créé')
    T.equal(AuditPosition.mesure(s.etat, 1, nil, 0, REGLES), nil, 'relevé absent')
    T.equal(AuditPosition.mesure(s.etat, 1, { x = 1, y = 1 }, 0 / 0, REGLES), nil, 'instant invalide')
    T.equal(s.etat[1].x, avant, 'référence toujours inchangée')

    -- Silence inconnu (natif en échec) : traité comme un joueur présent.
    s.sauter(500)
    s.t = s.t + 1000
    local a = AuditPosition.mesure(s.etat, 1, { x = s.x, y = s.y }, s.t, REGLES)
    T.check(a ~= nil, 'silence inconnu : le contrôle reste actif')

    AuditPosition.oublier(s.etat, 1)
    T.equal(s.etat[1], nil, 'joueur oublié')
    T.equal(s.sauter(5000).relever(), nil, 'premier relevé après l’oubli')
end

-- Seul le point (0, 0) exact est ignoré.
do
    triche(nouveau().avancer(1, 0, { x = 0.0 }), 1, 'x = 0 seul : vraie position')
    triche(nouveau().avancer(1, 0, { y = 0.0 }), 1, 'y = 0 seul : vraie position')
end

-- ==================================================== Propriété (graine fixe)
-- Joueurs honnêtes tirés au hasard : à pied, en voiture, morts, réseau
-- capricieux (positions en retard, coupures). Aucun ne doit être signalé.
-- Pendant une coupure, le serveur voit l'ancien véhicule comme l'ancienne
-- position, et le joueur change au plus une fois de véhicule.
do
    local GRAINE = 20261202
    math.randomseed(GRAINE)
    local fautifs = 0
    for _ = 1, 300 do
        local s = nouveau()
        local historique = { s.x }          -- vraie position, une par seconde
        local retard = 0                    -- secondes de retard du réseau
        local vehicule, change = false, false
        for seconde = 1, 240 do
            if retard == 0 then change = false end
            if not change and math.random() < 0.05 then
                vehicule, change = not vehicule, true
            end
            if math.random() < 0.01 then
                -- Mort, puis réapparition décidée par le serveur.
                vehicule, s.vehicule, retard = false, false, 0
                s.mort = true
                s.avancer(math.random(1, 6), 0)
                s.apparaitre().avancer(math.random(0, 2), 0)
                s.mort = false
                s.x = s.x + math.random(-900, 900)
                s.avancer(5, 0)
                historique = { s.x }
            end
            s.t = s.t + 1000
            s.x = s.x + (vehicule and math.random() * 121 or math.random() * 7.2)
            historique[#historique + 1] = s.x
            if retard > 0 then
                -- Coupure en cours : elle se prolonge (8 s au plus) ou se termine.
                retard = (retard < 8 and math.random() < 0.7) and retard + 1 or 0
            elseif math.random() < 0.02 then
                retard = 1
            end
            local vu = historique[math.max(1, #historique - retard)]
            if retard == 0 then s.vehicule = vehicule end
            s.relever({ x = vu, silenceMs = retard * 1000 + 100 })
            if #s.anomalies > 0 then
                fautifs = fautifs + 1
                print(('  graine %d, seconde %d : %s -> %s (%s m, permis %s)'):format(GRAINE, seconde,
                    s.anomalies[1].de, s.anomalies[1].vers, s.anomalies[1].distance, s.anomalies[1].permis))
                break
            end
        end
    end
    T.equal(fautifs, 0, ('300 parties honnêtes au hasard (graine %d)'):format(GRAINE))
end

-- ============================================================ Seuils exacts
-- Chaque seuil est pris à la lettre : à exactement la limite, la règle ne se déclenche pas
-- encore (distance permise, attente et grâce encore ouvertes) ; une coupure ne commence qu’au-delà de son seuil.
do
    -- Relevé à exactement silenceMs : ce n'est pas une coupure, le contrôle reste actif.
    local s = nouveau().avancer(10, 5)
    s.sauter(500).avancer(1, 0, { silenceMs = REGLES.silenceMs })
    triche(s, 1, 'coupure exactement au seuil : le contrôle reste actif')

    -- Distance exactement égale à la limite (réserve pleine : 60 m + 12 m/s).
    s = nouveau().avancer(30, 5)
    honnete(s.sauter(67).avancer(1, 5), 'distance exactement égale à la limite de 72 m')

    -- Saut observé à exactement 20 s de l'apparition : l'attente est encore ouverte.
    s = nouveau().apparaitre().avancer(19, 0).sauter(500).avancer(1, 0)
    honnete(s, 'saut observé à 20 s exactement après l’apparition')

    -- Relevé à exactement 3 s du saut accepté : toujours dans la grâce.
    s = nouveau().apparaitre().avancer(1, 0).sauter(2000).avancer(2, 0)
    honnete(s.sauter(300).avancer(1, 0), 'relevé à exactement 3 s du saut : encore dans la grâce')

    -- Mort, corps déplacé, retour en vie sans apparition : la position d’un mort
    -- n’est pas une référence, le premier relevé vivant la remplace.
    s = nouveau().avancer(5, 5)
    s.mort = true
    s.avancer(2, 0).sauter(900).avancer(2, 0)
    s.mort = false
    honnete(s.avancer(5, 0), 'corps déplacé pendant la mort, retour en vie sans apparition')
end

do
    local s = nouveau().avancer(1, 0, { z = 30 })
    for i = 1, 10 do s.avancer(1, 0, { z = 30 + i * 18 }) end
    T.check(#s.anomalies > 0, 'ascension soutenue à pied')
    s = nouveau().avancer(1, 0, { z = 800 })
    s.avancer(1, 0, { z = 10 })
    for i = 1, 90 do s.avancer(1, 4, { z = 10 + i * 3 }) end
    honnete(s, 'chute et escalier')
    AuditPosition.sautPrevu(s.etat, 1, s.t, REGLES)
    s.avancer(1, 0, { z = 950 })
    honnete(s, 'téléportation admin en altitude')
    s.vehicule = true
    s.avancer(10, 0, { z = 950 }).avancer(1, 0, { z = 1200 })
    honnete(s, 'véhicule en altitude')
    s = nouveau().avancer(1, 0, { z = 0 }).avancer(1, 0, { z = 0/0 }).avancer(1, 0, { z = 500 })
    honnete(s, 'altitude invalide sans fausse alerte')
end

T.finish('audit position')
