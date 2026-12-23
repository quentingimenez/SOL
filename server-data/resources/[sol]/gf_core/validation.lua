-- =============================================================================
--  gf_core - VALIDATION (module serveur pur)
--  Aucune native FiveM ici : server.lua injecte les accès au monde via `deps`,
--  ce qui permet de tester ces règles avec un simple interpréteur Lua.
-- =============================================================================

Validation = {}

local function estNombreFini(valeur)
    return type(valeur) == 'number' and valeur == valeur and valeur ~= math.huge and valeur ~= -math.huge
end

--- Normalise un identifiant réseau (netId) de véhicule.
--- Accepte uniquement un entier strictement positif :
---   * nombre entier (1, 42) ou flottant entier (42.0) ;
---   * chaîne composée uniquement de chiffres ("42").
--- Refuse nil, 0, les négatifs, les décimaux (12.5), NaN, l'infini, les
--- chaînes non numériques, les booléens et les tables.
--- @param valeur any
--- @return integer|nil
function Validation.normaliserNetId(valeur)
    local nombre
    if type(valeur) == 'number' then
        nombre = valeur
    elseif type(valeur) == 'string' then
        if not valeur:match('^%d+$') then return nil end
        nombre = tonumber(valeur)
    else
        return nil
    end

    if not nombre or not estNombreFini(nombre) then return nil end
    local entier = math.tointeger(nombre)
    if not entier or entier <= 0 then return nil end
    return entier
end

local function coordonnees(valeur)
    -- En jeu, GetEntityCoords renvoie un vector3 ; les tests utilisent une table.
    if type(valeur) ~= 'table' and type(valeur) ~= 'vector3' then return nil end
    local x, y, z = valeur.x, valeur.y, valeur.z
    if not (estNombreFini(x) and estNombreFini(y) and estNombreFini(z)) then return nil end
    return x, y, z
end

--- Distance euclidienne entre deux positions { x, y, z } (ou vector3 FiveM).
--- Retourne nil si l'une des positions est invalide.
--- @return number|nil
function Validation.distance(a, b)
    local ax, ay, az = coordonnees(a)
    local bx, by, bz = coordonnees(b)
    if not ax or not bx then return nil end

    local dx, dy, dz = ax - bx, ay - by, az - bz
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

--- Distance entre deux joueurs, nil si le ped de l'un est absent : lire la
--- position d'un ped absent lève une erreur dans FXServer.
--- `pedDe(src)` et `coordsDe(ped)` sont les natives (voir server.lua).
--- @return number|nil
function Validation.distanceJoueurs(a, b, pedDe, coordsDe)
    local pedA, pedB = pedDe(a), pedDe(b)
    if not pedA or pedA == 0 or not pedB or pedB == 0 then return nil end
    return Validation.distance(coordsDe(pedA), coordsDe(pedB))
end

--- Vérifie qu'un netId de véhicule peut être rattaché au joueur `src`.
---
--- `deps` fournit les natives (voir server.lua) :
---   entityFromNetId(netId) -> entity
---   entityExists(entity)   -> boolean
---   entityType(entity)     -> integer (2 = véhicule)
---   entityOwner(entity)    -> integer (propriétaire réseau, -1 si aucun)
---   entityCoords(entity)   -> { x, y, z }
---   playerCoords(src)      -> { x, y, z }
---   maxDistance            -> number (mètres)
---
--- Retourne (ok, raison, netIdNormalise). Quand ok vaut false, `raison` dit
--- pourquoi : 'deps', 'netId', 'joueur', 'introuvable', 'type',
--- 'proprietaire', 'position' ou 'distance'.
function Validation.verifierVehicule(netId, src, deps)
    if type(deps) ~= 'table' then return false, 'deps', nil end
    for _, nom in ipairs({
        'entityFromNetId',
        'entityExists',
        'entityType',
        'entityOwner',
        'entityCoords',
        'playerCoords',
    }) do
        if type(deps[nom]) ~= 'function' then return false, 'deps', nil end
    end

    local id = Validation.normaliserNetId(netId)
    if not id then return false, 'netId', nil end

    local joueur = math.tointeger(src)
    if not joueur or joueur <= 0 then return false, 'joueur', nil end

    local entite = deps.entityFromNetId(id)
    if not entite or entite == 0 or not deps.entityExists(entite) then return false, 'introuvable', nil end

    if deps.entityType(entite) ~= 2 then return false, 'type', nil end
    if deps.entityOwner(entite) ~= joueur then return false, 'proprietaire', nil end

    local distance = Validation.distance(deps.entityCoords(entite), deps.playerCoords(joueur))
    if not distance then return false, 'position', nil end

    local maximum = tonumber(deps.maxDistance)
    if not estNombreFini(maximum) or maximum <= 0 then return false, 'distance', nil end
    if distance > maximum then return false, 'distance', nil end

    return true, 'ok', id
end

