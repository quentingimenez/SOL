-- =============================================================================
--  gf_vehicles - SERVEUR
--  Véhicule de base des modes et custom de chaque véhicule (réglés par un admin).
--  Partagés à tous via GlobalState.gf_vehicle_base et GlobalState.gf_vehicle_customs ;
--  gf_core crée le véhicule de base et lui applique sa custom.
-- =============================================================================

local RES = GetCurrentResourceName()
local core = exports.gf_core

local KNOWN = {}
for _, v in ipairs(Config.Vehicles) do KNOWN[v.model] = true end

local Data = { baseVersion = 2, base = Config.DefaultModel, customs = {} }

-- ---------------------------------------------------------------- Validation
local function int(v, min, max)
    if type(v) ~= 'number' or v ~= v or v == math.huge or v == -math.huge then return nil end
    v = math.floor(v)
    if v < min or v > max then return nil end
    return v
end

local function rgb(v)
    if type(v) ~= 'table' then return nil end
    local r, g, b = int(v.r, 0, 255), int(v.g, 0, 255), int(v.b, 0, 255)
    if not (r and g and b) then return nil end
    return { r = r, g = g, b = b }
end

local MOD_TYPES = {}
for _, slot in ipairs(Config.ModSlots) do MOD_TYPES[slot.type] = true end
MOD_TYPES[23] = true -- jantes

