-- =============================================================================
--  Module serveur pur d'audit des déplacements.
--  Aucune sanction : ce module observe et signale, sans modifier le jeu.
--  Aucune native, aucune horloge et aucun accès à Config : tout est paramétré.
--
--  Principe : chaque joueur a une réserve de mètres. Chaque relevé la remplit
--  (vitesse maximale x temps écoulé), la distance parcourue la vide. Réserve
--  vide = déplacement impossible. La réserve absorbe les relevés en retard, les
--  chocs et les élans ; elle est plafonnée : rester immobile ne sert à rien.
--  Les montées à pied ont une réserve séparée. Une chute ne compte jamais.
-- =============================================================================

AuditPosition = {}

-- Nombre fini : refuse nil, les chaînes, NaN et les infinis.
local function estNombreFini(valeur)
    return type(valeur) == 'number'
        and valeur == valeur
        and valeur ~= math.huge
        and valeur ~= -math.huge
end

-- Récupère l'état du joueur, en le créant s'il n'existe pas encore.
local function garantir(etat, uid)
    local joueur = etat[uid]
    if not joueur then
        joueur = {
            x = nil, y = nil, instant = 0,  -- dernier relevé retenu (x nil : aucun)
            reserve = 0,                    -- mètres d'avance
            vehiculeJusque = 0,             -- limites du véhicule jusqu'à cet instant
            graceJusque = 0,                -- aucun contrôle jusqu'à cet instant
            sauts = 0, sautsJusque = 0,     -- grands déplacements attendus du serveur
            observateur = false,            -- spectateur : ped déplacé par le jeu
            mort = false,                   -- vu mort au relevé précédent
            silencieux = false,             -- n'a rien envoyé au relevé précédent
        }
        etat[uid] = joueur
    end
    return joueur
end

-- Un saut attendu est arrivé : courte grâce pour les corrections du client.
local function consommerSaut(joueur, maintenant, regles)
    joueur.sauts = joueur.sauts - 1
    joueur.graceJusque = maintenant + regles.graceMs
end

-- Nouveau conteneur d'audit (aucun joueur suivi au départ).
function AuditPosition.nouveau()
    return {}
end

-- Le serveur va déplacer ce joueur : son prochain grand déplacement est normal.
function AuditPosition.sautPrevu(etat, uid, maintenant, regles)
    local joueur = garantir(etat, uid)
    if maintenant > joueur.sautsJusque then joueur.sauts = 0 end
    joueur.sauts = joueur.sauts + 1
    joueur.sautsJusque = maintenant + regles.attenteSautMs
end

-- Apparition décidée par le serveur : le joueur n'est plus spectateur.
function AuditPosition.apparition(etat, uid, maintenant, regles)
    garantir(etat, uid).observateur = false
    AuditPosition.sautPrevu(etat, uid, maintenant, regles)
end

-- Début ou fin du mode spectateur. À la fin, le ped est remis à sa place.
function AuditPosition.observateur(etat, uid, actif, maintenant, regles)
    garantir(etat, uid).observateur = actif
    if not actif then AuditPosition.sautPrevu(etat, uid, maintenant, regles) end
end

-- Oubli complet d'un joueur.
function AuditPosition.oublier(etat, uid)
    etat[uid] = nil
end

--- Compare un relevé au précédent.
--- releve = { x, y, z (facultatif), vehicule = bool, mort = bool,
---            silenceMs = temps depuis le dernier message réseau du joueur }
--- regles = Config.Audit.position (config.lua)
--- Retourne l'anomalie à journaliser, ou nil.
function AuditPosition.mesure(etat, uid, releve, maintenant, regles)
    -- Validation stricte avant toute lecture ou écriture de l'état.
    if type(etat) ~= 'table' or type(releve) ~= 'table'
        or not estNombreFini(uid) or not estNombreFini(maintenant)
        or not estNombreFini(releve.x) or not estNombreFini(releve.y) then
        return nil
    end
    -- Ped pas encore connu du serveur : OneSync rend (0, 0).
    if releve.x == 0 and releve.y == 0 then return nil end

    local joueur = garantir(etat, uid)
    if releve.vehicule then joueur.vehiculeJusque = maintenant + regles.transitionVehiculeMs end

    -- Mort ou spectateur : le jeu déplace le ped, on repart d'un relevé neuf.
    if releve.mort or joueur.observateur then
        joueur.mort = releve.mort == true
        joueur.x = nil
        return nil
    end

    -- Réseau coupé : on garde l'ancien relevé, le temps écoulé comptera en
    -- entier. Un relevé de plus est sauté, la position arrive parfois après.
    if estNombreFini(releve.silenceMs) and releve.silenceMs > regles.silenceMs then
        joueur.silencieux = true
        return nil
    end
    if joueur.silencieux then
        joueur.silencieux = false
        return nil
    end

    -- Relevé après une mort : le joueur vient de réapparaître, saut compris.
    if joueur.mort then
        joueur.mort = false
        if joueur.sauts > 0 then consommerSaut(joueur, maintenant, regles) end
    end

    local enVehicule = maintenant <= joueur.vehiculeJusque
    local vitesse = enVehicule and regles.vitesseVehicule or regles.vitessePied
    local capacite = enVehicule and regles.reserveVehicule or regles.reservePied

    local anomalie = nil
    local reserve = capacite
    local altitude = not enVehicule and estNombreFini(releve.z) and releve.z or nil
    local verticale = regles.reserveMontee
    if joueur.x and maintenant > joueur.graceJusque and maintenant >= joueur.instant then
        local dureeMs = maintenant - joueur.instant
        local dx, dy = releve.x - joueur.x, releve.y - joueur.y
        local distance = math.sqrt(dx * dx + dy * dy)
        local permis = math.min(joueur.reserve, capacite) + vitesse * dureeMs / 1000
        local motif = 'deplacement-impossible'
        if distance <= permis and altitude and joueur.z and verticale then
            local gain = math.max(0, altitude - joueur.z)
            local marge = math.min(joueur.verticale, verticale) + regles.vitesseMontee * dureeMs / 1000
            if gain > marge then
                motif, distance, permis = 'montee-impossible', gain, marge
            else
                verticale = marge - gain
            end
        end
        if distance <= permis then
            reserve = permis - distance -- plafonnée au relevé suivant
        elseif joueur.sauts > 0 and maintenant <= joueur.sautsJusque then
            consommerSaut(joueur, maintenant, regles)
        else
            anomalie = {
                type = motif,
                altitudeAvant = joueur.z,
                altitudeApres = altitude,
                distance = math.floor(distance * 10 + 0.5) / 10,
                dureeMs = dureeMs,
                vitesse = math.floor(distance / math.max(dureeMs, 1) * 10000 + 0.5) / 10,
                permis = math.floor(permis * 10 + 0.5) / 10,
                vehicule = enVehicule,
                de = ('%.0f %.0f'):format(joueur.x, joueur.y),
                vers = ('%.0f %.0f'):format(releve.x, releve.y),
            }
        end
    end

    joueur.z, joueur.verticale = altitude, verticale
    joueur.x, joueur.y, joueur.instant, joueur.reserve = releve.x, releve.y, maintenant, reserve
    return anomalie
end
