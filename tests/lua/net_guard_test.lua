-- =============================================================================
--  Garde réseau de gf_core (net_guard.lua et server_net_guard.lua), SEC-06.
--  Lancement (depuis la racine du dépôt) : lua5.4 tests/lua/net_guard_test.lua
--  Les vrais fichiers sont chargés dans un faux FXServer : on émet l'événement
--  de jeu comme FXServer (expéditeur en chaîne), puis on regarde s'il est
--  annulé et ce qui est écrit au journal.
-- =============================================================================

package.path = (os.getenv('GF_ROOT') or '.') .. '/tests/lua/lib/?.lua;' .. package.path
local T = require('assert')
local F = require('fivem')

local CORE = 'server-data/resources/[sol]/gf_core/'

-- Types d'entité et de population de FXServer (ServerGameState.h, ePopType).
local PED, VEHICULE, OBJET = 1, 2, 3
local AMBIANT, PERMANENT, MISSION = 5, 6, 7
local PROPRIETAIRE_PAR_DEFAUT = 7

--- Charge le garde. Renvoie un etat avec :
---   etat.poser(netId, champs) : entité réseau connue du serveur sous cet identifiant ;
---   etat.creer(champs)        : entityCreating, renvoie true si l'entité est refusée ;
---   etat.emettre(nom, ...)    : émet un événement, renvoie true s'il est annulé.
local function charger(reglages)
    reglages = reglages or {}
    local etat = { annule = false, journal = {}, entites = {}, netIds = {} }
    -- Comme FXServer : un natif appelé sur une entité absente lève une erreur.
    local function entite(handle, typeA, typeB)
        local e = etat.entites[handle] or error('natif appelé sur une entité absente')
        if typeA and e.type ~= typeA and e.type ~= typeB then error('natif appelé sur le mauvais type') end
        return e
    end

    local sb = F.sandbox({
        resource = 'gf_core',
        exports = { gf_db = require('visites')({
            uid = function(id) return (etat.decalage or 5400) + id end,
            jeton = function() return etat.jeton end,
        }) },
        globals = {
            CancelEvent = function() etat.annule = true end,
            GetPlayerName = function(src)
                if src == 99 then return nil end
                return 'Joueur' .. tostring(src)
            end,
            DoesEntityExist = function(h) return etat.entites[h] ~= nil end,
            NetworkGetEntityFromNetworkId = function(id) return etat.netIds[id] or 0 end,
            GetEntityType = function(h) return entite(h).type end,
            NetworkGetEntityOwner = function(h) return entite(h).proprietaire or -1 end,
            IsPedAPlayer = function(h) return entite(h, PED).joueur or false end,
            GetEntityPopulationType = function(h) return entite(h, PED, VEHICULE).population end,
            GetEntityModel = function(h) return entite(h).modele end,
            GetEntityScript = function(h) return entite(h).script end,
            print = function(texte) etat.journal[#etat.journal + 1] = texte end,
        },
    })
    if reglages.versions ~= nil then
        sb.env.GlobalState.gf_vehicle_versions = reglages.versions
    end
    sb:load('server-data/resources/[sol]/gf_db/visites.lua')
    sb:load(CORE .. 'config.lua')
    sb:load(CORE .. 'config_serveur.lua')
    if reglages.config then reglages.config(sb.env.Config) end
    sb:load(CORE .. 'shot_validation.lua')
    sb:load(CORE .. 'state_guard.lua')
    sb:load(CORE .. 'roles.lua')
    sb:load(CORE .. 'joueurs.lua')
    sb:load(CORE .. 'net_guard.lua')
    sb:load(CORE .. 'server_net_guard.lua')

    function etat.emettre(nom, ...)
        etat.annule = false
        sb:emit(nom, ...)
        return etat.annule
    end
    --- Ajoute une entité au serveur ; renvoie son handle.
    local function ajouter(champs)
        local handle = #etat.entites + 1
        champs.proprietaire = champs.proprietaire or PROPRIETAIRE_PAR_DEFAUT
        etat.entites[handle] = champs
        return handle
    end
    function etat.poser(netId, champs)
        etat.netIds[netId] = ajouter(champs)
        return etat.netIds[netId]
    end
    function etat.creer(champs)
        return etat.emettre('entityCreating', ajouter(champs))
    end
    function etat.hash(nom) return sb.env.ShotValidation.joaat(nom) end
    --- Le même hash, comme le rend un natif : entier signé sur 32 bits.
    function etat.signe(nom)
        local h = etat.hash(nom)
        return h >= 0x80000000 and h - 0x100000000 or h
    end
    etat.sb = sb
    return etat
end

local function contient(texte, motif)
    return type(texte) == 'string' and texte:find(motif, 1, true) ~= nil
end

-- ---------------------------------------------------------------- personnages
-- Contenu d'un événement qui vise le personnage d'identifiant id.
local VISANT = {
    giveWeaponEvent = function(id) return { pedId = id, weaponType = 453432689, ammo = 100, givenAsPickup = false } end,
    removeWeaponEvent = function(id) return { pedId = id, weaponType = 453432689 } end,
    removeAllWeaponsEvent = function(id) return { pedId = id } end,
    clearPedTasksEvent = function(id) return { pedId = id, immediately = true } end,
    startProjectileEvent = function(id) return { ownerId = id, projectileHash = 1, weaponHash = 2, targetEntity = 0 } end,
    ptFxEvent = function(id) return { effectHash = 111, assetHash = 222, isOnEntity = true, entityNetId = id } end,
    fireEvent = function(id) return { { { fireId = 3, isEntity = true, entityGlobalId = id } } } end,
}

local refusSystematiques = { giveWeaponEvent = "don d'arme réseau", startProjectileEvent = 'projectile réseau' }

for nom, donnees in pairs(VISANT) do
    -- Personnage d'un autre joueur (propriétaire 8) : annulé et journalisé.
    local g = charger()
    g.poser(12, { type = PED, proprietaire = 8 })
    T.check(g.emettre(nom, '7', donnees(12)), nom .. ' : personnage d\'un autre joueur : annulé')
    T.equal(#g.journal, 1, nom .. ' : une ligne de journal')
    T.check(contient(g.journal[1], '[gf_core] ' .. nom .. ' refusé pour Joueur7 (UID 5407) : personnage réseau=12, propriétaire UID 5408'),
        nom .. ' : journal avec l\'événement, le joueur et le personnage, reçu ' .. tostring(g.journal[1]))

    -- Les dons et projectiles ne sont jamais relayés, même sans cible connue.
    local interdit = refusSystematiques[nom] ~= nil
    -- Son propre personnage (propriétaire 7).
    local soi = charger()
    soi.poser(12, { type = PED, proprietaire = 7 })
    T.equal(soi.emettre(nom, '7', donnees(12)), interdit, nom .. ' : son propre personnage')
    T.equal(#soi.journal, interdit and 1 or 0, nom .. ' : journal sur soi')

    -- Personnage inconnu du serveur (clone local de la killcam, pas encore reçu).
    T.equal(charger().emettre(nom, '7', donnees(12)), interdit, nom .. ' : personnage inconnu')

    -- Véhicule d'un autre joueur (armes de véhicule, feux, effets).
    local vehicule = charger()
    vehicule.poser(12, { type = VEHICULE, proprietaire = 8 })
    T.equal(vehicule.emettre(nom, '7', donnees(12)), interdit, nom .. ' : véhicule d\'un autre joueur')

    -- Propriétaire inconnu.
    local sans = charger()
    sans.poser(12, { type = PED, proprietaire = -1 })
    T.equal(sans.emettre(nom, '7', donnees(12)), interdit, nom .. ' : sans propriétaire')

    -- Retour arrière : une ligne de config à false laisse passer, sans journal.
    local ouvert = charger({ config = function(c) c.NetGuard[nom] = false end })
    ouvert.poser(12, { type = PED, proprietaire = 8 })
    T.check(not ouvert.emettre(nom, '7', donnees(12)), nom .. ' : config à false : laissé passer')
    T.equal(#ouvert.journal, 0, nom .. ' : config à false : pas de journal')

    -- Expéditeur inconnu : il ne peut pas être « soi-même », donc annulé, sans journal.
    local anonyme = charger()
    anonyme.poser(12, { type = PED, proprietaire = 8 })
    T.check(anonyme.emettre(nom, nil, donnees(12)), nom .. ' : expéditeur absent : annulé')
    T.equal(#anonyme.journal, 0, nom .. ' : expéditeur absent : pas de journal')

    -- Contenu absent ou identifiants invalides : même politique, sans erreur.
    T.equal(charger().emettre(nom, '7', nil), interdit, nom .. ' : contenu absent')
    local invalide = charger()
    invalide.poser(12, { type = PED, proprietaire = 8 })
    T.equal(invalide.emettre(nom, '7', { pedId = '12', ownerId = '12', entityNetId = '12', isOnEntity = true }),
        interdit, nom .. ' : identifiant en chaîne')
    T.equal(invalide.emettre(nom, '7', { pedId = -3, ownerId = 12.5, entityNetId = 0 }),
        interdit, nom .. ' : identifiant négatif, fractionnaire ou nul')
    -- Identifiant hors des 13 bits du jeu : jamais lu, même si une entité le porte.
    invalide.poser(9000, { type = PED, proprietaire = 8 })
    T.equal(invalide.emettre(nom, '7', donnees(9000)), interdit, nom .. ' : identifiant hors 13 bits')
end

-- ---------------------------------------------------------------- effets et feux
do
    local g = charger()
    g.poser(12, { type = PED, proprietaire = 8 })
    -- Effet ou feu sans entité : rien à viser, donc laissé passer.
    T.check(not g.emettre('ptFxEvent', '7', { effectHash = 1, assetHash = 2, isOnEntity = false, entityNetId = 12 }),
        'effet monde : laissé passer même avec un identifiant')
    T.check(not g.emettre('fireEvent', '7', { { { fireId = 3, isEntity = false, entityGlobalId = 12 } } }),
        'feu sans entité : laissé passer')
    -- Un feu sur soi et un feu sur autrui dans le même message : un seul suffit.
    g.poser(13, { type = PED, proprietaire = 7 })
    T.check(g.emettre('fireEvent', '7', { { { fireId = 3, isEntity = true, entityGlobalId = 13 },
        { fireId = 4, isEntity = true, entityGlobalId = 12 } } }), 'feux mêlés : un feu sur autrui suffit')
    -- Liste de feux sans enveloppe : même décision.
    T.check(g.emettre('fireEvent', '7', { { fireId = 4, isEntity = true, entityGlobalId = 12 } }),
        'liste sans enveloppe, feu sur autrui : annulé')
    T.check(not g.emettre('fireEvent', '7', { { fireId = 3, isEntity = true, entityGlobalId = 13 } }),
        'liste sans enveloppe, feu sur soi : laissé passer')
    T.check(not g.emettre('fireEvent', '7', {}), 'feu vide : laissé passer')
    T.check(not g.emettre('ptFxEvent', '7', { isOnEntity = true }), 'effet sans identifiant : laissé passer')
end

-- ---------------------------------------------------------------- projectiles
do
    local g = charger()
    g.poser(12, { type = PED, proprietaire = 8 })
    T.check(g.emettre('startProjectileEvent', '7', { ownerId = 12, weaponHash = g.signe('WEAPON_RPG') }),
        'roquette d\'un autre joueur : annulée')
    T.check(contient(g.journal[1], 'startProjectileEvent refusé'), 'roquette : journalisée')
    T.check(g.emettre('startProjectileEvent', '7', { ownerId = 14, weaponHash = g.signe('WEAPON_RPG') }),
        'roquette tirée par un personnage inconnu : annulée')

    -- Aucun projectile autorisé depuis un personnage ou un véhicule.
    g.poser(15, { type = PED, proprietaire = 7 })
    T.check(g.emettre('startProjectileEvent', '7', { ownerId = 15, weaponHash = g.signe('WEAPON_RPG') }),
        'roquette de son propre personnage : annulée')
    local v = charger()
    v.poser(12, { type = VEHICULE, proprietaire = 8 })
    T.check(v.emettre('startProjectileEvent', '7', { ownerId = 12, weaponHash = v.signe('VEHICLE_WEAPON_PLANE_ROCKET') }),
        'arme de véhicule d\'un autre joueur : annulée')
end

-- ---------------------------------------------------------------- journal limité
do
    local g = charger()
    g.poser(12, { type = PED, proprietaire = 8 })  -- personnage de 8, visé par 7
    g.poser(14, { type = PED, proprietaire = 7 })  -- personnage de 7, visé par 8
    local function feu(id) return { { { fireId = 3, isEntity = true, entityGlobalId = id } } } end

    for _ = 1, 5 do T.check(g.emettre('fireEvent', '7', feu(12)), 'rafale : chaque feu annulé') end
    T.equal(#g.journal, 1, 'rafale : une seule ligne')
    -- Un autre événement (arme retirée) a sa propre limite.
    g.emettre('removeWeaponEvent', '7', { pedId = 12, weaponType = 1 })
    T.equal(#g.journal, 2, 'chaque événement a sa propre limite')
    -- Un autre joueur a sa propre limite.
    g.emettre('fireEvent', '8', feu(14))
    T.equal(#g.journal, 3, 'chaque joueur a sa propre limite')

    local delai = g.sb.env.Config.NetGuardLogIntervalMs
    g.sb:advance(delai - 1)
    g.emettre('fireEvent', '7', feu(12))
    T.equal(#g.journal, 3, 'avant la fin du délai : pas de ligne')
    g.sb:advance(1)
    g.emettre('fireEvent', '7', feu(12))
    T.equal(#g.journal, 4, 'à la fin du délai : une ligne')
    T.check(contient(g.journal[4], '5 autres'), 'les refus tus sont comptés, reçu ' .. tostring(g.journal[4]))
    T.check(not contient(g.journal[1], 'autres'), 'premier refus : rien à compter')

    g.emettre('fireEvent', '8', feu(14))
    T.equal(#g.journal, 5, 'joueur 8 : son délai est écoulé, nouvelle ligne')
    -- Départ du joueur 7 : sa limite est oubliée, celle de 8 reste.
    g.sb.env.source = 7
    for _, fn in ipairs(g.sb.events.playerDropped or {}) do fn() end
    g.emettre('fireEvent', '8', feu(14))
    T.equal(#g.journal, 5, 'départ de 7 : la limite de 8 reste en place')
    g.emettre('fireEvent', '7', feu(12))
    T.equal(#g.journal, 6, 'départ de 7 : sa limite est oubliée')
end

-- ---------------------------------------------------------------- entités : véhicules
local VERSIONS = { gbbisonhf = '123', keyhawk = '456' }
for _, cause in ipairs({ 'personne', 'visite' }) do
    local g = charger({ versions = VERSIONS })
    local function voiture()
        return g.creer({ type = VEHICULE, population = MISSION, modele = g.hash('keyhawk') })
    end
    for _ = 1, 8 do T.check(not voiture(), cause .. ' : crédits initiaux') end
    T.check(voiture(), cause .. ' : débit plafonné')
    if cause == 'personne' then g.decalage = 6500 end
    g.jeton = 'suivante'
    T.check(not voiture(), cause .. ' : le nouveau joueur conserve son budget')
    for _ = 1, 7 do voiture() end
    T.check(voiture(), cause .. ' : la nouvelle visite reste plafonnée')
    T.equal(#g.journal, 2, cause .. ' : deux alertes pour deux visites')
end

do
    local g = charger({ versions = VERSIONS })
    local function voiture(modele, population) return { type = VEHICULE, population = population, modele = modele } end

    T.check(not g.creer(voiture(g.signe('gbbisonhf'), MISSION)), 'véhicule de mode : accepté (hash signé)')
    T.check(not g.creer(voiture(g.hash('keyhawk'), MISSION)), 'véhicule du garage : accepté (hash non signé)')
    T.equal(#g.journal, 0, 'véhicules normaux : pas de journal')
    T.check(g.creer(voiture(g.signe('hydra'), MISSION)), 'véhicule hors catalogue : refusé')
    T.check(contient(g.journal[1], 'entityCreating refusé pour Joueur7 (UID 5407)'), 'véhicule refusé : journalisé')
    T.check(contient(g.journal[1], ('vehicule modele=%d'):format(g.hash('hydra'))),
        'véhicule refusé : modèle dans le journal, reçu ' .. tostring(g.journal[1]))

    -- Jamais un véhicule du décor (circulation, véhicule permanent du jeu), ni une donnée que le serveur n'a pas.
    T.check(not g.creer(voiture(g.signe('hydra'), AMBIANT)), 'circulation : jamais refusée')
    T.check(not g.creer(voiture(g.signe('hydra'), PERMANENT)), 'véhicule permanent du jeu : jamais refusé')
    T.check(not g.creer(voiture(g.signe('hydra'), 0)), 'population inconnue : laissé passer')
    T.check(not g.creer(voiture(g.signe('hydra'), nil)), 'population absente : laissé passer')
    T.check(not g.creer(voiture(0, MISSION)), 'modèle pas encore reçu : laissé passer')
    T.check(not g.creer(voiture(nil, MISSION)), 'modèle illisible : laissé passer')
end

do
    -- Catalogue pas encore publié (gf_vehicles absent) : on ne bloque personne.
    local sans = charger()
    T.check(not sans.creer({ type = VEHICULE, population = MISSION, modele = sans.signe('hydra') }),
        'catalogue absent : laissé passer')
    local vide = charger({ versions = {} })
    T.check(not vide.creer({ type = VEHICULE, population = MISSION, modele = vide.signe('hydra') }),
        'catalogue vide : laissé passer')
    local faux = charger({ versions = 'x' })
    T.check(not faux.creer({ type = VEHICULE, population = MISSION, modele = faux.signe('hydra') }),
        'catalogue illisible : laissé passer')
    -- Le catalogue publié plus tard (redémarrage de gf_vehicles) est relu.
    local g = charger({ versions = VERSIONS })
    T.check(g.creer({ type = VEHICULE, population = MISSION, modele = g.signe('nouvelle') }), 'pas encore au catalogue')
    g.sb.env.GlobalState.gf_vehicle_versions = { nouvelle = '1' }
    g.sb:advance(g.sb.env.Config.NetGuardAllowed.vehiclesCacheMs - 1)
    T.check(g.creer({ type = VEHICULE, population = MISSION, modele = g.signe('nouvelle') }), 'catalogue gardé en mémoire')
    g.sb:advance(1)
    T.check(not g.creer({ type = VEHICULE, population = MISSION, modele = g.signe('nouvelle') }), 'catalogue relu')
    -- Modèle ajouté à la main dans la config.
    local plus = charger({ versions = VERSIONS, config = function(c) c.NetGuardAllowed.vehicles = { 'sultan' } end })
    T.check(not plus.creer({ type = VEHICULE, population = MISSION, modele = plus.signe('sultan') }),
        'modèle de la config : accepté')
    T.check(plus.creer({ type = VEHICULE, population = MISSION, modele = plus.signe('hydra') }),
        'modèle de la config : les autres restent refusés')
end

-- ---------------------------------------------------------------- entités : personnages
do
    local g = charger({ versions = VERSIONS })
    local singe = g.signe('a_c_chimp')
    T.check(g.creer({ type = PED, population = MISSION, modele = singe, joueur = false }), 'personnage étranger : refusé')
    T.check(contient(g.journal[1], ('ped modele=%d'):format(g.hash('a_c_chimp'))), 'personnage refusé : journalisé')
    T.check(not g.creer({ type = PED, population = MISSION, modele = singe, joueur = 1 }),
        'joueur : jamais refusé (natif BOOL rendu 1)')
    T.check(not g.creer({ type = PED, population = MISSION, modele = singe, joueur = true }), 'joueur : jamais refusé')
    T.check(g.creer({ type = PED, population = MISSION, modele = singe, joueur = 0 }), 'BOOL rendu 0 : pas un joueur')
    T.check(not g.creer({ type = PED, population = AMBIANT, modele = singe }), 'piéton du décor : jamais refusé')
    T.check(not g.creer({ type = PED, population = MISSION, modele = 0 }), 'personnage sans modèle : laissé passer')
    for _, modele in ipairs({ 'mp_m_freemode_01', 'mp_f_freemode_01' }) do
        T.check(not g.creer({ type = PED, population = MISSION, modele = g.signe(modele) }),
            'aperçu du Casier (' .. modele .. ') : accepté')
    end
end

-- ---------------------------------------------------------------- entités : objets
do
    local g = charger({ versions = VERSIONS })
    T.check(g.creer({ type = OBJET, script = 'spawnmanager', modele = 5 }), 'objet créé par un script : refusé')
    T.check(contient(g.journal[1], 'objet modele=5'), 'objet refusé : journalisé, reçu ' .. tostring(g.journal[1]))
    T.check(not g.creer({ type = OBJET, script = nil, modele = 5 }), 'objet du jeu (débris, arme au sol) : laissé passer')
    T.check(not g.creer({ type = OBJET, script = '', modele = 5 }), 'objet sans script : laissé passer')
    T.check(not g.creer({ type = OBJET, script = 'gf_thumbs', modele = 5 }), 'studio photo : accepté')
    -- Un modèle illisible ne casse pas la ligne de journal.
    local h = charger()
    T.check(h.creer({ type = OBJET, script = 'spawnmanager', modele = nil }), 'objet sans modèle : refusé')
    T.equal(#h.journal, 1, 'objet sans modèle : journalisé')
    T.check(not g.creer({ type = 0, script = 'spawnmanager' }), 'type inconnu : laissé passer')
end

do
    local g = charger({ versions = VERSIONS })
    -- Entité déjà supprimée : aucun natif appelé, rien d'annulé.
    T.check(not g.emettre('entityCreating', 4242), 'entité disparue : ignorée')
    -- Propriétaire inconnu : refusé, sans journal par joueur.
    T.check(g.creer({ type = VEHICULE, population = MISSION, modele = g.signe('hydra'), proprietaire = -1 }),
        'sans propriétaire : refusé')
    T.equal(#g.journal, 0, 'sans propriétaire : pas de ligne par joueur')

    local ouvert = charger({ versions = VERSIONS, config = function(c) c.NetGuard.entityCreating = false end })
    T.check(not ouvert.creer({ type = VEHICULE, population = MISSION, modele = ouvert.signe('hydra') }),
        'entityCreating : config à false')
    T.equal(#ouvert.journal, 0, 'entityCreating : config à false, pas de journal')
end

-- Rafales sur son propre personnage et effets sans cible.
for nom, donnees in pairs(VISANT) do
    local g = charger()
    g.poser(12, { type = PED, proprietaire = 7 })
    local recus = 0
    for _ = 1, 200 do
        if not g.emettre(nom, '7', donnees(12)) then recus = recus + 1 end
    end
    T.equal(#g.journal, 1, nom .. ' : refus regroupés')
    local refus = refusSystematiques[nom]
    T.check(contient(g.journal[1], refus or 'débit'), nom .. ' : motif explicite')
    if refus then
        T.equal(recus, 0, nom .. ' : aucune action relayée, même en rafale')
        -- Observer chaque motif après la rafale, y compris quand le rejet
        -- systématique masque le retour des crédits dans le résultat.
        g.sb.env.Config.NetGuardLogIntervalMs = 0
        T.check(g.emettre(nom, '7', donnees(12)), nom .. ' : rafale refusée')
        T.check(contient(g.journal[2], 'débit'), nom .. ' : réserve épuisée')
        T.check(g.emettre(nom, '8', donnees(13)), nom .. ' : autre joueur refusé')
        T.check(contient(g.journal[3], refus), nom .. ' : autre réserve intacte')
        g.sb:advance(1000)
        T.check(g.emettre(nom, '7', donnees(12)), nom .. ' : refus maintenu')
        T.check(contient(g.journal[4], refus), nom .. ' : réserve rechargée')
    else
        T.check(recus >= 10 and recus < 200, nom .. ' : rafale bornée')
        T.check(not g.emettre(nom, '8', donnees(13)), nom .. ' : autre joueur indépendant')
        g.sb:advance(1000)
        T.check(not g.emettre(nom, '7', donnees(12)), nom .. ' : reprise après attente')
    end
end

do
    local g = charger({ versions = VERSIONS })
    local function voiture()
        return g.creer({ type = VEHICULE, population = MISSION, modele = g.hash('keyhawk') })
    end
    for _ = 1, 8 do T.check(not voiture(), 'rafale initiale de véhicules permise') end
    T.check(voiture(), 'véhicule en surnombre refusé')
    T.check(not g.emettre('fireEvent', '7', {}), 'budget indépendant par catégorie')
    g.sb:advance(999)
    T.check(voiture(), 'crédit incomplet')
    g.sb:advance(1)
    T.check(not voiture(), 'un véhicule de nouveau permis')
    T.check(voiture(), 'les refus ne donnent aucun crédit')
    g.sb.env.source = '7'
    for _, fn in ipairs(g.sb.events.playerDropped) do fn() end
    T.check(not voiture(), 'identifiant réutilisé après le départ')
    for _ = 1, 100 do
        g.creer({ type = PED, population = MISSION, modele = g.hash('mp_m_freemode_01') })
        g.creer({ type = OBJET, script = 'gf_thumbs' })
        g.emettre('ptFxEvent', '7', { isOnEntity = false })
    end
    T.check(g.creer({ type = PED, population = MISSION, modele = g.hash('mp_m_freemode_01') }), 'clones limités')
    T.check(g.creer({ type = OBJET, script = 'gf_thumbs' }), 'objets de script limités')
    T.check(g.emettre('ptFxEvent', '7', { isOnEntity = false }), 'effets sans cible limités')
    T.check(not g.creer({ type = PED, population = MISSION, joueur = true }), 'joueur toujours permis')
    T.check(not g.creer({ type = PED, population = AMBIANT }), 'piéton du décor toujours permis')
    T.check(not g.creer({ type = OBJET }), 'débris toujours permis')
end

do
    local g = charger()
    T.check(not g.emettre('ptFxEvent', '7', { scale = 5 }), 'effet à la limite')
    for _, taille in ipairs({ 5.1, math.huge, 0/0, '6', -10 }) do
        T.check(g.emettre('ptFxEvent', '7', { scale = taille }), 'effet hors limites : ' .. tostring(taille))
    end
    T.equal(#g.journal, 1, 'effets refusés regroupés')
    T.check(contient(g.journal[1], 'échelle'), 'motif du refus de particules')
end

do
    local g = charger()
    for _ = 1, 96 do
        T.check(not g.emettre('ptFxEvent', '7', {}), 'effet dans la réserve')
        T.check(g.emettre('startProjectileEvent', '7', {}), 'projectile refusé même dans la réserve')
    end
    T.check(g.emettre('fireEvent', '7', {}), 'plafond partagé entre événements')
    T.check(not g.emettre('fireEvent', '8', {}), 'plafond propre au joueur')
    T.check(not g.creer({ type = OBJET, script = 'gf_thumbs' }), 'créations indépendantes des effets')
    g.sb:advance(1000)
    for _ = 1, 8 do T.check(not g.emettre('fireEvent', '7', {}), 'recharge après saturation') end
end

do
    local g = charger()
    for _ = 1, 32 do T.check(not g.creer({ type = OBJET, script = 'gf_thumbs' }), 'objet autorisé') end
    for _ = 1, 8 do
        T.check(not g.creer({ type = PED, population = MISSION, modele = g.hash('mp_m_freemode_01') }), 'aperçu permis')
    end
    T.check(g.creer({ type = VEHICULE, population = MISSION }), 'plafond commun aux créations')
    T.check(not g.creer({ type = PED, population = MISSION, joueur = true }), 'aucune entrave au joueur')
    T.check(not g.creer({ type = VEHICULE, population = AMBIANT }), 'aucune entrave au décor')
    g.sb:advance(1000)
    for _ = 1, 8 do T.check(not g.creer({ type = VEHICULE, population = MISSION }), 'refus sans pénalité') end
end

do
    local g, alertes = charger(), {}
    g.sb.env.AddEventHandler('gf:anomalie', function(a) alertes[#alertes + 1] = a end)
    g.poser(12, { type = PED, proprietaire = 8 })
    g.emettre('removeAllWeaponsEvent', '8', { pedId = 12 })
    T.equal(#alertes, 0, 'aucune alerte sur action légitime')
    for _ = 1, 50 do g.emettre('giveWeaponEvent', '7', { pedId = 12 }) end
    T.equal(#alertes, 1, 'refus réseau groupés dans le journal')
    local premiere = alertes[1] or {}
    T.equal(premiere.src, 7, 'seul l’expéditeur est signalé')
    T.equal(premiere.type, 'refus-reseau', 'type de signalement')
    T.equal(premiere.evenement, 'giveWeaponEvent', 'nom de l’événement refusé')
    g.sb:advance(60000)
    g.emettre('giveWeaponEvent', '7', { pedId = 12 })
    T.equal((alertes[2] or {}).ignores, 49, 'compteur des répétitions')
end

-- Propriété de débit sur des séquences reproductibles, par joueur.
do
    local g = charger()
    local etat, acceptes, instant = {}, {}, 0
    local noms = { 'vehicule', 'objet', 'personnage' }
    math.randomseed(247)
    for _ = 1, 20000 do
        local src = math.random(1, 8)
        instant = instant + math.random(0, 2)
        if not g.sb.env.GardeReseau.debitDepasse(etat, src, noms[math.random(3)], instant) then
            acceptes[src] = (acceptes[src] or 0) + 1
            assert(acceptes[src] <= 40 + instant * 10 / 1000, 'dépassement du débit cumulé')
        end
    end
    for src = 1, 8 do
        T.check((acceptes[src] or 0) >= 180, 'reprise progressive pour le joueur ' .. src)
    end
end

T.finish('net_guard_test')
