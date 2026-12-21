-- Décor local identique dans l'instance partagée. Aucun objet réseau à migrer.
local objets, generation, dansZone = {}, 0, false
local altitude = 1550.0

-- Vérifie le chargement de la nouvelle terrasse avant la première entrée.
CreateThread(function()
    local modele = joaat('sol_skydeck_v2')
    local limite = GetGameTimer() + 12000
    while not IsModelInCdimage(modele) and GetGameTimer() < limite do Wait(100) end
    if not IsModelInCdimage(modele) then return end
    RequestModel(modele)
    while not HasModelLoaded(modele) and GetGameTimer() < limite do Wait(100) end
    print(('[gf_admin] sol_skydeck_v2 chargé : %s'):format(HasModelLoaded(modele)))
    SetModelAsNoLongerNeeded(modele)
end)

TerrassePrete = false

local function nettoyer()
    generation = generation + 1
    TerrassePrete = false
    for _, entite in ipairs(objets) do
        if DoesEntityExist(entite) then DeleteEntity(entite) end
    end
    objets = {}
end

local function objet(nom, x, y, z, angle, session, plante)
    local hash = joaat(nom)
    if plante and not IsModelInCdimage(hash) then return end
    RequestModel(hash)
    local limite = GetGameTimer() + 7000
    while not HasModelLoaded(hash) and GetGameTimer() < limite and generation == session do Wait(0) end
    if generation ~= session or not HasModelLoaded(hash) then
        SetModelAsNoLongerNeeded(hash)
        return
    end
    local entite = CreateObjectNoOffset(hash, x, y, z, false, false, false)
    SetModelAsNoLongerNeeded(hash)
    if entite == 0 then return end
    SetEntityAsMissionEntity(entite, true, true)
    SetEntityHeading(entite, angle)
    FreezeEntityPosition(entite, true)
    SetEntityLodDist(entite, 250)
    if plante then SetEntityCollision(entite, false, false) end
    objets[#objets + 1] = entite
    return entite
end

local function planter(session)
    for _, angle in ipairs({ 0.91, -0.91, 2.38, -2.38 }) do
        if generation ~= session then return end
        objet('prop_plant_01a', 30 * math.sin(angle), 30 * math.cos(angle), altitude + 0.78, 0.0, session, true)
    end
    for i = 0, 15 do
        local a = (i + 0.5) * math.pi / 8
        if generation ~= session then return end
        objet('prop_palm_med_01a', 37 * math.sin(a), 37 * math.cos(a), altitude + 0.35, i * 57 % 360, session, true)
        for j = -2, 2 do
            local t = a + j * 0.052
            local plante = j % 2 == 0 and 'prop_plant_01a' or 'prop_bush_med_03'
            objet(plante, 36.7 * math.sin(t), 36.7 * math.cos(t), altitude + 0.56, i * 21, session, true)
        end
        Wait(0)
    end
end

RegisterNetEvent('gf_core:modeChanged', function(mode)
    dansZone = mode == 'staff'
    nettoyer()
end)

AddEventHandler('gf_core:spawned', function()
    if not dansZone then return end
    nettoyer()
    local session = generation
    CreateThread(function()
        local plateforme = objet('sol_skydeck_v2', 0.0, 0.0, altitude, 0.0, session)
        local fin = GetGameTimer() + 4500
        local ped = PlayerPedId()
        local pos = GetEntityCoords(ped)
        while plateforme and generation == session and GetGameTimer() < fin do
            RequestCollisionAtCoord(pos.x, pos.y, altitude)
            local trouve, sol = GetGroundZFor_3dCoord(pos.x, pos.y, altitude + 3.0, false)
            if trouve and math.abs(sol - altitude) < 0.2 then
                FreezeEntityPosition(ped, false)
                TerrassePrete = true
                print(('[gf_admin] sol_skydeck_v2 actif, modèle %s, sol %.2f'):format(GetEntityModel(plateforme), sol))
                CreateThread(function() planter(session) end)
                break
            end
            Wait(0)
        end
        if generation ~= session then return end
        if not TerrassePrete then
            print('[gf_admin] Plateforme ou collision indisponible, retour au lobby.')
            TriggerServerEvent('gf_admin:service', false)
            return
        end
        while generation == session do
            HideHudAndRadarThisFrame()
            local p = GetEntityCoords(PlayerPedId())
            -- Halo du trèfle et éclairage rasant des lettres en relief.
            if p.y > -26.0 then
                DrawLightWithRange(-7.55, 29.8, altitude + 4.5, 28, 255, 91, 4.8, 2.4)
                for x = -3, 9, 6 do
                    DrawLightWithRange(x + 0.0, 29.95, altitude + 3.65, 60, 255, 130, 3.6, 0.95)
                end
            end
            if p.z < altitude - 2.0 and p.z > altitude - 30.0 then
                SetEntityCoordsNoOffset(PlayerPedId(), 0.0, -15.0, altitude + 1.1, false, false, false)
            end
            Wait(0)
        end
    end)
end)

AddEventHandler('onResourceStop', function(nom)
    if nom == GetCurrentResourceName() then nettoyer() end
end)
