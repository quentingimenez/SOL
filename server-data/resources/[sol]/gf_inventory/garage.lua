-- =============================================================================
--  gf_inventory - GARAGE (serveur)
--  Véhicules possédés par joueur (table gf_player_vehicles), gagnés dans la
--  caisse Voitures (gf_stats). Un véhicule n'est accepté que s'il est déclaré
--  dans gf_vehicles/config.lua : un véhicule ajouté au serveur (script
--  ajouter_vehicule.py) devient gagnable et s'affiche au garage sans autre
--  réglage. La voiture d'origine (véhicule de base des modes, le Bison HF) est
--  possédée par tous, sans ligne en base. La voiture équipée (table
--  gf_player_vehicle_equipped) est publiée dans Player(src).state.gf_vehicle :
--  gf_core la fait apparaître dans les modes. La custom de chaque voiture
--  (bouton CUSTOM, table gf_player_vehicle_customs) est nettoyée par gf_vehicles ;
--  celle de la voiture équipée est publiée dans Player(src).state.gf_vehicle_custom.
--  Testé par tests/lua/garage_test.lua.
-- =============================================================================

-- origine : 'admin', 'crate' (caisse de trèfles), 'pass' (récompense du pass de
-- combat) ou 'boutique' (pack payé en coins, gf_stats/boutique.lua).
local ORIGINES = { admin = true, crate = true, pass = true, boutique = true }

local function identifiant(src)
    local ok, id, jeton, uid = pcall(function() return exports.gf_db:Session(src) end)
    if ok and id and jeton and uid then return id, jeton, uid end
end

local function actuelle(src, id, jeton)
    local ok, present = pcall(function() return exports.gf_db:MemeSession(src, id, jeton) end)
    return ok and present == true
end

-- Véhicules déclarés par gf_vehicles, indexés par modèle.
local function declares()
    local parModele = {}
    if GetResourceState('gf_vehicles') ~= 'started' then return parModele end
    local ok, liste = pcall(function() return exports.gf_vehicles:GetVehicles() end)
    for _, v in ipairs(ok and type(liste) == 'table' and liste or {}) do
        if type(v) == 'table' and type(v.model) == 'string' then parModele[v.model] = v end
    end
    return parModele
end

--- Ajoute `model` au garage de `cible`. Rend true, 'granted' | 'already', ou
--- false, 'unknown' | 'offline' | 'unavailable'.
local function donner(uid, model, origine, present)
    local cible = exports.gf_db:Route(uid)
    if not cible or not GetPlayerName(cible) then return false, 'offline' end
    local id, jeton, titulaire = identifiant(cible)
    if not id or titulaire ~= uid then return false, 'unavailable' end
    origine = ORIGINES[origine] and origine or 'admin'
    if type(model) ~= 'string' or #model < 1 or #model > 32 or not declares()[model] then
        return false, 'unknown'
    end
    if present ~= nil and present() ~= true then return false, 'unavailable' end
    if not actuelle(cible, id, jeton) then return false, 'unavailable' end
    local ajoutes = MySQL.update.await(
        'INSERT IGNORE INTO gf_player_vehicles (identifier, model, origin) VALUES (?, ?, ?)',
        { id, model, origine })
    if ajoutes == 1 then return true, 'granted' end
    if ajoutes == 0 then
        local lignes = MySQL.query.await('SELECT model FROM gf_player_vehicles WHERE identifier = ? AND model = ?', { id, model })
        for _, ligne in ipairs(lignes or {}) do
            if ligne.model == model then return true, 'already' end
        end
    end
    return false, 'unavailable'
end

-- L'appelant serveur vérifie les droits. Le destinataire est l'UID de l'annuaire.
exports('GiveVehicleToLocker', function(uid, model, origine, present)
    local ok, resultat, statut = pcall(donner, uid, model, origine, present)
    if not ok then
        print('[gf_inventory] écriture du garage indisponible')
        return false, 'unavailable'
    end
    return resultat, statut
end)

-- Voiture d'origine : le véhicule de base des modes (gf_vehicles).
local function origine()
    local base = GlobalState.gf_vehicle_base
    return type(base) == 'string' and base ~= '' and base or 'gbbisonhf'
end

