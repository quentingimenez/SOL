-- =============================================================================
--  Test de gf_vehicles : véhicule de base des modes (redzone, attaque) et sa
--  custom par défaut. Sans choix enregistré (custom.json), c'est le Bison HF
--  en noir intégral ; un nouveau choix versionné l'emporte.
--  Lancement : lua5.4 tests/lua/vehicule_base_test.lua
-- =============================================================================

local root = os.getenv('GF_ROOT') or '.'
local base = root .. '/server-data/resources/[sol]/gf_vehicles/'

local commandes = {}
local exportes = {}

local function serveur(fichier)
    local global = {}
    local env = setmetatable({
        GetCurrentResourceName = function() return 'gf_vehicles' end,
        exports = setmetatable({}, { __call = function(_, nom, fn) exportes[nom] = fn end,
            __index = function() return {} end }),
        LoadResourceFile = function(_, chemin)
            if chemin == 'custom/custom.json' then return fichier end
            return nil
        end,
        SaveResourceFile = function() end,
        GlobalState = { set = function(_, cle, valeur) global[cle] = valeur end },
        RegisterCommand = function(nom) commandes[nom] = true end,
        RegisterNetEvent = function() end,
        AddEventHandler = function() end,
        json = { decode = function(texte)
            if texte == '{"default":{}}' then return { default = {} } end
            if texte == 'choix' or texte == 'ancien' then return { baseVersion = texte == 'choix' and 2 or nil, base = 'keyhawk', customs = { gbbisonhf = { primary = { r = 200, g = 0, b = 0 } } } } end
            return nil
        end, encode = function() return '{}' end },
        print = function() end,
    }, { __index = _G })
    assert(loadfile(root .. '/server-data/resources/[sol]/gf_core/stockage.lua','t',env))()
    for _, f in ipairs({ 'config.lua', 'config_serveur.lua', 'server.lua' }) do
        assert(loadfile(base .. f, 't', env))()
    end
    return global
end

local g = serveur('{"default":{}}')
assert(g.gf_vehicle_base == 'gbbisonhf', 'véhicule de base par défaut : Bison HF')
local noir = g.gf_vehicle_customs.gbbisonhf
assert(noir, 'custom par défaut du Bison HF')
assert(noir.primary.r == 0 and noir.primary.g == 0 and noir.primary.b == 0, 'carrosserie noire')
assert(noir.secondary.r == 0 and noir.secondary.g == 0 and noir.secondary.b == 0, 'secondaire noire')
assert(noir.wheelColor == 0 and noir.pearl == 0, 'jantes et nacré noirs')
assert(noir.windowTint == 1, 'vitres noir intégral')

local ancien = serveur('ancien')
assert(ancien.gf_vehicle_base == 'gbbisonhf', 'un ancien choix ne remplace plus le Bison HF')
assert(ancien.gf_vehicle_customs.gbbisonhf.primary.r == 200, 'la migration conserve les personnalisations')

-- Un nouveau choix explicite reste possible.
local choisi = serveur('choix')
assert(choisi.gf_vehicle_base == 'keyhawk', 'véhicule choisi par un admin conservé')
assert(choisi.gf_vehicle_customs.gbbisonhf.primary.r == 200, 'custom choisie par un admin conservée')

-- Le menu admin du véhicule de base n'a plus de commande (F10 donne des voitures).
assert(not commandes.customveh, 'commande /customveh retirée')

-- Custom d'un joueur (bouton CUSTOM, gf_inventory) : même nettoyage que l'admin.
local nettoyer = assert(exportes.SanitizeCustom, 'export SanitizeCustom absent')
local propre = nettoyer({ primary = { r = 300, g = 1, b = 2 }, secondary = { r = 1, g = 2, b = 3 },
    windowTint = 1, mods = { ['0'] = 2, ['99'] = 1 }, pirate = 'x' })
assert(propre.primary == nil, 'couleur hors bornes retirée')
assert(propre.secondary.r == 1 and propre.windowTint == 1, 'réglages valides gardés')
assert(propre.mods['0'] == 2 and propre.mods['99'] == nil, 'pièces limitées aux types connus')
assert(propre.pirate == nil, 'champ inconnu retiré')
assert(nettoyer('pas une table') == nil, 'entrée invalide refusée')

print('Véhicule de base : Bison HF noir par défaut, choix admin respecté')