--- Dérive le tueur à créditer à partir du dernier dégât vu par le serveur.
---
--- `entree` = { uid = tireur, at = GetGameTimer(), weapon = hash } ou nil.
--- Le kill n'est crédité que si :
---   * le dégât a moins de `fenetre_ms` millisecondes ;
---   * le tireur est dans le même mode (`meme_mode`) ;
---   * le tireur n'est pas la victime.
---
--- Retourne (uid, arme) ou (nil, nil).
function Validation.tueurCreditable(entree, maintenant, fenetre_ms, meme_mode, victime)
    if type(entree) ~= 'table' then return nil, nil end
    if not estNombreFini(maintenant) or not estNombreFini(entree.at) then return nil, nil end

    local tireur = math.tointeger(entree.uid)
    if not tireur or tireur <= 0 or tireur == victime then return nil, nil end

    local fenetre = tonumber(fenetre_ms)
    if not estNombreFini(fenetre) or fenetre <= 0 then return nil, nil end

    local ecoule = maintenant - entree.at
    -- Une horloge qui recule (redémarrage) invalide l'entrée ; la fenêtre est
    -- stricte : à exactement `fenetre_ms`, le dégât n'est plus crédité.
    if ecoule < 0 or ecoule >= fenetre then return nil, nil end
    if not meme_mode then return nil, nil end

    return tireur, entree.weapon
end

--- Dernier contrôle du tueur (sécurité en profondeur) : connecté, dans le mode de la
--- victime et à portée. Sans personnage d'un des deux, la distance n'est pas jugée.
--- `deps` = { nom, ped, coords (natives), portee (mètres) }.
--- Retourne (tueur ou nil, vrai si refusé pour la distance).
function Validation.tueurValide(tueur, victime, mode, modes, deps)
    if not tueur or tueur == victime or modes[tueur] ~= mode or not deps.nom(tueur) then return nil, false end
    local distance = Validation.distanceJoueurs(tueur, victime, deps.ped, deps.coords)
    if distance and distance > deps.portee then return nil, true end
    return tueur, false
end

--- Kills enchaînés sans mourir : rend le rang de ce kill. `series[uid]` = { count, last }.
function Validation.compterSerie(series, tueur, maintenant, fenetre_ms)
    local serie = series[tueur]
    if not serie or maintenant - serie.last > fenetre_ms then
        serie = { count = 0 }
        series[tueur] = serie
    end
    serie.count, serie.last = serie.count + 1, maintenant
    return serie.count
end

-- Une « vie » suit un joueur entre deux apparitions :
--   depuis     : heure de l'apparition
--   spectateur : vrai = jamais surveillé
--   mort       : vrai dès que sa mort est traitée
--   ped        : personnage déjà vu vivant depuis l'apparition (nil sinon)
--   zeros      : lectures de vie à 0 de suite
--   annonceDue : heure limite de l'annonce attendue après une mort constatée
--   rotation   : attendre le premier signe de vie sur la nouvelle carte

--- Vie ouverte à chaque apparition.
function Validation.nouvelleVie(ancienne, maintenant, spectateur)
    return {
        depuis = maintenant, spectateur = spectateur and true or false, mort = false, zeros = 0,
        annonceDue = ancienne and ancienne.annonceDue,
        rotation = ancienne and ancienne.rotation,
    }
end

--- Ferme la vie. `delaiAnnonce` (ms) : seulement si le serveur a constaté la
--- mort avant l'annonce du client.
function Validation.cloreVie(vie, maintenant, delaiAnnonce)
    vie = vie or Validation.nouvelleVie(nil, maintenant)
    vie.mort = true
    vie.annonceDue = delaiAnnonce and maintenant + delaiAnnonce or nil
    return vie
end

--- Vrai si l'annonce du client concerne une mort déjà traitée.
function Validation.annonceEnDouble(vie, maintenant)
    if not vie then return false end
    -- Le moteur peut encore exposer l'ancienne santé après le changement
    -- de carte. Il faut d'abord une preuve de la nouvelle apparition.
    if vie.rotation then return true end
    local limite = vie.annonceDue
    vie.annonceDue = nil
    return vie.mort or (limite ~= nil and maintenant < limite)
end

--- Met la vie à jour avec une lecture (`raison` de mortConfirmee, nil = lecture
--- ratée). Vrai quand la mort est certaine : personnage vu vivant, puis à 0
--- `regles.reads` fois de suite, hors de la grâce `regles.graceMs`.
function Validation.constaterMort(vie, ped, raison, maintenant, regles)
    if vie.rotation then return false end
    if raison == 'vivant' then
        vie.ped, vie.zeros = ped, 0
    elseif raison == 'mort' and vie.ped == ped then
        vie.zeros = vie.zeros + 1
    else
        vie.zeros = 0
    end
    return vie.zeros >= math.max(1, regles.reads) and maintenant - vie.depuis >= regles.graceMs
end

