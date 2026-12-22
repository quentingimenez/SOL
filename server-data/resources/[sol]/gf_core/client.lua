-- =============================================================================
--  gf_core - CLIENT
--  Exécute ce que le serveur demande : apparition, armes, gel, protection,
--  mode spectateur. Le client ne décide jamais du score ni des victoires.
-- =============================================================================

local protected = false
local spectator = false
local spawning = false
local hasSpawned = false
local spawnSeq = 0       -- incrémenté à chaque ordre de spawn (ignorer les anciens)
local modeVehicle = nil  -- véhicule donné par le mode (redzone)

-- Supprime le véhicule de mode (touche F en redzone, changement de mode...)
local function deleteModeVehicle()
    local veh = modeVehicle
    modeVehicle = nil
    if veh and DoesEntityExist(veh) then
        SetEntityAsMissionEntity(veh, true, true)
        DeleteVehicle(veh)
        if DoesEntityExist(veh) then DeleteEntity(veh) end
    end
    TriggerServerEvent('gf_core:vehicleGone')
end
exports('DeleteModeVehicle', deleteModeVehicle)
exports('GetModeVehicle', function() return modeVehicle end)

-- Modèles qui ont fait planter ce client au chargement (marqueur KVP posé avant
-- le chargement, retiré après : s'il est encore là au démarrage, le jeu a planté).
-- Un tel modèle n'est plus jamais utilisé comme véhicule de base sur ce PC : on
-- reprend le véhicule du mode, pour ne pas replanter en boucle. La mise de côté vaut
-- pour une version du modèle (GlobalState.gf_vehicle_versions, publié par gf_vehicles) :
-- si le fichier change, le modèle est retenté tout seul.
-- Marqueur et mises de côté gérés par le module commun CrashMarker (crash_marker.lua),
-- avec les natives KVP passées explicitement (aucun appel au chargement du module).
local crashMarker = CrashMarker.new('gf_core:vehicleLoading', 'gf_core:badv:', {
    get = GetResourceKvpString,
    set = SetResourceKvp,
    del = DeleteResourceKvp,
})
local function vehicleVersion(model)
    local versions = GlobalState.gf_vehicle_versions
    return tostring(type(versions) == 'table' and versions[model] or '0')
end
local function badVehicle(model)
    return crashMarker:isBad(model, vehicleVersion(model))
end
do
    -- recover relève le plantage, écrit la mise de côté puis efface le marqueur
    -- avant de renvoyer le modèle (on ignore la version, superflue ici).
    local model = crashMarker:recover()
    if model then
        print(("^1[gf_core] Le modèle %s a fait planter le jeu : mis de côté tant qu'il ne change pas^0"):format(model))
        TriggerServerEvent('gf_core:vehicleCrashed', model)
    end
end

-- Natifs des chutes, passés à GFChute (testable sans le jeu).
local NATIFS_CHUTE = {
    SetFallDamageMultiplier = SetFallDamageMultiplier,
    SetFallDamageLandOnFootMultiplier = SetFallDamageLandOnFootMultiplier,
    SetPlayerKillFallHeight = SetPlayerKillFallHeight,
}
GFChute.appliquer(Config, NATIFS_CHUTE)

local function giveVehicle(model, x, y, z, heading)
    -- Voiture équipée au casier (gf_inventory, état gf_vehicle), sinon véhicule
    -- de base (gf_vehicles), sauf modèle non déclaré ou qui a déjà fait planter
    -- ce client (vehicule_mode.lua).
    if GetResourceState('gf_vehicles') == 'started' then
        model = GFVehiculeMode.choisir(model, LocalPlayer.state.gf_vehicle, GlobalState.gf_vehicle_base,
            GlobalState.gf_vehicle_versions, badVehicle)
    end
    local hash = joaat(model)
    if not IsModelInCdimage(hash) or not IsModelAVehicle(hash) then
        print(('[gf_core] Modèle de véhicule inconnu : %s'):format(model))
        return
    end
    crashMarker:begin(model, vehicleVersion(model))
    RequestModel(hash)
    local timeout = GetGameTimer() + 10000
    while not HasModelLoaded(hash) and GetGameTimer() < timeout do Wait(0) end
    if not HasModelLoaded(hash) then crashMarker:finish() return end

    local ped = PlayerPedId()
    local veh = CreateVehicle(hash, x, y, z, heading, true, false)
    SetModelAsNoLongerNeeded(hash)
    -- quelques images pour que le rendu du modèle ait eu lieu avant de lever le marqueur
    CreateThread(function() Wait(3000) crashMarker:finish() end)
    if veh == 0 then return end

    SetVehicleOnGroundProperly(veh)
    SetVehicleNumberPlateText(veh, 'SOL PVP')
    SetVehicleDirtLevel(veh, 0.0)
    SetVehRadioStation(veh, 'OFF')
    -- Véhicule de mode indestructible : il ne prend aucun dégât et ne peut pas
    -- exploser, dans la zone comme en dehors. Pas de « bulletProof » : les
    -- balles traversent toujours les vitres et touchent les occupants.
    SetEntityInvincible(veh, true)
    SetEntityProofs(veh, false, true, true, true, false, false, false, false)
    SetVehicleExplodesOnHighExplosionDamage(veh, false)
    SetDisableVehiclePetrolTankFires(veh, true)
    SetVehicleCanBreak(veh, false)
    -- Custom : celle du joueur sur sa voiture équipée (bouton CUSTOM du casier,
    -- état gf_vehicle_custom), sinon celle par défaut de gf_vehicles.
    if GetResourceState('gf_vehicles') == 'started' then
        local perso = GFVehiculeMode.custom(model, LocalPlayer.state.gf_vehicle, GlobalState.gf_vehicle_base,
            LocalPlayer.state.gf_vehicle_custom)
        exports.gf_vehicles:ApplyCustom(veh, perso)
    end
    SetVehicleEngineOn(veh, true, true, false)
    SetPedIntoVehicle(ped, veh, -1)
    modeVehicle = veh

    local t = GetGameTimer() + 2000
    while not NetworkGetEntityIsNetworked(veh) and GetGameTimer() < t do Wait(0) end
    TriggerServerEvent('gf_core:vehicle', NetworkGetNetworkIdFromEntity(veh))
    return veh
end

-- Donne un véhicule de mode au joueur (l'ancien est supprimé) et l'installe dedans.
-- Utilisé par les modes (points véhicule). Retourne le véhicule créé.
exports('GiveModeVehicle', function(model, x, y, z, heading)
    if modeVehicle and DoesEntityExist(modeVehicle) then
        SetEntityAsMissionEntity(modeVehicle, true, true)
        DeleteVehicle(modeVehicle)
    end
    modeVehicle = nil
    return giveVehicle(model, x + 0.0, y + 0.0, z + 0.0, (heading or 0.0) + 0.0)
end)

-- ---------------------------------------------------------------- Utilitaires
local function loadModel(hash)
    RequestModel(hash)
    local timeout = GetGameTimer() + 10000
    while not HasModelLoaded(hash) and GetGameTimer() < timeout do Wait(0) end
    return HasModelLoaded(hash)
end

-- Place le joueur au sol, même si la hauteur (z) de la config est approximative
local function placeOnGround(ped, x, y, z)
    SetEntityCoordsNoOffset(ped, x, y, z, false, false, false)
    FreezeEntityPosition(ped, true)

    local timeout = GetGameTimer() + 4000
    while not HasCollisionLoadedAroundEntity(ped) and GetGameTimer() < timeout do
        RequestCollisionAtCoord(x, y, z)
        Wait(0)
    end

    for _, h in ipairs({ z + 30.0, z + 100.0, 400.0, 900.0 }) do
        local found, groundZ = GetGroundZFor_3dCoord(x, y, h, false)
        if found then
            z = groundZ + 0.5
            break
        end
    end

    SetEntityCoordsNoOffset(ped, x, y, z, false, false, false)
    FreezeEntityPosition(ped, false)
end

-- Emplacements d'armes : slots[1] = arme sur la touche 1, slots[2] = touche 2...
-- Remplis dans l'ordre où les armes ont été choisies (ou listées dans la config).
local slots = {}
local componentsApplied = {}

local function componentSignature(weapon)
    local values = {}
    for _, item in ipairs(weapon.removeComponents or {}) do values[#values + 1] = '-' .. item end
    for _, item in ipairs(weapon.components or {}) do values[#values + 1] = '+' .. item end
    table.sort(values)
    return table.concat(values, '|')
end

local function monterComposants(ped, hash, arme, precedent)
    for _, comp in ipairs(arme.removeComponents or {}) do RemoveWeaponComponentFromPed(ped, hash, joaat(comp)) end
    for _, comp in ipairs(arme.components or {}) do
        GiveWeaponComponentToPed(ped, hash, joaat(comp))
        if comp:match('^GF_.*_CLIP_60$') and not (precedent or ''):find('+' .. comp, 1, true) then
            SetAmmoInClip(ped, hash, 60)
        end
    end
end

-- Armes au choix : list = { { name, ammo, components = {}, tint }, ... }
local function applyWeapons(ped, list, armour)
    RemoveAllPedWeapons(ped, true)
    slots = {}
    componentsApplied = {}
    for _, w in ipairs(list or {}) do
        local hash = joaat(w.name)
        GiveWeaponToPed(ped, hash, w.ammo or 250, false, false)
        SetPedInfiniteAmmo(ped, true, hash) -- réserve illimitée, il faut quand même recharger
        monterComposants(ped, hash, w)
        componentsApplied[hash] = componentSignature(w)
        if w.tint then SetPedWeaponTintIndex(ped, hash, w.tint) end
        slots[#slots + 1] = hash
    end
    if slots[1] then SetCurrentPedWeapon(ped, slots[1], true) end
    SetPedArmour(ped, armour or 0)
end

-- Touches 1, 2... : sortir l'arme de l'emplacement correspondant
local function selectSlot(i)
    local ped = PlayerPedId()
    local hash = slots[i]
    if not hash or IsEntityDead(ped) or not HasPedGotWeapon(ped, hash, false) then return end
    SetCurrentPedWeapon(ped, hash, true)
end

-- Liste pour le studio photo (gf_thumbs, famille « weapons ») : une photo par arme du catalogue
exports('GetWeaponThumbList', function()
    local list = {}
    for _, w in pairs(Config.Weapons) do
        list[#list + 1] = { id = w.name, label = w.label, version = w.thumbVersion }
    end
    table.sort(list, function(x, y) return x.id < y.id end)
    return list
end)

for i = 1, Config.WeaponSlots do
    RegisterCommand('+gf_slot' .. i, function() selectSlot(i) end, false)
    RegisterCommand('-gf_slot' .. i, function() end, false)
    RegisterKeyMapping('+gf_slot' .. i, ('SOL PVP : arme %d'):format(i), 'keyboard', tostring(i))
end

-- ---------------------------------------------------------------- HUD des armes
-- Envoie à gf_ui les armes des emplacements (touche, nom, chargeur) et celle en main.
-- Nom affiché : label du catalogue, sinon le nom GTA sans « WEAPON_ ».
local WEAPON_INFO = {}
for _, w in pairs(Config.Weapons) do
    WEAPON_INFO[joaat(w.name)] = { name = w.name, label = w.label }
end

CreateThread(function()
    local last, initial = {}, true
    while true do
        local mode = #slots > 0 and LocalPlayer.state.gf_mode
        local ped = mode and mode ~= 'lobby' and PlayerPedId()
        local count, list = 0, nil
        if ped and not IsEntityDead(ped) and IsEntityVisible(ped) then
            local current = GetSelectedPedWeapon(ped)
            for i, hash in ipairs(slots) do
                if HasPedGotWeapon(ped, hash, false) then
                    count = count + 1
                    local info = WEAPON_INFO[hash]
                    local name = info and info.name or tostring(hash)
                    local _, clip = GetAmmoInClip(ped, hash)
                    local capacity, active, key = GetMaxAmmoInClip(ped, hash, true), hash == current, tostring(i)
                    local row = last[count]
                    -- Le HUD conserve la liste reçue. Garder l'ancien instantané
                    -- intact et ne copier les lignes que si l'affichage change.
                    if not row or row.key ~= key or row.name ~= name
                        or row.clip ~= clip or row.clipMax ~= capacity or row.active ~= active then
                        list = list or table.move(last, 1, count - 1, 1, {})
                        row = { key = key, name = name, label = info and info.label or '?',
                            clip = clip, clipMax = capacity, active = active }
                    end
                    if list then list[count] = row end
                end
            end
        end
        if initial or list or count ~= #last then
            last, initial = list or table.move(last, 1, count, 1, {}), false
            TriggerEvent('gf_ui:weapons', count > 0 and last or nil)
        end
        Wait(100)
    end
end)

-- Contrôles GTA désactivés : roue des armes (TAB), molette, touches de
-- catégories d'armes (1 à 9 de GTA) et changement d'arme en véhicule.
local WEAPON_SWITCH_CONTROLS = {
    37,                                     -- roue des armes (TAB)
    12, 13, 14, 15, 16, 17,                 -- navigation / molette dans la roue
    99, 100, 115, 116,                      -- arme suivante / précédente (véhicule)
    157, 158, 159, 160, 161, 162, 163, 164, 165, -- touches 1 à 9 de GTA
    261, 262,                               -- molette : arme suivante / précédente
}

-- Gèle / dégèle le joueur ET son véhicule s'il est dedans
local function setFrozen(on)
    local ped = PlayerPedId()
    FreezeEntityPosition(ped, on)
    local veh = GetVehiclePedIsIn(ped, false)
    if veh ~= 0 then
        FreezeEntityPosition(veh, on)
        SetVehicleEngineOn(veh, true, true, false)
    end
end

local function setProtected(on)
    protected = on
    SetEntityInvincible(PlayerPedId(), on)
end

local function setSpectator(on)
    spectator = on
    local ped = PlayerPedId()
    SetEntityVisible(ped, not on, false)
    SetEntityCollision(ped, not on, not on)
    FreezeEntityPosition(ped, on)
    if on then RemoveAllPedWeapons(ped, true) end
end

-- ---------------------------------------------------------------- Événements serveur
RegisterNetEvent('gf_core:spawn', function(o)
    spawnSeq = spawnSeq + 1
    local seq = spawnSeq
    CreateThread(function()
        while spawning do Wait(50) end
        -- Un spawn plus récent a été reçu pendant l'attente : le plus ancien
        -- ne doit plus déplacer le joueur ni rejouer le fondu.
        if seq ~= spawnSeq then return end
        spawning = true

        local ok, err = pcall(function()
            DoScreenFadeOut(250)
            local t = GetGameTimer() + 1000
            while not IsScreenFadedOut() and GetGameTimer() < t do Wait(0) end

            local model = joaat(Config.PlayerModel)
            if GetEntityModel(PlayerPedId()) ~= model and loadModel(model) then
                SetPlayerModel(PlayerId(), model)
                SetPedDefaultComponentVariation(PlayerPedId())
                SetModelAsNoLongerNeeded(model)
            end

            -- L'ancien véhicule est supprimé par le serveur ; on oublie la référence
            -- (sauf keepVehicle : il reste dans la manche)
            if not o.keepVehicle then
                if modeVehicle and DoesEntityExist(modeVehicle) then
                    SetEntityAsMissionEntity(modeVehicle, true, true)
                    DeleteVehicle(modeVehicle)
                end
                modeVehicle = nil
            end

            local x, y, z = o.x + 0.0, o.y + 0.0, o.z + 0.0
            RequestCollisionAtCoord(x, y, z)
            NetworkResurrectLocalPlayer(x, y, z, (o.heading or 0.0) + 0.0, true, true, false)

            local ped = PlayerPedId()
            ClearPedTasksImmediately(ped)
            ClearPlayerWantedLevel(PlayerId())
            SetEntityHealth(ped, GetEntityMaxHealth(ped))
            SetCanAttackFriendly(ped, true, false)

            if o.spectator or o.plateformeStaff then
                SetEntityCoordsNoOffset(ped, x, y, z, false, false, false)
            else
                placeOnGround(ped, x, y, z)
            end
            SetEntityHeading(ped, (o.heading or 0.0) + 0.0)

            setSpectator(o.spectator and true or false)
            if not o.spectator then
                -- o.weapons vide = apparition sans arme : le lobby doit retirer
                -- celles de la manche précédente.
                applyWeapons(ped, o.weapons or {}, o.armour)
            end
            setProtected((o.protected or o.spectator) and true or false)
            FreezeEntityPosition(ped, (o.freeze or o.spectator) and true or false)

            if o.vehicle and not o.spectator then
                local p = GetEntityCoords(ped)
                FreezeEntityPosition(ped, false) -- un personnage gelé ne monte pas en voiture
                giveVehicle(o.vehicle, p.x, p.y, p.z, (o.heading or 0.0) + 0.0)
                if o.freeze then setFrozen(true) end
            end

            -- Événement local pour les modes (ex. suivi du véhicule)
            -- Pas de dégâts de chute (chute.lua), réappliqué à chaque apparition.
            GFChute.appliquer(Config, NATIFS_CHUTE)
            TriggerEvent('gf_core:spawned', { vehicle = modeVehicle, spectator = o.spectator and true or false })
        end)

        if not ok then
            print(('[gf_core] erreur de spawn : %s'):format(tostring(err)))
        end

        -- Même si le spawn échoue, ne jamais laisser l'écran de chargement
        -- bloqué : le joueur doit au moins voir le jeu et pouvoir utiliser /lobbyui.
        ShutdownLoadingScreen()
        ShutdownLoadingScreenNui()
        DoScreenFadeIn(400)
        spawning = false
        hasSpawned = true
    end)
end)

RegisterNetEvent('gf_core:setProtected', function(on)
    setProtected(on)
end)

-- Dégât rendu par le serveur pour un tir mêlé (server.lua, weaponDamageEvent). Le
-- montant est fixé par le serveur ; rien n'est appliqué si le joueur est mort,
-- protégé ou spectateur.
RegisterNetEvent('gf_core:degat', function(degat)
    local ped = PlayerPedId()
    if protected or spectator or IsEntityDead(ped) then return end
    if math.type(degat) ~= 'integer' or degat < 1 then return end
    ApplyDamageToPed(ped, degat, true)
end)

RegisterNetEvent('gf_core:modeChanged', function()
    if modeVehicle and DoesEntityExist(modeVehicle) then
        SetEntityAsMissionEntity(modeVehicle, true, true)
        DeleteVehicle(modeVehicle)
    end
    modeVehicle = nil
end)

RegisterNetEvent('gf_core:freeze', function(on)
    setFrozen(on)
end)

RegisterNetEvent('gf_core:giveWeapons', function(list, armour)
    applyWeapons(PlayerPedId(), list, armour)
end)

RegisterNetEvent('gf_core:updateWeapons', function(list)
    local ped = PlayerPedId()
    if IsEntityDead(ped) then return end
    if type(list) ~= 'table' then return end
    local selected, oldSlot = GetSelectedPedWeapon(ped), nil
    local wanted, nextSlots = {}, {}
    for i, hash in ipairs(slots) do if hash == selected then oldSlot = i end end
    for _, weapon in ipairs(list) do
        local hash = joaat(weapon.name)
        wanted[hash] = true
        nextSlots[#nextSlots + 1] = hash
    end
    for _, hash in ipairs(slots) do
        if not wanted[hash] then RemoveWeaponFromPed(ped, hash) componentsApplied[hash] = nil end
    end
    for i, weapon in ipairs(list) do
        local hash = nextSlots[i]
        local missing = not HasPedGotWeapon(ped, hash, false)
        if missing then
            GiveWeaponToPed(ped, hash, weapon.ammo or 250, false, false)
            SetPedInfiniteAmmo(ped, true, hash)
            if weapon.tint then SetPedWeaponTintIndex(ped, hash, weapon.tint) end
        end
        local signature = componentSignature(weapon)
        if missing or componentsApplied[hash] ~= signature then
            monterComposants(ped, hash, weapon, not missing and componentsApplied[hash])
            componentsApplied[hash] = signature
        end
    end
    slots = nextSlots
    if wanted[selected] then SetCurrentPedWeapon(ped, selected, true)
    elseif oldSlot and slots[oldSlot] then SetCurrentPedWeapon(ped, slots[oldSlot], true) end
end)

-- ---------------------------------------------------------------- Boucle permanente
CreateThread(function()
    SetMaxWantedLevel(0)
    for i = 1, 15 do EnableDispatchService(i, false) end
    NetworkSetFriendlyFireOption(true)

    while true do
        local pid = PlayerId()
        local ped = PlayerPedId()

        if not Config.HealthRegen then
            SetPlayerHealthRechargeMultiplier(pid, 0.0)
        end

        -- Pas de roue des armes : seulement les touches 1, 2... (voir selectSlot)
        for _, control in ipairs(WEAPON_SWITCH_CONTROLS) do
            DisableControlAction(0, control, true)
        end
        HudWeaponWheelIgnoreSelection()

        -- Pas de collision entre véhicules (évite les « pits » entre joueurs).
        -- Les joueurs à pied restent percutables.
        local mode = LocalPlayer.state.gf_mode
        local antiEcrasement = GfEcrasement.MODES[mode]
        local monVeh = (Config.DisableVehicleCollisions or antiEcrasement) and GetVehiclePedIsIn(ped, false) or 0
        if Config.DisableVehicleCollisions and monVeh ~= 0 then
            local pos = GetEntityCoords(monVeh)
            for _, other in ipairs(GetGamePool('CVehicle')) do
                if other ~= monVeh and #(GetEntityCoords(other) - pos) < 80.0 then
                    SetEntityNoCollisionEntity(monVeh, other, true)
                    SetEntityNoCollisionEntity(other, monVeh, true)
                end
            end
        end

        -- Anti-écrasement (redzone, attaque) : un véhicule proche qui roule
        -- traverse les joueurs à pied, dans les deux sens (ecrasement.lua).
        -- À l'arrêt ou plus loin, il reste solide : les balles le touchent.
        local posConducteur, vitesse
        if antiEcrasement then
            if monVeh == 0 then
                local pos = GetEntityCoords(ped)
                for _, veh in ipairs(GetGamePool('CVehicle')) do
                    local distance = #(GetEntityCoords(veh) - pos)
                    if distance < GfEcrasement.DISTANCE and GfEcrasement.couper(mode, distance, GetEntitySpeed(veh)) then
                        SetEntityNoCollisionEntity(ped, veh, true)
                        SetEntityNoCollisionEntity(veh, ped, true)
                    end
                end
            else
                vitesse = GetEntitySpeed(monVeh)
                if vitesse > GfEcrasement.VITESSE then posConducteur = GetEntityCoords(ped) end
            end
        end

        -- Pas de tir ni de coups de poing quand on est protégé (lobby, préparation, spectateur)
        if protected or spectator or mode == 'lobby' then
            DisablePlayerFiring(pid, true)
            DisableControlAction(0, 140, true) -- coup léger
            DisableControlAction(0, 141, true) -- coup fort
            DisableControlAction(0, 142, true) -- coup alternatif
            DisableControlAction(0, 24, true)  -- tirer
            DisableControlAction(0, 257, true) -- tirer (alternatif)
        end

        -- Le personnage peut changer (réapparition) : on réapplique l'invincibilité
        SetEntityInvincible(ped, protected or spectator)

        -- Pas de bonus de tir à la tête de près : GTA multiplie les dégâts d'un
        -- tir à la tête sur un joueur en deçà d'une distance propre à chaque
        -- arme (G36 : 396 à 10 m, 29 de loin). Sans « coups critiques », la tête
        -- prend les mêmes dégâts à toute distance. Appliqué à tous les joueurs :
        -- le jeu du tireur calcule le dégât sur sa copie de la cible.
        for _, joueur in ipairs(GetActivePlayers()) do
            local p = joueur == pid and ped or GetPlayerPed(joueur)
            if p ~= 0 then SetPedSuffersCriticalHits(p, false) end
            if posConducteur and joueur ~= pid and p ~= 0 and not IsPedInAnyVehicle(p, false)
                and GfEcrasement.couper(mode, #(GetEntityCoords(p) - posConducteur), vitesse) then
                SetEntityNoCollisionEntity(monVeh, p, true)
                SetEntityNoCollisionEntity(p, monVeh, true)
            end
        end

        -- Aucun dégât d'explosion, et aucun dégât de choc tant que le joueur est
        -- dans un véhicule (accident, percussion). À pied, le choc reste actif
        -- pour garder les dégâts de chute.
        SetEntityProofs(ped, false, false, true, IsPedInAnyVehicle(ped, false), false, false, false, false)

        Wait(0)
    end
end)

-- ---------------------------------------------------------------- Connexion
CreateThread(function()
    while not NetworkIsSessionStarted() do Wait(250) end
    exports.spawnmanager:setAutoSpawn(false)
    TriggerServerEvent('gf_core:ready')

    -- Filet de sécurité : si le serveur n'a pas envoyé (ou si le client a raté)
    -- gf_core:spawn, l'écran de chargement resterait sinon indéfiniment.
    SetTimeout(10000, function()
        if not hasSpawned then
            print('[gf_core] aucun spawn reçu après 10 s, libération de l’écran de chargement')
            ShutdownLoadingScreen()
            ShutdownLoadingScreenNui()
            -- Pas de fondu ici si un spawn est en cours : son propre thread
            -- gère DoScreenFadeIn et un double fondu laisserait l'écran noir.
            if not spawning then DoScreenFadeIn(400) end
            -- Demander au serveur de rejouer le spawn : libérer l'écran seul
            -- laisserait le joueur sans personnage. Pas de demande si un
            -- spawn est déjà en cours (il finira et posera hasSpawned).
            if not spawning then TriggerServerEvent('gf_core:ready') end
        end
    end)
end)

-- /pos : affiche tes coordonnées pour les copier dans un config.lua
RegisterCommand('pos', function()
    local p = GetEntityCoords(PlayerPedId())
    local text = ('vector3(%.1f, %.1f, %.1f)  heading %.0f'):format(p.x, p.y, p.z, GetEntityHeading(PlayerPedId()))
    TriggerEvent('gf_ui:notify', { title = 'Position', text = text, duration = 10000 })
    print(text)
end, false)

-- Arrêt de la ressource pendant un spawn : libérer l'écran, sinon le joueur
-- reste sur le fond noir/chargement alors que gf_core ne répond plus.
AddEventHandler('onResourceStop', function(resource)
    if resource ~= GetCurrentResourceName() then return end
    ShutdownLoadingScreen()
    ShutdownLoadingScreenNui()
    DoScreenFadeIn(400)
end)