-- Ne garde que les propriétés connues, avec des valeurs dans les bornes.
local function sanitize(p)
    if type(p) ~= 'table' then return nil end
    local out = {}
    out.paintType = int(p.paintType, 0, #Config.PaintTypes - 1)
    out.primary = rgb(p.primary)
    out.secondary = rgb(p.secondary)
    out.pearl = int(p.pearl, 0, 160)
    out.wheelColor = int(p.wheelColor, 0, 160)
    out.wheelType = int(p.wheelType, 0, #Config.WheelTypes - 1)
    out.windowTint = int(p.windowTint, 0, #Config.WindowTints - 1)
    out.xenon = p.xenon == true
    out.xenonColor = int(p.xenonColor, 0, #Config.XenonColors - 1)
    out.neon = p.neon == true
    out.neonColor = rgb(p.neonColor)
    out.plateStyle = int(p.plateStyle, 0, #Config.PlateStyles - 1)
    if type(p.plate) == 'string' then
        local plate = p.plate:upper():gsub('[^%w ]', ''):sub(1, Config.PlateMaxLength)
        if plate ~= '' then out.plate = plate end
    end
    out.mods = {}
    if type(p.mods) == 'table' then
        for k, v in pairs(p.mods) do
            local t = int(tonumber(k), 0, 49)
            local i = int(v, -1, 255)
            if t and i and MOD_TYPES[t] then out.mods[tostring(t)] = i end
        end
    end
    return out
end

-- ---------------------------------------------------------------- Fichier
-- Version de chaque modèle (taille de son .yft) : si le fichier change (nouvelle
-- copie d'un pack), les clients qui l'avaient mis de côté après un plantage le
-- retentent tout seuls (voir gf_core et gf_thumbs).
local function modelVersions()
    local versions = {}
    for _, v in ipairs(Config.Vehicles) do
        if v.version then
            -- voiture du pack : taille du .yft notée par l'installateur (pas de
            -- relecture de centaines de Mo au démarrage)
            versions[v.model] = v.version
        else
            local raw = LoadResourceFile(RES, ('stream/%s.yft'):format(v.model))
            versions[v.model] = raw and tostring(#raw) or '0'
        end
    end
    return versions
end

-- Voitures du pack hors Git, pour les clients (voir config.lua).
local function packList()
    local list = {}
    for _, v in ipairs(Config.Vehicles) do
        if v.pack then
            list[#list + 1] = { model = v.model, label = v.label, caisse = v.caisse, rarete = v.rarete, version = v.version }
        end
    end
    return list
end

local function publishCustoms()
    GlobalState:set('gf_vehicle_base', Data.base, true)
    GlobalState:set('gf_vehicle_customs', Data.customs, true)
end

local function formatValide(data)
    if type(data.customs) ~= 'table' and type(data.default) ~= 'table' then return false end
    if data.default ~= nil and type(data.default) ~= 'table' then return false end
    if data.base ~= nil and type(data.base) ~= 'string' then return false end
    if data.baseVersion ~= nil and data.baseVersion ~= Data.baseVersion then return false end
    if data.customs ~= nil and type(data.customs) ~= 'table' then return false end
    for model, p in pairs(data.customs or {}) do
        if type(model) ~= 'string' or type(p) ~= 'table' then return false end
    end
    return true
end

local initial, enregistrer = GfStockage.ouvrirJson(Config.CustomFile, formatValide)
local horsPack = {}
if initial then
    if initial.baseVersion == Data.baseVersion and KNOWN[initial.base] then Data.base = initial.base end
    for model,p in pairs(initial.customs or {}) do
        if KNOWN[model] then Data.customs[model] = sanitize(p)
        else horsPack[model] = p end
    end
    if type(initial.default) == 'table' and next(initial.default) and not Data.customs[Config.DefaultModel] then
        Data.customs[Config.DefaultModel] = sanitize(initial.default)
    end
end
if not Data.customs[Config.DefaultModel] and type(Config.DefaultCustom) == 'table' then
    Data.customs[Config.DefaultModel] = sanitize(Config.DefaultCustom)
end
-- Les peintures changent avec les personnalisations. Les fichiers du pack
-- et leurs versions restent les mêmes jusqu'au redémarrage de la ressource.
GlobalState:set('gf_vehicle_pack', packList(), true)
GlobalState:set('gf_vehicle_versions', modelVersions(), true)
publishCustoms()

local function modifier(model, clean)
    local suivant = { baseVersion = Data.baseVersion, base = model, customs = {} }
    for nom,p in pairs(Data.customs) do suivant.customs[nom] = p end
    -- Une désactivation temporaire du pack ne doit pas effacer ses données.
    for nom,p in pairs(horsPack) do suivant.customs[nom] = p end
    suivant.customs[model] = clean
    local ok, message = enregistrer(suivant)
    if not ok then return false, message end
    for nom in pairs(horsPack) do suivant.customs[nom] = nil end
    Data = suivant
    publishCustoms()
    return true
end

-- ---------------------------------------------------------------- Menu de custom
-- La commande admin /customveh est retirée : F10 donne des voitures aux joueurs
-- (gf_admin, DONNER UNE VOITURE). Le menu (gf_vehicles:openMenu, client.lua,
-- html/) est gardé pour la custom des voitures des joueurs.

-- Enregistrer : le véhicule affiché devient le véhicule de base, avec cette custom
RegisterNetEvent('gf_vehicles:saveCustom', function(model, props)
    local src = source
    if not core:Peut(src, 'vehicule.custom') then return end
    if type(model) ~= 'string' or not KNOWN[model] then return end
    local clean = sanitize(props)
    if not clean then return end
    local ok, message = modifier(model, clean)
    if not ok then
        return core:Notify(src, message or 'Enregistrement impossible. Le véhicule de base reste inchangé.')
    end
    core:Notify(src, 'Véhicule de base enregistré : il s\'applique aux prochains véhicules.')
    print(('[gf_vehicles] Véhicule de base %s choisi (avec sa custom) par %s'):format(model, GetPlayerName(src) or '?'))
    if GetResourceState('gf_admin') == 'started' then
        pcall(function() exports.gf_admin:LogAction(src, 'vehicle_custom', nil, 'modele=' .. model) end)
    end
end)

--- Véhicules déclarés (config.lua) : { model, label, caisse?, rarete? }. Lu par
--- gf_stats pour le contenu de la caisse Voitures (véhicules `caisse = true`).
exports('GetVehicles', function()
    return Config.Vehicles
end)

--- Nettoie la custom d'un joueur (bouton CUSTOM du casier, gf_inventory) avec
--- les mêmes bornes que celle de l'admin : propriétés connues seulement.
exports('SanitizeCustom', function(props)
    return sanitize(props)
end)
