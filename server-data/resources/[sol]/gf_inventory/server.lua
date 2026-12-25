-- Inventaire persistant : les choix et les attributions sont validés côté serveur.
local core = exports.gf_core
local V = GfVisites

local function actuelle(src, entry)
    if not entry or not GetPlayerName(src) then return false end
    if entry.presente then return entry.src == src and entry.presente() end
    local ok, present = pcall(function() return exports.gf_db:MemeSession(src, entry.id, entry.jeton) end)
    return ok and present == true
end

local function casier(v)
    if not v then return end
    if not v.casier then
        v.casier = { id = v.compte, jeton = v.jeton, uid = v.uid, src = v.route, presente = v.presente, vie = {} }
    end
    return v.casier
end

local function visite(src)
    return casier(V.lire(src))
end

local function parUid(uid)
    return casier(V.chercher(uid))
end

local function enCache(src)
    local v = visite(src)
    return v and v.cache
end

local function ready()
    if GetResourceState('gf_db') ~= 'started' then return false end
    local ok, pret = pcall(function() return exports.gf_db:Pret() end)
    return ok and pret == true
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
    local v = visite(src)
    if not v or not ready() or not actuelle(src, v) then return nil end
    if v.cache then return v.cache end
    local id = v.id
    local rows = MySQL.query.await('SELECT weapon_id FROM gf_player_weapons WHERE identifier = ?', { id })
    if not rows or not actuelle(src, v) then return end
    local selection = MySQL.single.await('SELECT slot1, slot2 FROM gf_player_loadout WHERE identifier = ?', { id })
    if not actuelle(src, v) then return end
    local accessories = MySQL.query.await('SELECT weapon_id, selections FROM gf_weapon_accessories WHERE identifier = ?', { id })
    if not accessories or not actuelle(src, v) then return end
    local entry = { id = id, jeton = v.jeton, uid = v.uid, obtained = {}, slots = {}, accessories = {} }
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
    if not actuelle(src, v) then return end
    v.cache = v.cache or entry
    return v.cache
end

local function withInventory(src, action, lecture, vie)
    local v = visite(src)
    if not v or not GetPlayerName(src) then return end
    vie = vie or v.vie
    local cle = lecture and 'lecture' or 'ecriture'
    local now = GetGameTimer()
    if v[cle] and now - v[cle] < 300 then return end
    if v.busy then
        -- Un premier clic pendant l'ouverture attend la fin de la lecture.
        if v.busy == 'lecture' and not lecture and not v.suivante then
            v.suivante = { action = action, vie = vie }
        end
        return
    end
    v[cle], v.busy = now, cle
    local ok = pcall(function()
        local entry = load(src)
        if not actuelle(src, v) then return end
        if not entry then
            core:Notify(src, 'Inventaire indisponible. Réessaie dans un instant.')
            return
        end
        action(entry, function()
            -- La sauvegarde reste due au compte. La remise immédiate ne
            -- concerne que la vie où le joueur a effectué son choix.
            if v.vie == vie and actuelle(src, v) then TriggerEvent('gf_inventory:selectionChanged', src) end
        end)
    end)
    v.busy = nil
    if not actuelle(src, v) then return end
    if not ok then
        print('[gf_inventory] erreur de base pendant la lecture du casier')
        core:Notify(src, 'Inventaire indisponible. Réessaie dans un instant.')
    end
    if v.suivante then
        local suite = v.suivante
        v.suivante = nil
        if actuelle(src, v) then withInventory(src, suite.action, false, suite.vie) end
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

local function envoyerCasier(src, entry)
    local donnees = lockerData(src, entry)
    if actuelle(src, entry) then TriggerClientEvent('gf_inventory:locker', src, donnees) end
end

