-- =============================================================================
--  gf_vehicles - CLIENT
--  - ApplyCustom(veh, props?) : applique une custom (par défaut celle de
--    GlobalState.gf_vehicle_custom) ; appelé par gf_core sur chaque véhicule de mode.
--  - Menu de custom : aperçu local du véhicule, caméra, réglages en direct (ouvert
--    par gf_vehicles:openMenu ; la commande admin /customveh est retirée).
-- =============================================================================

-- Voitures du pack hors Git : si les fichiers de carspack n'étaient pas encore
-- là au chargement de config.lua, la liste publiée par le serveur les complète.
Config.AjouterPack(GlobalState.gf_vehicle_pack)

-- Noms affichés des véhicules (au lieu de « NULL ») et modèle -> nom
local MODEL_BY_HASH, BY_MODEL = {}, {}
for _, v in ipairs(Config.Vehicles) do
    AddTextEntry(v.model, v.label)
    MODEL_BY_HASH[joaat(v.model)] = v.model
    BY_MODEL[v.model] = v
end

-- Noms des pièces et livrées fournis par le pack (data/<modèle>/names.json,
-- écrit par scripts/ajouter_vehicule.py) : affichés dans l'onglet Pièces
local RES = GetCurrentResourceName()
for _, v in ipairs(Config.Vehicles) do
    local raw = LoadResourceFile(RES, ('data/%s/names.json'):format(v.model))
    if raw and raw ~= '' then
        local ok, names = pcall(json.decode, raw)
        if ok and type(names) == 'table' then
            for key, text in pairs(names) do
                if type(key) == 'string' and type(text) == 'string' then AddTextEntry(key, text) end
            end
        end
    end
end

-- ---------------------------------------------------------------- Application
local function applyCustom(veh, p)
    if not veh or veh == 0 or not DoesEntityExist(veh) then return end
    if not p then
        local customs = GlobalState.gf_vehicle_customs or {}
        p = customs[MODEL_BY_HASH[GetEntityModel(veh)] or '']
    end
    if type(p) ~= 'table' then return end
    SetVehicleModKit(veh, 0)

    if p.wheelType then SetVehicleWheelType(veh, p.wheelType) end
    for k, i in pairs(p.mods or {}) do
        local t = tonumber(k)
        if t then
            if i < 0 then RemoveVehicleMod(veh, t)
            elseif i < GetNumVehicleMods(veh, t) then SetVehicleMod(veh, t, i, false) end
        end
    end

    if p.paintType then
        SetVehicleModColor_1(veh, p.paintType, 0, 0)
        SetVehicleModColor_2(veh, p.paintType, 0)
    end
    if p.primary then SetVehicleCustomPrimaryColour(veh, p.primary.r, p.primary.g, p.primary.b) end
    if p.secondary then SetVehicleCustomSecondaryColour(veh, p.secondary.r, p.secondary.g, p.secondary.b) end
    if p.pearl or p.wheelColor then
        local pearl, wheel = GetVehicleExtraColours(veh)
        SetVehicleExtraColours(veh, p.pearl or pearl, p.wheelColor or wheel)
    end

    if p.windowTint then SetVehicleWindowTint(veh, p.windowTint) end
    ToggleVehicleMod(veh, 22, p.xenon == true)
    if p.xenon and p.xenonColor then SetVehicleXenonLightsColor(veh, p.xenonColor) end
    for side = 0, 3 do SetVehicleNeonLightEnabled(veh, side, p.neon == true) end
    if p.neonColor then SetVehicleNeonLightsColour(veh, p.neonColor.r, p.neonColor.g, p.neonColor.b) end
    if p.plateStyle then SetVehicleNumberPlateTextIndex(veh, p.plateStyle) end
    if p.plate then SetVehicleNumberPlateText(veh, p.plate) end
end
exports('ApplyCustom', applyCustom)