local function modelesPossedes(id)
    local ok, lignes = pcall(function()
        return MySQL.query.await('SELECT model FROM gf_player_vehicles WHERE identifier = ? ORDER BY obtained_at', { id })
    end)
    if not ok or type(lignes) ~= 'table' then return nil end
    local modeles = {}
    for _, ligne in ipairs(lignes) do
        if type(ligne.model) == 'string' then modeles[#modeles + 1] = ligne.model end
    end
    return modeles
end

local function possede(id, modele)
    if modele == origine() then return true end
    local modeles = modelesPossedes(id)
    if not modeles then return nil end
    for _, m in ipairs(modeles) do
        if m == modele then return true end
    end
    return false
end

-- La visite possède le dernier choix et sa révision. Une ancienne
-- requête ne peut pas publier sur le personnage qui a pris sa place.
local function visite(src)
    local v = GfVisites.lire(src)
    if v and not v.revision then v.revision = 0 end
    return v
end

local function valide(src, v, revision)
    return v.route == src and v.revision == revision and v.presente()
end

--- Custom enregistrée d'une voiture pour ce joueur, ou nil.
local function lireCustom(id, modele)
    local ok, lignes = pcall(function()
        return MySQL.query.await('SELECT props FROM gf_player_vehicle_customs WHERE identifier = ? AND model = ?',
            { id, modele })
    end)
    if not ok or type(lignes) ~= 'table' then return nil, false end
    local brut = lignes[1] and lignes[1].props
    if brut == nil then return nil, true end
    local okJson, props = pcall(json.decode, brut)
    if okJson and type(props) == 'table' then return props, true end
    return nil, false
end

-- Publie la voiture équipée et sa custom (lues par gf_core dans les modes).
local function publier(src, v, modele, revision)
    if not valide(src, v, revision) then return false end
    local props, lu = lireCustom(v.compte, modele or origine())
    if not lu or not valide(src, v, revision) then return false end
    -- Aucune attente entre les deux publications.
    v.modele = modele
    local state = Player(src).state
    state:set('gf_vehicle', modele, true)
    state:set('gf_vehicle_custom', props, true)
    return true
end

--- Garage d'un joueur : voiture d'origine, puis véhicules gagnés ou donnés,
--- encore déclarés : { { model, label, marque?, rarete?, origine?, equipped? } }.
--- Partagé avec server.lua (onglet VOITURES du casier).
local function possedes(src)
    local v = visite(src)
    if not v then return {} end
    local revision = v.revision
    local connus = declares()
    if not valide(src, v, revision) then return {} end
    local garage, vus = {}, {}
    local equipee = v.modele or origine()
    local function ajouter(modele, estOrigine)
        local voiture = connus[modele]
        if not voiture or vus[modele] then return end
        vus[modele] = true
        garage[#garage + 1] = {
            model = voiture.model, label = voiture.label or voiture.model, marque = voiture.marque, rarete = voiture.rarete,
            origine = estOrigine or nil, equipped = modele == equipee or nil,
        }
    end
    ajouter(origine(), true)
    for _, modele in ipairs(modelesPossedes(v.compte) or {}) do ajouter(modele, false) end
    if not valide(src, v, revision) then return {} end
    return garage
end

-- Le verrou sérialise les écritures des visites successives du même
-- compte. Une vérification après le seul COMMIT interviendrait trop tard.
local function enregistrer(src, v, revision, texte, params)
    local confirme = false
    local function operation(sql)
        local lignes = sql('SELECT identifier FROM gf_comptes WHERE identifier = ? FOR UPDATE', { v.compte })
        if not valide(src, v, revision) or type(lignes) ~= 'table' or not lignes[1]
            or lignes[1].identifier ~= v.compte then return false end
        local retour = sql(texte, params)
        -- La même valeur déjà équipée est aussi un succès (zéro changement).
        return type(retour) == 'table' and type(retour.affectedRows) == 'number'
            and retour.affectedRows >= 0 and valide(src, v, revision)
    end
    local commit = MySQL.startTransaction(function(sql)
        -- oxmysql annule sur false explicite, y compris si le pilote lève une erreur.
        local ok, fait = pcall(operation, sql)
        confirme = ok and fait == true
        return confirme
    end)
    return confirme and commit == true and valide(src, v, revision)
end

--- Connexion (ou redémarrage de la ressource) : reprend la voiture enregistrée
--- si elle est encore possédée et déclarée, sinon la voiture d'origine.
local function charger(src)
    local v = visite(src)
    if not v then return end
    -- Un préchargement arrivé après un clic ne l'invalide pas. En cas de
    -- chevauchement, relire la valeur après la fin de la transaction.
    if v.ecritureGarage then v.relireGarage = true return end
    local revision = v.revision + 1
    v.revision, v.lectureGarage = revision, revision
    local ok, lignes = pcall(function()
        return MySQL.query.await('SELECT model FROM gf_player_vehicle_equipped WHERE identifier = ?', { v.compte })
    end)
    if ok and type(lignes) == 'table' and valide(src, v, revision) then
        local modele = lignes[1] and lignes[1].model
        local disponible = type(modele) == 'string' and declares()[modele] ~= nil
        local possession = false
        if disponible then possession = possede(v.compte, modele) end
        -- Une lecture indisponible ne doit jamais effacer un choix confirmé.
        if possession ~= nil and valide(src, v, revision) then
            publier(src, v, possession and modele or nil, revision)
        end
    end
    if v.lectureGarage == revision then v.lectureGarage = nil end
end

local function modifier(src, modele, action, props)
    if type(modele) ~= 'string' or #modele > 32 then return false, 'unknown' end
    local v = visite(src)
    if not v then return false, 'unavailable' end
    local debut = v.revision
    if not declares()[modele] then return false, 'unknown' end
    if not valide(src, v, debut) then return false, 'unavailable' end
    local revision = debut + 1
    if v.lectureGarage or v.ecritureGarage then v.relireGarage = true end
    v.revision, v.ecritureGarage = revision, revision
    local function appliquer()
        local possession = possede(v.compte, modele)
        if possession == nil then return false, 'unavailable' end
        if not possession then return false, 'not_owned' end
        if not valide(src, v, revision) then return false, 'unavailable' end
        return action(src, v, revision, modele, props)
    end
    local ok, fait, raison = pcall(appliquer)
    if v.ecritureGarage ~= revision then return false, 'remplacee' end
    v.ecritureGarage = nil
    if v.relireGarage and v.presente() then
        v.relireGarage = nil
        -- Un équipement réussi vient de publier le modèle et la peinture.
        -- Si la demande ne change que la peinture, le modèle d'une requête
        -- précédente peut avoir été validé pendant notre attente.
        if not ok or not fait or props ~= nil then charger(src) end
    end
    if not ok or not v.presente() then return false, 'unavailable' end
    return fait, raison
end

local function choisir(src, v, revision, modele)
    if not enregistrer(src, v, revision,
        'INSERT INTO gf_player_vehicle_equipped (identifier, model) VALUES (?, ?) ON DUPLICATE KEY UPDATE model = VALUES(model)',
        { v.compte, modele }) then return false, 'unavailable' end
    return publier(src, v, modele, revision)
end

local function equiper(src, modele)
    return modifier(src, modele, choisir)
end

--- Custom d'une voiture possédée, pour le menu CUSTOM (nil sans custom).
local function custom(src, modele)
    local id, jeton = identifiant(src)
    if not id or type(modele) ~= 'string' then return nil end
    local props, lu = lireCustom(id, modele)
    if actuelle(src, id, jeton) then return props, lu end
    return nil, false
end

--- Enregistre la custom d'une voiture possédée, nettoyée par gf_vehicles. Rend
--- true, ou false, 'unknown' | 'not_owned' | 'unavailable'.
local function personnaliser(src, v, revision, modele, props)
    local propre = exports.gf_vehicles:SanitizeCustom(props)
    if type(propre) ~= 'table' or not valide(src, v, revision) then return false, 'unavailable' end
    if not enregistrer(src, v, revision,
        'INSERT INTO gf_player_vehicle_customs (identifier, model, props) VALUES (?, ?, ?) '
            .. 'ON DUPLICATE KEY UPDATE props = VALUES(props)',
        { v.compte, modele, json.encode(propre) }) then return false, 'unavailable' end
    if modele == (v.modele or origine()) then Player(src).state:set('gf_vehicle_custom', propre, true) end
    return true
end

local function enregistrerCustom(src, modele, props)
    return modifier(src, modele, personnaliser, props)
end

GFGarage = {
    possedes = possedes, equiper = equiper, charger = charger,
    custom = custom, enregistrerCustom = enregistrerCustom,
}

exports('GetOwnedVehicles', possedes)
