Config = {}

-- Véhicules disponibles sur le serveur (don F10, caisse Voitures, garage du casier).
-- Pour en ajouter un : py scripts/ajouter_vehicule.py <pack> --nom "Nom" (voir
-- docs/ajouter-un-modele.md) : il copie les fichiers, les déclare et ajoute la ligne ici.
-- Photo du menu : /thumbs vehicles <modèle> en jeu (gf_thumbs) ; sans photo, une silhouette.
-- caisse = true : véhicule gagnable dans la caisse Voitures du lobby (gf_stats),
-- puis rangé au garage du casier (gf_inventory). rarete = commun, rare (défaut),
-- epique ou legendaire. Le script d'ajout pose caisse = true.
-- Le Bison HF, véhicule de base des modes, reste hors de la caisse.
Config.Vehicles = {
    { model = 'gstbisxl3', label = 'Bison XL Hellfire', caisse = true },
    { model = 'keyhawk',   label = 'Jeep Trackhawk', caisse = true },
    { model = 'gbbisonhf', label = 'Bison HF' },
    { model = 'astronmans', label = 'Astron Mansory', caisse = true },
}

-- Voitures d'un gros pack, hors Git (ADR 0009) : ressource carspack écrite par
-- py scripts/installer_carspack.py <pack.zip>. Sa liste (vehicules.json) s'ajoute
-- ici ; sans la ressource, rien ne change. Un modèle déjà déclaré au-dessus garde
-- sa ligne. Le serveur republie la liste (GlobalState.gf_vehicle_pack) pour le
-- client qui n'aurait pas encore les fichiers de carspack.
local RARETES_PACK = { commun = true, rare = true, epique = true, legendaire = true }

function Config.AjouterPack(liste)
    if type(liste) ~= 'table' then return 0 end
    local connus, ajoutes = {}, 0
    for _, v in ipairs(Config.Vehicles) do connus[v.model] = true end
    for _, v in ipairs(liste) do
        local modele = type(v) == 'table' and v.model
        if type(modele) == 'string' and modele:match('^[%w_]+$') and not connus[modele] then
            Config.Vehicles[#Config.Vehicles + 1] = {
                model = modele,
                label = type(v.label) == 'string' and v.label:sub(1, 48) or modele,
                caisse = v.caisse == true,
                rarete = RARETES_PACK[v.rarete] and v.rarete or nil,
                version = type(v.version) == 'string' and v.version or nil,
                pack = 'carspack',
            }
            connus[modele] = true
            ajoutes = ajoutes + 1
        end
    end
    return ajoutes
end

do
    local brut = LoadResourceFile('carspack', 'vehicules.json')
    if brut and brut ~= '' then
        local ok, liste = pcall(json.decode, brut)
        if ok then Config.AjouterPack(liste) end
    end
end

-- Véhicule de base des modes (redzone, attaque de zone). Seul un choix versionné
-- enregistré dans custom/custom.json l'emporte (commande /customveh retirée).
Config.DefaultModel = 'gbbisonhf'

-- Custom du véhicule de base tant qu'aucun admin n'en a enregistré une :
-- noir intégral (carrosserie, nacré, jantes, vitres).
Config.DefaultCustom = {
    paintType = 0,
    primary = { r = 0, g = 0, b = 0 },
    secondary = { r = 0, g = 0, b = 0 },
    pearl = 0,
    wheelColor = 0,
    windowTint = 1,
    mods = {},
}

-- Fichier où le véhicule de base et les customs sont enregistrés (dans la ressource)
-- Format : { baseVersion = 2, base = modèle, customs = { [modèle] = { ...propriétés... } } }.
-- Plus tard : un véhicule et une custom par joueur et par mode.
Config.CustomFile = 'custom/custom.json'

-- Pièces proposées dans le menu (types de mods GTA). Seules celles que le modèle
-- possède réellement s'affichent. Pas de pièces de performance (moteur, freins...)
-- pour garder les véhicules égaux.
Config.ModSlots = {
    { type = 0,  label = 'Aileron' },
    { type = 1,  label = 'Pare-chocs avant' },
    { type = 2,  label = 'Pare-chocs arrière' },
    { type = 3,  label = 'Bas de caisse' },
    { type = 4,  label = 'Échappement' },
    { type = 5,  label = 'Arceau' },
    { type = 6,  label = 'Calandre' },
    { type = 7,  label = 'Capot' },
    { type = 8,  label = 'Aile gauche' },
    { type = 9,  label = 'Aile droite' },
    { type = 10, label = 'Toit' },
    { type = 25, label = 'Support de plaque' },
    { type = 48, label = 'Motif (livrée)' },
}

Config.PaintTypes = { 'Normal', 'Métallisé', 'Nacré', 'Mat', 'Métal', 'Chrome' }

Config.WheelTypes = { 'Sport', 'Muscle', 'Lowrider', 'SUV', 'Tout-terrain', 'Tuner', 'Moto', 'Haut de gamme' }

Config.WindowTints = { 'Aucune', 'Noir intégral', 'Fumé foncé', 'Fumé clair', 'Origine', 'Limousine', 'Vert' }

Config.PlateStyles = { 'Bleu sur blanc 1', 'Jaune sur noir', 'Jaune sur bleu', 'Bleu sur blanc 2', 'Bleu sur blanc 3', 'Yankton' }

Config.XenonColors = { 'Blanc', 'Bleu', 'Bleu électrique', 'Vert menthe', 'Vert citron', 'Jaune', 'Doré',
    'Orange', 'Rouge', 'Rose poney', 'Rose vif', 'Violet', 'Lumière noire' }

-- Couleurs GTA (index) pour le nacré et les jantes
Config.GameColors = {
    { id = 0,   label = 'Noir' },
    { id = 4,   label = 'Argent' },
    { id = 111, label = 'Blanc' },
    { id = 27,  label = 'Rouge' },
    { id = 38,  label = 'Orange' },
    { id = 89,  label = 'Jaune' },
    { id = 92,  label = 'Vert citron' },
    { id = 53,  label = 'Vert' },
    { id = 64,  label = 'Bleu' },
    { id = 70,  label = 'Bleu vif' },
    { id = 145, label = 'Violet' },
    { id = 135, label = 'Rose' },
    { id = 158, label = 'Or' },
    { id = 120, label = 'Chrome' },
}

Config.PlateMaxLength = 8
