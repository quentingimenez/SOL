-- =============================================================================
--  Test de gf_vehicles : voitures du pack hors Git (ressource carspack).
--  config.lua ajoute à Config.Vehicles les voitures de carspack/vehicules.json
--  (écrit par scripts/installer_carspack.py) ; sans le pack, rien ne change.
--  Toutes les voitures, sauf le Bison HF, sont gagnables dans la caisse.
--  Lancement : lua5.4 tests/lua/carspack_test.lua
-- =============================================================================

local root = os.getenv('GF_ROOT') or '.'
local base = root .. '/server-data/resources/[sol]/gf_vehicles/'

local PACK = {
    { model = 'rs6', label = 'Audi RS6', marque = 'Audi', caisse = true, rarete = 'rare', version = '1234' },
    { model = 'chiron', label = 'Bugatti Chiron', caisse = true, rarete = 'legendaire', version = '99' },
    { model = '../evade', label = 'x' },
    { model = 'keyhawk', label = 'Doublon' },
    { model = 'sansrarete', label = 'Sans', caisse = true, rarete = 'mythique' },
    'pas une table',
}

local function charger(avecPack)
    local lus, global = {}, {}
    local env = setmetatable({
        GetCurrentResourceName = function() return 'gf_vehicles' end,
        exports = setmetatable({}, { __call = function() end, __index = function() return {} end }),
        LoadResourceFile = function(ressource, chemin)
            lus[#lus + 1] = ressource .. ':' .. chemin
            if ressource == 'carspack' and chemin == 'vehicules.json' and avecPack then return 'pack' end
            return nil
        end,
        SaveResourceFile = function() end,
        io = { readdir = function()
            return { close = function() end, lines = function() return function() end end }
        end },
        GlobalState = { set = function(_, cle, valeur) global[cle] = valeur end },
        RegisterCommand = function() end,
        RegisterNetEvent = function() end,
        AddEventHandler = function() end,
        json = { decode = function(texte)
            if texte == 'pack' then return PACK end
            error('json invalide')
        end, encode = function() return '{}' end },
        print = function() end,
    }, { __index = _G })
    assert(loadfile(root .. '/server-data/resources/[sol]/gf_core/stockage.lua', 't', env))()
    for _, f in ipairs({ 'config.lua', 'config_serveur.lua', 'server.lua' }) do
        assert(loadfile(base .. f, 't', env))()
    end
    return env.Config, global, lus
end

local function parModele(config)
    local t = {}
    for _, v in ipairs(config.Vehicles) do t[v.model] = v end
    return t
end

-- Sans pack : seuls les véhicules du dépôt.
local sans = parModele((charger(false)))
assert(not sans.rs6, 'aucune voiture du pack sans la ressource carspack')
assert(sans.gbbisonhf and not sans.gbbisonhf.caisse, 'le Bison HF reste hors de la caisse')
for _, m in ipairs({ 'gstbisxl3', 'keyhawk', 'astronmans' }) do
    assert(sans[m] and sans[m].caisse == true, m .. ' gagnable dans la caisse Voitures')
end

-- Avec pack : voitures ajoutées, entrées douteuses ignorées.
local config, global, lus = charger(true)
local avec = parModele(config)
assert(avec.rs6 and avec.rs6.label == 'Audi RS6' and avec.rs6.caisse == true, 'voiture du pack ajoutée')
assert(avec.chiron.rarete == 'legendaire', 'rareté du pack conservée')
assert(avec.sansrarete and avec.sansrarete.rarete == nil, 'rareté inconnue ignorée (défaut de gf_stats)')
assert(not avec['../evade'], 'nom de modèle invalide refusé')
assert(avec.keyhawk.label == 'Jeep Trackhawk', 'un modèle du dépôt n\'est pas remplacé par le pack')
local n = 0
for _, v in ipairs(config.Vehicles) do if v.model == 'keyhawk' then n = n + 1 end end
assert(n == 1, 'pas de doublon')

-- Versions : celle du pack, sans relire le .yft (des centaines de Mo au démarrage).
assert(global.gf_vehicle_versions.rs6 == '1234', 'version lue dans vehicules.json')
for _, chemin in ipairs(lus) do
    assert(not chemin:find('rs6.yft', 1, true), 'modèle du pack relu au démarrage : ' .. chemin)
end
assert(global.gf_vehicle_pack and #global.gf_vehicle_pack == 3, 'liste du pack publiée pour les clients')

print('carspack : voitures ajoutées, entrées invalides ignorées, Bison HF hors caisse')
