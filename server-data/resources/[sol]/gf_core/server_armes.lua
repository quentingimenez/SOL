local Validation, Joueurs, Apparition = _G.Validation, _G.GfJoueurs, _G.GfApparition
local A = {}
_G.GfArmes = A

-- ---------------------------------------------------------------- Armes au choix
-- Le casier complète les armes de départ et précise le chargeur équipé.
local function inventory()
    return GetResourceState('gf_inventory') == 'started' and exports.gf_inventory or nil
end
local function ownedWeapons(src, indexOnly, filtre)
    local presente = GfRoles.garde(src)
    if not presente() then return {} end
    local list, seen = not indexOnly and {}, {}
    local function add(id)
        local w = Config.Weapons[id]
        if w and not seen[id] then
            seen[id] = true
            if list then list[#list + 1] = { id = id, label = w.label, category = w.category, name = w.name } end
        end
    end
    for _, id in ipairs(Config.StarterWeapons) do add(id) end
    local inv = inventory()
    if inv then
        local ok, ids, clips = pcall(function() return inv:GetObtained(src, filtre) end)
        if not presente() then return {} end
        if ok and type(ids) == 'table' then
            for _, id in ipairs(ids) do add(id) end
            if list and type(clips) == 'table' then
                for _, w in ipairs(list) do w.clipComponent = clips[w.id] end
            end
        end
    end
    return list or seen
end

local function equippedWeapons(src, attendre)
    local inv = inventory()
    local presente = GfRoles.garde(src)
    if not inv or not presente() then return {} end
    local ok, ids, enCours = pcall(function() return inv:GetEquipped(src, attendre) end)
    if not ok or not presente() or type(ids) ~= 'table' then return {} end
    if attendre then return ids, enCours == true end
    return ids
end

local function owns(src, id)
    if not Config.Weapons[id] or not GfRoles.compteDe(src) then return false end
    for _, starter in ipairs(Config.StarterWeapons) do if id == starter then return true end end
    return ownedWeapons(src, true, { [id] = true })[id] == true
end

-- Compléter le choix du joueur avec les armes de départ.
local function resolveSelection(src, ids)
    local presente = GfRoles.garde(src)
    if not presente() then return {} end
    local result, seen = {}, {}
    if type(ids) ~= 'table' or #ids == 0 then
        ids = equippedWeapons(src)
        if not presente() then return {} end
    end
    local listes = { ids, Config.DefaultSelection }
    local owned = ownedWeapons(src, true, Validation.filtreSelection(listes, Config))
    if not presente() then return {} end
    for _, choix in ipairs(listes) do
        for _, id in ipairs(choix) do
            if #result >= Config.SelectionCount then return result end
            if type(id) == 'string' and not seen[id] and owned[id] then
                seen[id] = true
                result[#result + 1] = id
            end
        end
    end
    return result
end

-- Liste d'armes prête à donner (accessoires et couleur compris)
local function buildWeaponList(ids, src)
    local list = {}
    local presente = src and GfRoles.garde(src)
    if presente and not presente() then return {} end
    local inv = src and inventory()
    for _, id in ipairs(ids or {}) do
        local w = Config.Weapons[id]
        if w then
            local remove, selected = {}, {}
            if inv then
                local ok, a, b = pcall(function() return inv:GetWeaponAccessories(src, id, w.name) end)
                if not presente() then return {} end
                if ok and type(a) == 'table' and type(b) == 'table' then remove, selected = a, b end
            end
            local components = {}
            for _, component in ipairs(w.components or {}) do components[#components + 1] = component end
            for _, component in ipairs(selected) do components[#components + 1] = component end
            list[#list + 1] = { name = w.name, ammo = w.ammo or 250, components = components, removeComponents = remove, tint = w.tint }
        end
    end
    return list
end

-- Un changement de mode, de vie ou de choix invalide la lecture en cours,
-- même quand le compte et le jeton n'ont pas changé.
local demandes = {}
function A.annuler(uid)
    demandes[uid] = nil
end
Joueurs.auRetrait(A.annuler)

local function equipWeapons(src, ids, armour, selection, autorise)
    local uid = Joueurs.uid(src)
    local presente = Joueurs.garde(uid)
    if not presente() then return end
    local demande = {}
    demandes[uid] = demande
    local function applicable()
        if demandes[uid] ~= demande or not presente() then return false end
        if autorise == nil then return true end
        -- La ressource de mode a pu s'arrêter pendant la lecture du casier.
        local ok, permis = pcall(autorise)
        return ok and permis == true and demandes[uid] == demande and presente()
    end
    if selection then
        ids = resolveSelection(src, ids)
        if not applicable() then return end
    end
    local liste = buildWeaponList(ids, src)
    if not applicable() then return end
    A.annuler(uid)
    local noms = {}
    for _, entree in ipairs(liste) do noms[#noms + 1] = entree.name end
    A.attribuer(uid, noms)
    Apparition.actualiser(uid, { weapons = liste, armour = armour })
    return liste
end

local function giveWeapons(src, ids, armour, autorise)
    armour = armour or Config.SelectionArmour
    local liste = equipWeapons(src, ids, armour, false, autorise)
    if not liste then return end
    TriggerClientEvent('gf_core:giveWeapons', src, liste, armour)
    TriggerEvent('gf:armourGranted', src)
end

-- Change les armes d'un joueur déjà apparu (liste d'ids envoyée par le mode).
local function updateWeapons(src, ids, autorise)
    local liste = equipWeapons(src, ids, nil, true, autorise)
    if liste then TriggerClientEvent('gf_core:updateWeapons', src, liste) end
end

exports('GetOwnedWeapons', function(src) return ownedWeapons(src) end)
exports('GetEquippedWeapons', equippedWeapons)
exports('OwnsWeapon', owns)
-- Seul l'ordre est commun. Le casier enrichit chaque liste avec les droits du joueur.
local ordreArmes = {}
for id in pairs(Config.Weapons) do ordreArmes[#ordreArmes + 1] = id end
table.sort(ordreArmes, function(i, j)
    local a, b = Config.Weapons[i], Config.Weapons[j]
    if a.category ~= b.category then return a.category < b.category end
    return a.label < b.label
end)
exports('GetWeaponCatalog', function()
    local list, profils = {}, Config.Profils or {}
    for _, id in ipairs(ordreArmes) do
        local w, profil = Config.Weapons[id], profils[id] or {}
        list[#list + 1] = { id = id, name = w.name, label = w.label, category = w.category,
            rarete = profil.rarete, famille = profil.famille }
    end
    return list
end)
exports('GetStarterWeapons', function() return Config.StarterWeapons end)
exports('ResolveSelection', resolveSelection)
exports('BuildWeaponList', buildWeaponList)
exports('GiveWeapons', giveWeapons)
exports('UpdateWeapons', updateWeapons)
exports('GetSelectionSettings', function()
    return { count = Config.SelectionCount, armour = Config.SelectionArmour }
end)