-- Liste pour le studio photo (gf_thumbs, famille « vehicles »)
exports('GetThumbList', function()
    local list = {}
    local versions = GlobalState.gf_vehicle_versions or {}
    for _, v in ipairs(Config.Vehicles) do
        list[#list + 1] = { id = v.model, label = v.label, version = versions[v.model] }
    end
    return list
end)

-- Photos des véhicules (data URL), générées en jeu par /thumbs vehicles
local function vehicleThumbs(vehicles)
    if GetResourceState('gf_thumbs') ~= 'started' then return {} end
    local ids = {}
    for _, v in ipairs(vehicles) do ids[#ids + 1] = v.model end
    local ok, res = pcall(function() return exports.gf_thumbs:Get('vehicles', ids) end)
    return ok and res or {}
end

-- Le casier donne accès à un seul modèle. Garder la liste affichée pendant
-- l'ouverture du menu, même quand les réglages de jantes sont reconstruits.
local function vehicleChoices(data)
    local vehicles = Config.Vehicles
    if data.joueur then vehicles = { BY_MODEL[data.base] } end
    local thumbs = vehicleThumbs(vehicles)
    local choices = {}
    for _, v in ipairs(vehicles) do
        choices[#choices + 1] = { model = v.model, label = v.label, thumb = thumbs[v.model] }
    end
    return choices
end

-- ---------------------------------------------------------------- Menu admin
local preview, cam, heading = nil, nil, 0.0
local previewHash, previewPos = nil, nil
local props = {}
local menu = nil          -- { vehicles, base, customs } envoyé par le serveur
local sceneEnCours, modeleEnCours
local currentModel = nil  -- modèle affiché dans l'aperçu
-- Mode joueur (bouton CUSTOM du casier, gf_inventory) : la voiture est posée sur
-- le toit de la Maze Bank, dans un monde privé ; le ped reste au lobby.
local MAZE_BANK = { x = -75.0, y = -818.6, z = 326.2, heading = 300.0 }
-- À plus d'un kilomètre du ped, le jeu dessine la voiture en version simplifiée,
-- sans ses pièces (mesuré : pièces posées mais invisibles à 1063 m). Le ped est
-- donc placé, invisible et gelé, à côté de la voiture, puis remis au lobby.
local pedLobby = nil -- { x, y, z, heading, visible } du ped avant la custom

local function pedSurLeToit(ped)
    local pos = GetEntityCoords(ped)
    pedLobby = { x = pos.x, y = pos.y, z = pos.z, heading = GetEntityHeading(ped), visible = IsEntityVisible(ped) }
    SetEntityVisible(ped, false, false)
    SetEntityCollision(ped, false, false)
    SetEntityInvincible(ped, true)
    FreezeEntityPosition(ped, true)
    SetEntityCoordsNoOffset(ped, MAZE_BANK.x + 8.0, MAZE_BANK.y, MAZE_BANK.z + 1.0, false, false, false)
end

local function pedAuLobby(ped)
    if not pedLobby then return end
    local p = pedLobby
    pedLobby = nil
    -- Le ped du lobby reste gelé : dans la scène, il tomberait du vide.
    SetEntityCoordsNoOffset(ped, p.x, p.y, p.z, false, false, false)
    SetEntityHeading(ped, p.heading)
    SetEntityCollision(ped, true, true)
    SetEntityVisible(ped, p.visible, false)
end
local menuVehicles

local function label(text, fallback)
    if not text or text == '' or text == 'NULL' then return fallback end
    local s = GetLabelText(text)
    if s == 'NULL' then return fallback end
    return s
end

-- Liste des réglages possibles pour le véhicule d'aperçu (dépend du type de jantes)
local function buildOptions()
    local veh = preview
    local mods = {}
    for _, slot in ipairs(Config.ModSlots) do
        local n = GetNumVehicleMods(veh, slot.type)
        if n > 0 then
            local choices = { { id = -1, label = 'Origine' } }
            for i = 0, n - 1 do
                choices[#choices + 1] = { id = i, label = label(GetModTextLabel(veh, slot.type, i), ('%s %d'):format(slot.label, i + 1)) }
            end
            mods[#mods + 1] = { type = slot.type, label = slot.label, choices = choices }
        end
    end
    local wheels = { { id = -1, label = 'Origine' } }
    for i = 0, GetNumVehicleMods(veh, 23) - 1 do
        wheels[#wheels + 1] = { id = i, label = label(GetModTextLabel(veh, 23, i), ('Jante %d'):format(i + 1)) }
    end
    return {
        mods = mods,
        wheels = wheels,
        paintTypes = Config.PaintTypes,
        wheelTypes = Config.WheelTypes,
        windowTints = Config.WindowTints,
        plateStyles = Config.PlateStyles,
        xenonColors = Config.XenonColors,
        gameColors = Config.GameColors,
        plateMax = Config.PlateMaxLength,
        vehicles = menuVehicles,
        joueur = menu and menu.joueur == true or nil,
        model = currentModel,
        base = menu and menu.base,
    }
end

local function closeMenu(annule)
    if not menu then return end
    local ancien, affichage = menu, cam ~= nil
    menu = nil
    if sceneEnCours then NewLoadSceneStop() sceneEnCours = nil end
    if modeleEnCours then SetModelAsNoLongerNeeded(modeleEnCours) modeleEnCours = nil end
    if cam then
        SetNuiFocus(false, false)
        SendNUIMessage({ type = 'close' })
        RenderScriptCams(false, true, 400, true, true)
        DestroyCam(cam, false)
        cam = nil
    end
    if preview and DoesEntityExist(preview) then
        SetEntityAsMissionEntity(preview, true, true)
        DeleteVehicle(preview)
    end
    preview = nil
    if previewHash then SetModelAsNoLongerNeeded(previewHash) end
    previewHash, currentModel, menuVehicles = nil, nil, nil
    if ancien.joueur then
        -- Retour au lobby : ped remis en place, streaming rendu au ped, monde
        -- d'avant (gf_inventory).
        if pedLobby then
            pedAuLobby(PlayerPedId())
            ClearFocus()
        end
        if not annule then TriggerServerEvent('gf_inventory:customClosed', ancien.edition) end
    elseif affichage then
        FreezeEntityPosition(PlayerPedId(), false)
    end
    -- En dernier : le lobby reprend le focus après nous.
    if affichage then exports.gf_ui:PopLayer(GetCurrentResourceName()) end
end

RegisterNetEvent('gf_vehicles:annulerCustom', function(edition)
    if menu and menu.joueur and menu.edition == edition then closeMenu(true) end
end)

-- Le serveur a déjà invalidé le menu. Rendre la scène avant le spawn,
-- même si le client attend encore les photos ou le chargement du modèle.
RegisterNetEvent('gf_core:modeChanged', function(mode)
    if mode ~= 'lobby' and menu and menu.joueur then closeMenu(true) end
end)

-- Passerelle de test NUI : fermeture demandée par la console serveur.
RegisterNetEvent('gf_testbridge:fermer', function(page)
    if page ~= GetCurrentResourceName() then return end
    if menu then closeMenu() end
end)

-- Véhicule local (non réseau) : seul l'admin le voit
local function spawnPreview()
    preview = CreateVehicle(previewHash, previewPos.x, previewPos.y, previewPos.z, heading, false, false)
    if preview == 0 then preview = nil return false end
    SetVehicleOnGroundProperly(preview)
    FreezeEntityPosition(preview, true)
    SetEntityInvincible(preview, true)
    SetVehicleDirtLevel(preview, 0.0)
    SetVehicleLights(preview, 2)
    return true
end

local function loadModel(model)
    local hash = joaat(model)
    if not IsModelInCdimage(hash) then
        print(('[gf_vehicles] Modèle inconnu : %s'):format(model))
        return nil
    end
    local edition = menu
    modeleEnCours = hash
    RequestModel(hash)
    local timeout = GetGameTimer() + 10000
    while menu == edition and not HasModelLoaded(hash) and GetGameTimer() < timeout do Wait(0) end
    if menu ~= edition then return end
    modeleEnCours = nil
    if HasModelLoaded(hash) then return hash end
    SetModelAsNoLongerNeeded(hash)
end

-- Affiche un autre véhicule dans l'aperçu, avec sa custom enregistrée
local function showModel(model)
    local hash = loadModel(model)
    if not hash then return false end
    if preview and DoesEntityExist(preview) then
        SetEntityAsMissionEntity(preview, true, true)
        DeleteVehicle(preview)
    end
    if previewHash and previewHash ~= hash then SetModelAsNoLongerNeeded(previewHash) end
    previewHash, currentModel = hash, model
    if not spawnPreview() then return false end
    local saved = menu and menu.customs and menu.customs[model]
    props = type(saved) == 'table' and json.decode(json.encode(saved)) or {}
    applyCustom(preview, props)
    return true
end

RegisterNetEvent('gf_vehicles:openMenu', function(data)
    if type(data) ~= 'table' or (data.joueur and not data.edition) then return end
    if menu then
        if not data.joueur or not menu.joueur or data.edition == menu.edition then return end
        closeMenu(true)
    end
    menu = data
    local choices = vehicleChoices(data)
    if menu ~= data then return end
    menuVehicles = choices
    local ped = PlayerPedId()
    if data.joueur then
        -- Le ped est invisible à côté de la voiture jusqu'à la fermeture.
        previewPos = vector3(MAZE_BANK.x, MAZE_BANK.y, MAZE_BANK.z)
        heading = MAZE_BANK.heading
        pedSurLeToit(ped)
        SetFocusPosAndVel(previewPos.x, previewPos.y, previewPos.z, 0.0, 0.0, 0.0)
        sceneEnCours = true
        NewLoadSceneStartSphere(previewPos.x, previewPos.y, previewPos.z, 60.0, 0)
        local limite = GetGameTimer() + 5000
        while menu == data and not IsNewLoadSceneLoaded() and GetGameTimer() < limite do Wait(0) end
        if menu ~= data then return end
        NewLoadSceneStop()
        sceneEnCours = nil
        RequestCollisionAtCoord(previewPos.x, previewPos.y, previewPos.z)
    else
        previewPos = GetOffsetFromEntityInWorldCoords(ped, 0.0, 7.0, 0.0)
        heading = GetEntityHeading(ped) + 140.0
    end
    if not showModel(data.base or Config.DefaultModel) then
        if menu == data then closeMenu() end
        return
    end
    if not data.joueur then FreezeEntityPosition(ped, true) end

    local vpos = GetEntityCoords(preview)
    cam = CreateCam('DEFAULT_SCRIPTED_CAMERA', true)
    local c = GetOffsetFromEntityInWorldCoords(preview, -4.5, 5.5, 1.6)
    SetCamCoord(cam, c.x, c.y, c.z)
    PointCamAtCoord(cam, vpos.x, vpos.y, vpos.z + 0.3)
    SetCamFov(cam, 50.0)
    RenderScriptCams(true, true, 500, true, true)

    exports.gf_ui:PushLayer(GetCurrentResourceName())
    SetNuiFocus(true, true)
    SendNUIMessage({ type = 'open', options = buildOptions(), props = props })
end)

-- Un réglage modifié dans le menu : on l'applique à l'aperçu
RegisterNUICallback('change', function(data, cb)
    if not preview or type(data) ~= 'table' then return cb({}) end
    if type(data.props) == 'table' then props = data.props end
    applyCustom(preview, props)
    -- Le type de jantes change la liste des jantes disponibles
    cb(data.rebuild and buildOptions() or {})
end)

-- Réinitialiser : nouvel aperçu d'origine, custom vide
RegisterNUICallback('reset', function(_, cb)
    if not preview then return cb({}) end
    SetEntityAsMissionEntity(preview, true, true)
    DeleteVehicle(preview)
    props = {}
    spawnPreview()
    cb({ options = preview and buildOptions() or nil })
end)

-- Onglet Véhicule : changer de véhicule dans l'aperçu
RegisterNUICallback('selectVehicle', function(data, cb)
    if not preview or modeleEnCours or type(data) ~= 'table' or type(data.model) ~= 'string' then return cb({}) end
    if menu and menu.joueur and data.model ~= menu.base then return cb({}) end
    if not showModel(data.model) then return cb({}) end
    cb({ options = buildOptions(), props = props })
end)

RegisterNUICallback('rotate', function(data, cb)
    if preview and type(data) == 'table' and type(data.delta) == 'number' then
        heading = (heading + data.delta) % 360.0
        SetEntityHeading(preview, heading)
    end
    cb({})
end)

RegisterNUICallback('save', function(_, cb)
    if not menu or not preview or modeleEnCours then return cb({}) end
    if menu.joueur then
        TriggerServerEvent('gf_inventory:saveVehicleCustom', currentModel, props, menu.edition)
    else
        TriggerServerEvent('gf_vehicles:saveCustom', currentModel, props)
    end
    closeMenu()
    cb({})
end)

RegisterNUICallback('close', function(_, cb)
    closeMenu()
    cb({})
end)

AddEventHandler('onResourceStop', function(res)
    if res == GetCurrentResourceName() then closeMenu()
    elseif res == 'gf_inventory' and menu and menu.joueur then closeMenu(true) end
end)
