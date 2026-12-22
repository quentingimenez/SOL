-- Inventaire persistant : les choix et les attributions sont validés côté serveur.
local core = exports.gf_core
local cache, busy, lastAction = {}, {}, {}

local function identifierOf(src)
    for _, id in ipairs(GetPlayerIdentifiers(src)) do
        if id:find('^license:') then return id end
    end
end

local function ready()
    return GetResourceState('gf_db') == 'started' and exports.gf_db:Pret()
end

-- Coloris : débloquer une arme donne tous les coloris de sa famille (coloris.lua).
local familles = nil -- [nom d'arme] = famille, lu une fois
local function famillesColoris()
    if familles == nil then
        local ok, texte = pcall(function() return LoadResourceFile('gf_menu', 'html/data/coloris.json') end)
        familles = GFInventaireColoris.familles(ok and texte or nil, json and json.decode)
    end
    return familles
end

-- Ajoute en base les coloris manquants de la famille des armes possédées.
local function completerColoris(entry)
    local connues = famillesColoris()
    if next(connues) == nil then return end
    local manquants = GFInventaireColoris.manquants(core:GetWeaponCatalog(), connues, entry.obtained)
    for _, weaponId in ipairs(manquants) do
        MySQL.prepare.await('INSERT IGNORE INTO gf_player_weapons (identifier, weapon_id, origin) VALUES (?, ?, ?)',
            { entry.id, weaponId, 'coloris' })
        entry.obtained[weaponId], entry.ordre = true, nil
    end
end

local function load(src)
    local id = identifierOf(src)
    if not id or not ready() then return nil end
    local old = cache[src]
    if old and old.id == id then return old end
    local rows = MySQL.query.await('SELECT weapon_id FROM gf_player_weapons WHERE identifier = ?', { id })
    local selection = MySQL.single.await('SELECT slot1, slot2 FROM gf_player_loadout WHERE identifier = ?', { id })
    local accessories = MySQL.query.await('SELECT weapon_id, selections FROM gf_weapon_accessories WHERE identifier = ?', { id })
    if not GetPlayerName(src) or identifierOf(src) ~= id then return nil end
    local entry = { id = id, obtained = {}, slots = {}, accessories = {} }
    for _, row in ipairs(rows or {}) do entry.obtained[row.weapon_id] = true end
    if selection then entry.slots = { selection.slot1, selection.slot2 } end
    for _, row in ipairs(accessories or {}) do
        local ok, decoded = pcall(json.decode, row.selections or '')
        -- Les anciens choix restent en base mais ne remplacent plus l'équipement du pack.
        if ok and type(decoded) == 'table' and decoded.version == 2 and type(decoded.choices) == 'table' then
            entry.accessories[row.weapon_id] = decoded.choices
        end
    end
    -- Rattrapage : un coloris déjà possédé donne aussi les autres de sa famille.
    completerColoris(entry)
    cache[src] = entry
    return entry
end

local function withInventory(src, action)
    if not GetPlayerName(src) or busy[src] then return end
    local now = GetGameTimer()
    if lastAction[src] and now - lastAction[src] < 300 then return end
    lastAction[src], busy[src] = now, true
    local ok, err = pcall(function()
        local entry = load(src)
        if not entry then
            core:Notify(src, 'Inventaire indisponible. Réessaie dans un instant.')
            return
        end
        action(entry)
    end)
    busy[src] = nil
    if not ok then
        print(('[gf_inventory] erreur de base : %s'):format(tostring(err)))
        if GetPlayerName(src) then core:Notify(src, 'Inventaire indisponible. Réessaie dans un instant.') end
    end
end

-- Même catalogue serveur pour l'aperçu, la sauvegarde et les deux modes.
local catalogues, raretes = {}, nil
local function catalogue(name)
    if not raretes then
        raretes = {}
        for _, w in ipairs(core:GetWeaponCatalog()) do raretes[w.name] = w.rarete or 'commun' end
    end
    if raretes[name] and not catalogues[name] then
        catalogues[name] = WeaponAccessories.catalog(name, raretes[name])
    end
    return catalogues[name] or {}
end

local function lockerData(src, entry)
    local weapons = core:GetOwnedWeapons(src)
    for _, weapon in ipairs(weapons) do
        weapon.accessories = catalogue(weapon.name)
        weapon.selections = WeaponAccessories.validate(weapon.accessories, entry.accessories[weapon.id] or {}) or {}
    end
    -- Onglet VOITURES du casier : véhicules du garage (garage.lua).
    local vehicles = GFGarage and GFGarage.possedes(src) or {}
    return { weapons = weapons, slot1 = entry.slots[1], slot2 = entry.slots[2], vehicles = vehicles }
end

exports('GetWeaponAccessories', function(src, weaponId, weaponName)
    local entry = cache[src]
    local catalog = catalogue(weaponName)
    local selected = WeaponAccessories.validate(catalog, entry and entry.accessories[weaponId] or {}) or {}
    local remove, add = {}, {}
    for kind, group in pairs(catalog) do
        local value = selected[kind]
        if value == nil and group.applyDefault then value = group.default end
        if value ~= nil then
            for _, option in ipairs(group.options) do remove[#remove + 1] = option end
            if value ~= '' then add[#add + 1] = value end
        end
    end
    return remove, add
end)

local function adminData(src)
    local list = core:GetWeaponCatalog()
    local owned = {}
    for _, weapon in ipairs(core:GetOwnedWeapons(src)) do owned[weapon.id] = true end
    for _, weapon in ipairs(list) do weapon.owned = owned[weapon.id] == true end
    return list
end

-- origin : 'admin' (commande, catalogue admin), 'crate' (caisse de trèfles),
-- 'pass' (récompense du pass de combat, gf_pass) ou 'boutique' (pack payé en
-- coins, gf_stats/boutique.lua). Toute autre valeur devient 'admin'.
local ORIGINES = { admin = true, crate = true, pass = true, boutique = true }

local function grantWeapon(target, weaponId, origin)
    origin = ORIGINES[origin] and origin or 'admin'
    if type(weaponId) ~= 'string' or #weaponId < 1 or #weaponId > 48 then return false, 'unknown' end
    local chosen
    for _, weapon in ipairs(core:GetWeaponCatalog()) do
        if weapon.id == weaponId then chosen = weapon break end
    end
    if not chosen then return false, 'unknown' end
    if not GetPlayerName(target) then return false, 'offline' end
    local entry = load(target)
    if not entry then return false, 'unavailable' end
    if core:OwnsWeapon(target, weaponId) then return true, 'already', chosen end
    MySQL.prepare.await('INSERT IGNORE INTO gf_player_weapons (identifier, weapon_id, origin) VALUES (?, ?, ?)',
        { entry.id, weaponId, origin })
    -- La ligne est écrite : la remise est acquise, même si le joueur est parti ou
    -- a changé d'identifiant pendant l'écriture. Seul le cache du joueur encore
    -- connecté avec cet identifiant est mis à jour. Une panne des coloris ne défait
    -- pas la remise : le rattrapage de load les complète au prochain chargement.
    if GetPlayerName(target) and identifierOf(target) == entry.id then
        entry.obtained[weaponId], entry.ordre = true, nil
        local okColoris, erreur = pcall(completerColoris, entry)
        if not okColoris then
            print(('[gf_inventory] coloris non complétés après une remise : %s'):format(tostring(erreur)))
        end
    end
    return true, 'granted', chosen
end

-- Sans filtre, l'ordre et les chargeurs du catalogue restent inchangés.
-- Pour valider un choix, le noyau n'a besoin que des identifiants candidats.
exports('GetObtained', function(src, filtre)
    local entry = cache[src]
    if not entry then return {}, {} end
    if filtre then
        local ids, clips = {}, {}
        for id in pairs(filtre) do
            if entry.obtained[id] then
                ids[#ids + 1] = id
                local choices = entry.accessories[id]
                if choices then clips[id] = choices.clip end
            end
        end
        return ids, clips
    end
    -- Seules les remises (arme ou coloris) modifient l'ordre des identifiants.
    -- Chaque appel conserve sa propre copie et ses chargeurs à jour.
    if not entry.ordre then
        local ids = {}
        for id in pairs(entry.obtained) do ids[#ids + 1] = id end
        table.sort(ids)
        entry.ordre = ids
    end
    local clips = {}
    for id, choices in pairs(entry.accessories) do clips[id] = choices.clip end
    return table.move(entry.ordre, 1, #entry.ordre, 1, {}), clips
end)

exports('GetEquipped', function(src)
    local entry = cache[src]
    if not entry then return {} end
    local result = {}
    for i = 1, 2 do
        local id = entry.slots[i]
        if id and core:OwnsWeapon(src, id) then result[#result + 1] = id end
    end
    return result
end)

-- Menu CUSTOM de l'onglet VOITURES (voir gf_inventory:customVehicle et custom.lua).
local MONDE_LOBBY = 0 -- monde du mode lobby (gf_core/config_serveur.lua), si gf_lobby ne répond pas

local customs = GFInventaireCustom.new({
    mode = function(src)
        local ok, mode = pcall(function() return core:GetMode(src) end)
        if ok then return mode end
        print(('[gf_inventory] custom : mode de %d inconnu : %s'):format(src, tostring(mode)))
    end,
    placer = function(src, monde)
        SetRoutingBucketPopulationEnabled(monde, false)
        SetRoutingBucketEntityLockdownMode(monde, 'strict')
        SetPlayerRoutingBucket(src, monde)
    end,
    -- gf_lobby connaît l'escouade actuelle du joueur, donc son monde.
    replacer = function(src)
        if GetResourceState('gf_lobby') == 'started' then
            local ok, fait = pcall(function() return exports.gf_lobby:RestoreLobbyWorld(src) end)
            if ok and fait then return end
            if not ok then print(('[gf_inventory] custom : gf_lobby : %s'):format(tostring(fait))) end
        end
        SetPlayerRoutingBucket(src, MONDE_LOBBY)
    end,
})

-- Refus journalisé, au plus une ligne par joueur et par minute.
local refusCustom = {}
local function journaliserRefusCustom(src)
    if not RateLimit.autoriser(refusCustom, src, 1, 60000, GetGameTimer()) then return end
    print(('[gf_inventory] customVehicle refusé pour %s (id %d) : hors du lobby')
        :format(GetPlayerName(src) or '?', src))
end

local function preload(src)
    CreateThread(function()
        for _ = 1, 60 do
            if not GetPlayerName(src) then return end
            if ready() then
                withInventory(src, function() end)
                -- Voiture équipée pour les modes (garage.lua) : état gf_vehicle.
                if GFGarage and GFGarage.charger then GFGarage.charger(src) end
                return
            end
            Wait(250)
        end
    end)
end

AddEventHandler('playerJoining', function() preload(source) end)
AddEventHandler('playerDropped', function()
    cache[source], busy[source], lastAction[source] = nil, nil, nil
    if GFGarage and GFGarage.oublier then GFGarage.oublier(source) end
    customs.oublier(source)
    RateLimit.oublier(refusCustom, source)
end)
AddEventHandler('onResourceStart', function(res)
    if res ~= GetCurrentResourceName() then return end
    for _, id in ipairs(GetPlayers()) do preload(tonumber(id)) end
end)

RegisterNetEvent('gf_inventory:requestLocker', function()
    local src = source
    withInventory(src, function(entry)
        TriggerClientEvent('gf_inventory:locker', src, lockerData(src, entry))
    end)
end)

-- Onglet VOITURES : équiper une voiture du garage pour les modes (redzone,
-- attaque). garage.lua vérifie la possession ; le casier est renvoyé dans tous
-- les cas, pour afficher le vrai état.
local MESSAGES_VOITURE = {
    not_owned = 'Tu ne possèdes pas cette voiture.',
    unknown = 'Voiture inconnue.',
    unavailable = 'Garage indisponible. Réessaie dans un instant.',
}

RegisterNetEvent('gf_inventory:equipVehicle', function(modele)
    local src = source
    if type(modele) ~= 'string' or #modele > 32 then return end
    withInventory(src, function(entry)
        local ok, statut = false, 'unavailable'
        if GFGarage then ok, statut = GFGarage.equiper(src, modele) end
        if ok then
            core:Notify(src, 'Voiture équipée : elle sera la tienne en redzone et en attaque.')
        else
            core:Notify(src, MESSAGES_VOITURE[statut] or MESSAGES_VOITURE.unavailable)
        end
        TriggerClientEvent('gf_inventory:locker', src, lockerData(src, entry))
    end)
end)

-- Bouton CUSTOM de l'onglet VOITURES, au lobby seulement : le joueur passe dans
-- un monde privé (ni autres joueurs ni leurs voitures) et gf_vehicles ouvre son
-- menu de custom sur le toit de la Maze Bank, limité à cette voiture. Seule cette
-- voiture peut être enregistrée tant que le menu est ouvert ; à la fermeture, le
-- joueur retrouve le monde de son escouade actuelle. S'il change de mode avant,
-- le serveur oublie le menu.
local function possedeVoiture(src, modele)
    for _, v in ipairs(GFGarage and GFGarage.possedes(src) or {}) do
        if v.model == modele then return true end
    end
    return false
end

RegisterNetEvent('gf_inventory:customVehicle', function(modele)
    local src = source
    if type(modele) ~= 'string' or #modele > 32 then return end
    withInventory(src, function()
        if not possedeVoiture(src, modele) then
            core:Notify(src, MESSAGES_VOITURE.not_owned)
            return
        end
        local enregistree = GFGarage.custom(src, modele)
        -- Pendant les requêtes, le joueur a pu partir en match : le mode se
        -- vérifie ici, sans plus aucune attente avant l'ouverture.
        if not customs.ouvrir(src, modele) then
            if not GetPlayerName(src) then return end
            journaliserRefusCustom(src)
            core:Notify(src, 'La custom de voiture s’ouvre seulement au lobby.')
            return
        end
        TriggerClientEvent('gf_vehicles:openMenu', src, {
            joueur = true,
            base = modele,
            customs = { [modele] = enregistree },
        })
    end)
end)

RegisterNetEvent('gf_inventory:saveVehicleCustom', function(modele, props)
    local src = source
    local ouvert = customs.modele(src)
    if not ouvert or modele ~= ouvert or type(props) ~= 'table' then return end
    local ok, statut = GFGarage.enregistrerCustom(src, modele, props)
    if ok then
        core:Notify(src, 'Custom enregistrée : elle s’applique à cette voiture en redzone et en attaque.')
    else
        core:Notify(src, MESSAGES_VOITURE[statut] or MESSAGES_VOITURE.unavailable)
    end
end)

RegisterNetEvent('gf_inventory:customClosed', function()
    customs.fermer(source)
end)

-- Entrée ou sortie d'un mode : gf_core place le joueur, la custom n'y touche plus.
AddEventHandler('gf:modeLeft', function(src) customs.oublier(tonumber(src)) end)
AddEventHandler('gf:modeJoined', function(src) customs.oublier(tonumber(src)) end)

-- Ressource arrêtée pendant une custom : chaque joueur retrouve son monde.
AddEventHandler('onResourceStop', function(res)
    if res ~= GetCurrentResourceName() then return end
    customs.fermerTout()
end)

RegisterNetEvent('gf_inventory:equip', function(slot, weaponId)
    local src = source
    if (slot ~= 1 and slot ~= 2) or type(weaponId) ~= 'string' or #weaponId > 48 then return end
    withInventory(src, function(entry)
        if not core:OwnsWeapon(src, weaponId) then return end
        if core:GetMode(src) == 'redzone' then
            local canChange = GetResourceState('gf_redzone') == 'started'
                and exports.gf_redzone:CanChangeWeapons(src)
            if not canChange then
                core:Notify(src, 'Sors de la zone de combat pour changer d’arme.')
                TriggerClientEvent('gf_inventory:locker', src, lockerData(src, entry))
                return
            end
        end
        local slots = core:ResolveSelection(src, entry.slots)
        local other = slot == 1 and 2 or 1
        if slots[other] == weaponId then
            slots[other] = slots[slot]
        elseif next(famillesColoris()) ~= nil
            and GFInventaireColoris.memeFamille(core:GetWeaponCatalog(), famillesColoris(), slots[other], weaponId) then
            -- Une seule couleur d'une même arme à la fois : l'autre emplacement l'a déjà.
            core:Notify(src, ('Cette arme est déjà équipée dans une autre couleur en emplacement %d.'):format(other))
            TriggerClientEvent('gf_inventory:locker', src, lockerData(src, entry))
            return
        end
        slots[slot] = weaponId
        MySQL.prepare.await('INSERT INTO gf_player_loadout (identifier, slot1, slot2) VALUES (?, ?, ?) '
            .. 'ON DUPLICATE KEY UPDATE slot1 = VALUES(slot1), slot2 = VALUES(slot2)',
            { entry.id, slots[1], slots[2] })
        if not GetPlayerName(src) or identifierOf(src) ~= entry.id then return end
        entry.slots = slots
        TriggerEvent('gf_inventory:selectionChanged', src)
        TriggerClientEvent('gf_inventory:locker', src, lockerData(src, entry))
    end)
end)

RegisterNetEvent('gf_inventory:setAccessories', function(weaponId, choices)
    local src = source
    if type(weaponId) ~= 'string' or #weaponId > 48 then return end
    withInventory(src, function(entry)
        local weapon
        for _, item in ipairs(core:GetOwnedWeapons(src)) do if item.id == weaponId then weapon = item break end end
        if not weapon then return end
        if core:GetMode(src) == 'redzone' and (GetResourceState('gf_redzone') ~= 'started'
            or not exports.gf_redzone:CanChangeWeapons(src)) then
            core:Notify(src, 'Sors de la zone de combat pour modifier tes accessoires.')
            TriggerClientEvent('gf_inventory:locker', src, lockerData(src, entry))
            return
        end
        local selected = WeaponAccessories.validate(catalogue(weapon.name), choices)
        if not selected then return end
        MySQL.prepare.await('INSERT INTO gf_weapon_accessories (identifier, weapon_id, selections) VALUES (?, ?, ?) '
            .. 'ON DUPLICATE KEY UPDATE selections = VALUES(selections)', { entry.id, weaponId, json.encode({ version = 2, choices = selected }) })
        if not GetPlayerName(src) or identifierOf(src) ~= entry.id then return end
        entry.accessories[weaponId] = selected
        TriggerEvent('gf_inventory:selectionChanged', src)
        core:Notify(src, 'Accessoires enregistrés.')
        TriggerClientEvent('gf_inventory:locker', src, lockerData(src, entry))
        TriggerClientEvent('gf_inventory:accessoriesSaved', src, weaponId)
    end)
end)

RegisterCommand('armes', function(src)
    if src == 0 then return print('[gf_inventory] La commande /armes s’utilise en jeu.') end
    if not core:Peut(src, 'don.arme') then return core:Notify(src, 'Réservé aux administrateurs.') end
    withInventory(src, function()
        TriggerClientEvent('gf_inventory:openAdmin', src, adminData(src))
    end)
end, false)

RegisterNetEvent('gf_inventory:adminGive', function(weaponId)
    local src = source
    if type(weaponId) ~= 'string' or #weaponId > 48 or not core:Peut(src, 'don.arme') then return end
    withInventory(src, function()
        if not core:Peut(src, 'don.arme') then return end
        local ok, status, chosen = grantWeapon(src, weaponId)
        if not ok or (status ~= 'granted' and status ~= 'already') then return end
        core:Notify(src, ('%s ajoutée à ton Casier.'):format(chosen.label))
        TriggerClientEvent('gf_inventory:adminData', src, adminData(src))
        if status == 'granted' then
            if GetResourceState('gf_admin') == 'started' then
                pcall(function() exports.gf_admin:LogAction(src, 'admin_give', src, 'arme=' .. weaponId) end)
            end
        end
    end)
end)

-- Pas de contrôle admin ici : cet export serveur est appelé par des ressources de confiance.
exports('GiveWeaponToLocker', function(target, weaponId, origin)
    local ok, result, status = pcall(grantWeapon, target, weaponId, origin)
    if not ok then
        print(('[gf_inventory] %s'):format(tostring(result)))
        return false, 'error'
    end
    return result, status
end)

RegisterCommand('give', function(src, args)
    local function reply(msg)
        if src == 0 then print('[gf_inventory] ' .. msg) else core:Notify(src, msg) end
    end
    if src ~= 0 and not core:Peut(src, 'don.arme') then
        reply('Réservé aux administrateurs.')
        return
    end
    local target = tonumber(args[1])
    local weaponId = args[2] and args[2]:lower()
    if not target or not weaponId then
        reply('Usage : give <id joueur> <arme> (ex. give 12 carbine).')
        return
    end
    -- Nom lu avant la remise : la cible peut partir pendant l'écriture.
    local nom = GetPlayerName(target) or args[1]
    local ok, result, status, chosen = pcall(grantWeapon, target, weaponId)
    if not ok then
        print(('[gf_inventory] %s'):format(tostring(result)))
        reply('Inventaire indisponible. Réessaie dans un instant.')
        return
    end
    if status == 'unknown' then
        reply(('Arme inconnue : %s (identifiant du catalogue, ex. carbine).'):format(weaponId))
        return
    end
    if status == 'offline' then
        reply(('Joueur %s introuvable.'):format(args[1]))
        return
    end
    if status == 'unavailable' then
        reply('Inventaire indisponible. Réessaie dans un instant.')
        return
    end
    if status == 'already' then
        reply(('%s possède déjà %s.'):format(nom, chosen.label))
        return
    end
    reply(('%s ajoutée au Casier de %s.'):format(chosen.label, nom))
    if GetPlayerName(target) then
        core:Notify(target, ('%s ajoutée à ton Casier par un administrateur.'):format(chosen.label))
    end
    local auteur = src == 0 and 'console' or GetPlayerName(src)
    print(('[gf_inventory] %s a donné %s à %s'):format(auteur, weaponId, nom))
    if GetResourceState('gf_admin') == 'started' then
        pcall(function() exports.gf_admin:LogAction(src, 'give', target, 'arme=' .. weaponId) end)
    end
end, false)