--- Un passage de surveillance : appelle traiter(uid, mode, maintenant) pour
--- chaque mort constatée. `lire(uid)` rend le résultat de mortConfirmee. Une
--- erreur (lecture ou traitement) ne cache que ce joueur, et les erreurs de
--- traitement sont rendues. Une annonce en attente a déjà ses propres relectures.
function Validation.surveillerMorts(modes, vies, enAttente, lire, maintenant, regles, traiter, afficher)
    local morts, erreurs = {}, {}
    for uid, mode in pairs(modes) do
        local vie = vies[uid]
        if mode ~= 'lobby' and vie and not vie.mort and not vie.spectateur and not enAttente[uid] then
            local _, _, raison, ped = pcall(lire, uid)
            if Validation.constaterMort(vie, ped, raison, maintenant, regles) then
                morts[#morts + 1] = { uid = uid, mode = mode, vie = vie }
            end
        end
    end
    for _, m in ipairs(morts) do
        -- Traiter une mort peut faire réapparaître les suivants (fin de manche).
        if vies[m.uid] == m.vie and modes[m.uid] == m.mode then
            local ok, erreur = pcall(traiter, m.uid, m.mode, maintenant)
            if not ok then
                local public = afficher and afficher(m.uid) or '?'
                erreurs[#erreurs + 1] = ('UID %s : %s'):format(public, tostring(erreur))
            end
        end
    end
    return erreurs
end

--- Que faire d'une annonce de mort après une lecture de la vie ?
---   'mort'     : le serveur la voit morte ;
---   'refus'    : vie illisible (personnage absent) ;
---   'attendre' : encore vivante, la vie peut être en retard. L'attente est
---                plus longue si un tireur est à créditer (attente.tueur) ;
---   'non-vue'  : encore vivante à la fin de l'attente. L'annonce est refusée
---                (ni soin, ni réapparition) ; la surveillance constate la
---                mort si la vie passe à 0 plus tard.
function Validation.suiteAnnonce(attente, morte, raison, maintenant, regles)
    if morte then return 'mort' end
    if raison ~= 'vivant' then return 'refus' end
    if attente.essai < regles.tries then return 'attendre' end
    if attente.tueur and maintenant - attente.debut < regles.damagedWaitMs then return 'attendre' end
    return 'non-vue'
end

--- Seuls les identifiants du catalogue peuvent être transmis au casier.
--- Une liste plus longue que les emplacements peut contenir des doublons
--- ou des refus. On garde alors le contrôle sur l'inventaire entier, sans
--- recopier une liste client arbitrairement longue entre deux ressources.
function Validation.filtreSelection(choix, config)
    local filtre = {}
    for _, liste in ipairs(choix) do
        for i, id in ipairs(liste) do
            if i > config.SelectionCount then return nil end
            if type(id) == 'string' and config.Weapons[id] then filtre[id] = true end
        end
    end
    return filtre
end

--- Hash des seules armes acceptées quand l'arme d'un kill vient du client :
--- catalogue du serveur, poings, et morts du jeu (explosion, véhicule).
function Validation.armesConnues(config, joaat)
    local connues = {}
    for _, arme in pairs(config.Weapons) do connues[joaat(arme.name)] = true end
    for _, liste in ipairs({ config.ShotValidation.alwaysAllowed, config.ShotValidation.forbidden }) do
        for _, nom in ipairs(liste) do connues[joaat(nom)] = true end
    end
    return connues
end

--- Arme du kill : celle du dégât vu par le serveur. Sans elle, celle du client,
--- seulement si c'est le hash (signé ou non) d'une arme de `connues`.
function Validation.armeDuKill(armeServeur, armeClient, connues)
    if armeServeur then return armeServeur end
    local hash = type(armeClient) == 'number' and math.tointeger(armeClient) or nil
    if hash and hash < 0 then hash = hash + 0x100000000 end
    return connues[hash] and hash or nil
end

--- Vérifie côté serveur que la victime est réellement morte.
---
--- `deps` = {
---   ped = function(src) -> entity,
---   health = function(entity) -> number,
---   dead = function(entity) -> boolean  (facultatif),
--- }
--- La native `dead` est testée en premier : selon la version de FXServer, la
--- santé du ped peut encore être positive au moment où l'événement de mort
--- arrive. Si elle est absente ou échoue, la santé reste le critère de repli.
--- Retourne (ok, raison, ped) ; `raison` vaut 'mort' quand ok vaut true, et
--- `ped` n'est rendu que pour 'mort' et 'vivant'.
function Validation.mortConfirmee(victime, deps)
    local joueur = math.tointeger(victime)
    if not joueur or joueur <= 0 then return false, 'joueur' end
    if type(deps) ~= 'table' or type(deps.ped) ~= 'function' or type(deps.health) ~= 'function' then
        return false, 'deps'
    end

    local ped = deps.ped(joueur)
    if not ped or ped == 0 then return false, 'ped' end

    if type(deps.dead) == 'function' then
        local ok, mort = pcall(deps.dead, ped)
        if ok and mort == true then return true, 'mort', ped end
    end

    local sante = deps.health(ped)
    if not estNombreFini(sante) then return false, 'sante' end
    if sante > 0 then return false, 'vivant', ped end

    return true, 'mort', ped
end