exports('GetWeaponAccessories', function(src, weaponId, weaponName)
    local entry = enCache(src)
    if not entry then return {}, {} end
    local catalog = catalogue(weaponName)
    local selected = WeaponAccessories.validate(catalog, entry.accessories[weaponId] or {}) or {}
    local remove, add = {}, {}
    for kind, group in pairs(catalog) do
        local value = selected[kind]
        if value == nil and group.applyDefault then value = group.default end
        if value ~= nil then
            for _, option in ipairs(group.options) do remove[#remove + 1] = option end
            if value ~= '' then add[#add + 1] = value end
        end
    end
    if not actuelle(src, entry) then return {}, {} end
    return remove, add
end)

local function actualiserCasier(compte, uid, armes)
    local v = parUid(uid)
    if not v or v.id ~= compte then return end
    local src = v.src
    local entry = load(src)
    if not entry or entry.id ~= compte or not actuelle(src, entry) then return end
    for _, arme in ipairs(armes) do entry.obtained[arme] = true end
    entry.ordre = nil
    completerColoris(entry)
end

-- Le prix, les doublons et les coloris sont réglés ensemble dans gf_stats et gf_pass.
-- Ne renvoyer que les identifiants tirés du catalogue du serveur.
exports('ColorisArme', function(cle)
    local armes = core:GetWeaponCatalog()
    for _, arme in ipairs(armes) do
        if arme.id == cle then return GFInventaireColoris.autres(armes, famillesColoris(), cle) end
    end
end)

-- Une transaction de caisse, boutique ou pass a confirmé une acquisition.
-- Seul le cache du même compte est actualisé, même après reconnexion.
exports('ActualiserCasier', actualiserCasier)

-- Sans filtre, l'ordre et les chargeurs du catalogue restent inchangés.
-- Pour valider un choix, le noyau n'a besoin que des identifiants candidats.
exports('GetObtained', function(src, filtre)
    local entry = enCache(src)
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

-- Pendant une réouverture, la remise peut précéder la fin du même
-- préchargement. Une consultation ordinaire garde la lecture immédiate.
local function selectionPourMode(src)
    local v = visite(src)
    if not v or not actuelle(src, v) then return end
    if not v.cache and not v.busy then withInventory(src, function() end, true) end
    if actuelle(src, v) then return v.cache, not v.cache and v.busy ~= nil end
end

exports('GetEquipped', function(src, attendre)
    local entry, enCours
    if attendre then entry, enCours = selectionPourMode(src) else entry = enCache(src) end
    if not entry then return {}, enCours end
    local result = {}
    for i = 1, 2 do
        local id = entry.slots[i]
        if id and core:OwnsWeapon(src, id) then result[#result + 1] = id end
    end
    if not actuelle(src, entry) then return {} end
    return result
end)

-- Menu CUSTOM de l'onglet VOITURES (voir gf_inventory:customVehicle et custom.lua).
local MONDE_LOBBY = 0 -- monde du mode lobby (gf_core/config_serveur.lua), si gf_lobby ne répond pas

local customs = GFInventaireCustom.new({
    actuelle = actuelle,
    mode = function(src)
        local ok, mode = pcall(function() return core:GetMode(src) end)
        if ok then return mode end
        print('[gf_inventory] custom : gf_core arrêté ou mode indisponible')
    end,
    placer = function(src, monde)
        SetRoutingBucketPopulationEnabled(monde, false)
        SetRoutingBucketEntityLockdownMode(monde, 'strict')
        SetPlayerRoutingBucket(src, monde)
    end,
    -- gf_lobby connaît l'escouade actuelle du joueur, donc son monde.
    replacer = function(src, v)
        if GetResourceState('gf_lobby') == 'started' then
            local ok, fait = pcall(function() return exports.gf_lobby:RestoreLobbyWorld(src) end)
            if ok and fait then return end
            if not ok then print('[gf_inventory] custom : gf_lobby en panne, retour au monde de base') end
        end
        if actuelle(src, v) then SetPlayerRoutingBucket(src, MONDE_LOBBY) end
    end,
})

-- Refus journalisé, au plus une ligne par joueur et par minute.
local refusCustom = {}
local function journaliserRefusCustom(src, entry)
    if not RateLimit.autoriser(refusCustom, entry.jeton, 1, 60000, GetGameTimer()) then return end
    print(('[gf_inventory] customVehicle refusé pour %s (UID %s) : hors du lobby')
        :format(GetPlayerName(src) or '?', entry.uid))
end

local function preload(src)
    local v = visite(src)
    if not v then return end
    CreateThread(function()
        for _ = 1, 60 do
            if not actuelle(src, v) then return end
            if ready() then
                withInventory(src, function() end, true)
                if not actuelle(src, v) then return end
                -- Voiture équipée pour les modes (garage.lua) : état gf_vehicle.
                if GFGarage and GFGarage.charger then GFGarage.charger(src) end
                return
            end
            Wait(250)
        end
    end)
end

AddEventHandler('playerJoining', function() preload(source) end)
AddEventHandler('gf_db:sessionRouverte', function(src, id, jeton)
    local v, avant = V.rouvrir(src, id, jeton)
    if v then
        if avant then RateLimit.oublier(refusCustom, avant.jeton) end
        local annulee = customs.reouvrir(src, id, jeton)
        if annulee and v.presente() then
            TriggerClientEvent('gf_vehicles:annulerCustom', src, annulee)
            core:Notify(src, 'Session renouvelée. Tu peux rouvrir le menu CUSTOM depuis le casier.')
        end
        if v.presente() then preload(src) end
    end
end)
V.auRetrait(function(v)
    RateLimit.oublier(refusCustom, v.jeton)
    customs.oublier(v.route, v.jeton)
end)
AddEventHandler('playerDropped', function() V.depart(tonumber(source)) end)
AddEventHandler('onResourceStart', function(res)
    if res ~= GetCurrentResourceName() then return end
    for _, id in ipairs(GetPlayers()) do preload(tonumber(id)) end
end)

RegisterNetEvent('gf_inventory:requestLocker', function()
    local src = source
    withInventory(src, function(entry)
        envoyerCasier(src, entry)
    end, true)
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
        if statut == 'remplacee' or not actuelle(src, entry) then return end
        if ok then
            core:Notify(src, 'Voiture équipée : elle sera la tienne en redzone et en attaque.')
        else
            core:Notify(src, MESSAGES_VOITURE[statut] or MESSAGES_VOITURE.unavailable)
        end
        envoyerCasier(src, entry)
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
    withInventory(src, function(entry)
        local possede = possedeVoiture(src, modele)
        if not actuelle(src, entry) then return end
        if not possede then
            core:Notify(src, MESSAGES_VOITURE.not_owned)
            return
        end
        local enregistree, lu = GFGarage.custom(src, modele)
        if not actuelle(src, entry) then return end
        if lu == false then return core:Notify(src, MESSAGES_VOITURE.unavailable) end
        -- Pendant les requêtes, le joueur a pu partir en match : le mode se
        -- vérifie ici, sans plus aucune attente avant l'ouverture.
        local edition = customs.ouvrir(src, modele, entry)
        if not actuelle(src, entry) then return end
        if not edition then
            journaliserRefusCustom(src, entry)
            core:Notify(src, 'La custom de voiture s’ouvre seulement au lobby.')
            return
        end
        TriggerClientEvent('gf_vehicles:openMenu', src, {
            joueur = true,
            edition = edition,
            base = modele,
            customs = { [modele] = enregistree },
        })
    end)
end)

RegisterNetEvent('gf_inventory:saveVehicleCustom', function(modele, props, edition)
    local src = source
    local ouvert = customs.modele(src, edition)
    if not ouvert or modele ~= ouvert or type(props) ~= 'table' then return end
    local v = visite(src)
    if not v then return end
    local ok, statut = GFGarage.enregistrerCustom(src, modele, props)
    if statut == 'remplacee' or not actuelle(src, v) then return end
    if ok then
        core:Notify(src, 'Custom enregistrée : elle s’applique à cette voiture en redzone et en attaque.')
    else
        core:Notify(src, MESSAGES_VOITURE[statut] or MESSAGES_VOITURE.unavailable)
    end
end)

RegisterNetEvent('gf_inventory:customClosed', function(edition)
    customs.fermer(source, edition)
end)

local function changerVie(src)
    local v = V.contact(tonumber(src))
    if v and v.casier then v.casier.vie = {} end
end
local function changerMode(src)
    changerVie(src)
    -- Le noyau place le joueur, la custom n'y touche plus.
    customs.oublier(tonumber(src))
end
AddEventHandler('gf:modeLeft', changerMode)
AddEventHandler('gf:modeJoined', changerMode)
AddEventHandler('gf:playerKilled', changerVie)
AddEventHandler('gf:spawned', changerVie)

-- Ressource arrêtée pendant une custom : chaque joueur retrouve son monde.
AddEventHandler('onResourceStop', function(res)
    if res ~= GetCurrentResourceName() then return end
    customs.fermerTout()
end)

RegisterNetEvent('gf_inventory:equip', function(slot, weaponId)
    local src = source
    if (slot ~= 1 and slot ~= 2) or type(weaponId) ~= 'string' or #weaponId > 48 then return end
    withInventory(src, function(entry, appliquer)
        if not core:OwnsWeapon(src, weaponId) then return end
        if not actuelle(src, entry) then return end
        if core:GetMode(src) == 'redzone' then
            local canChange = GetResourceState('gf_redzone') == 'started'
                and exports.gf_redzone:CanChangeWeapons(src)
            if not canChange then
                if not actuelle(src, entry) then return end
                core:Notify(src, 'Sors de la zone de combat pour changer d’arme.')
                envoyerCasier(src, entry)
                return
            end
        end
        local slots = core:ResolveSelection(src, entry.slots)
        local other = slot == 1 and 2 or 1
        if slots[other] == weaponId then
            slots[other] = slots[slot]
        elseif next(famillesColoris()) ~= nil
            and GFInventaireColoris.memeFamille(core:GetWeaponCatalog(), famillesColoris(), slots[other], weaponId) then
            if not actuelle(src, entry) then return end
            -- Une seule couleur d'une même arme à la fois : l'autre emplacement l'a déjà.
            core:Notify(src, ('Cette arme est déjà équipée dans une autre couleur en emplacement %d.'):format(other))
            envoyerCasier(src, entry)
            return
        end
        if not actuelle(src, entry) then return end
        slots[slot] = weaponId
        MySQL.prepare.await('INSERT INTO gf_player_loadout (identifier, slot1, slot2) VALUES (?, ?, ?) '
            .. 'ON DUPLICATE KEY UPDATE slot1 = VALUES(slot1), slot2 = VALUES(slot2)',
            { entry.id, slots[1], slots[2] })
        if not actuelle(src, entry) then return end
        entry.slots = slots
        appliquer()
        if actuelle(src, entry) then envoyerCasier(src, entry) end
    end)
end)

RegisterNetEvent('gf_inventory:setAccessories', function(weaponId, choices)
    local src = source
    if type(weaponId) ~= 'string' or #weaponId > 48 then return end
    withInventory(src, function(entry, appliquer)
        local weapon
        for _, item in ipairs(core:GetOwnedWeapons(src)) do if item.id == weaponId then weapon = item break end end
        if not weapon or not actuelle(src, entry) then return end
        if core:GetMode(src) == 'redzone' and (GetResourceState('gf_redzone') ~= 'started'
            or not exports.gf_redzone:CanChangeWeapons(src)) then
            if not actuelle(src, entry) then return end
            core:Notify(src, 'Sors de la zone de combat pour modifier tes accessoires.')
            envoyerCasier(src, entry)
            return
        end
        local selected = WeaponAccessories.validate(catalogue(weapon.name), choices)
        if not selected or not actuelle(src, entry) then return end
        MySQL.prepare.await('INSERT INTO gf_weapon_accessories (identifier, weapon_id, selections) VALUES (?, ?, ?) '
            .. 'ON DUPLICATE KEY UPDATE selections = VALUES(selections)', { entry.id, weaponId, json.encode({ version = 2, choices = selected }) })
        if not actuelle(src, entry) then return end
        entry.accessories[weaponId] = selected
        appliquer()
        if not actuelle(src, entry) then return end
        core:Notify(src, 'Accessoires enregistrés.')
        envoyerCasier(src, entry)
        if actuelle(src, entry) then TriggerClientEvent('gf_inventory:accessoriesSaved', src, weaponId) end
    end)
end)

-- Interface interne de dons.lua, chargée après ce fichier.
GFInventaireServeur = {
    visite = visite, actuelle = actuelle, parUid = parUid,
    charger = load, avecInventaire = withInventory, actualiserCasier = actualiserCasier,
}
