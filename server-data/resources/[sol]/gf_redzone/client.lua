-- =============================================================================
--  gf_redzone - CLIENT : zone sur la carte, points véhicule (touche E), sortie (touche F),
--  tir bloqué en dehors de la zone, joueurs intouchables là où le serveur
--  refuse les dégâts (regles.lua), soin au kill.
-- =============================================================================

local map = nil       -- { name, center{x,y,z}, radius, spawns{} }
local centre, garages
local blips = {}
local myVehicle = nil -- véhicule donné au départ

local function removeBlips()
    for _, b in ipairs(blips) do RemoveBlip(b) end
    blips = {}
end

local function createBlips()
    removeBlips()
    if not map then return end
    local c = map.center

    local area = AddBlipForRadius(c.x, c.y, c.z, map.radius)
    SetBlipColour(area, 1)
    SetBlipAlpha(area, 130)
    blips[#blips + 1] = area

    local pin = AddBlipForCoord(c.x, c.y, c.z)
    SetBlipSprite(pin, 310)
    SetBlipColour(pin, 1)
    SetBlipRoute(pin, true)
    SetBlipRouteColour(pin, 1)
    BeginTextCommandSetBlipName('STRING')
    AddTextComponentSubstringPlayerName('Redzone : ' .. map.name)
    EndTextCommandSetBlipName(pin)
    blips[#blips + 1] = pin

    for _, g in ipairs(map.garages or {}) do
        local b = AddBlipForCoord(g.x, g.y, g.z)
        SetBlipSprite(b, 225)  -- voiture
        SetBlipColour(b, 3)
        SetBlipScale(b, 0.7)
        SetBlipAsShortRange(b, true)
        BeginTextCommandSetBlipName('STRING')
        AddTextComponentSubstringPlayerName('Point véhicule')
        EndTextCommandSetBlipName(b)
        blips[#blips + 1] = b
    end
end

local GARAGE_RADIUS = 2.5      -- distance pour pouvoir prendre la voiture
local lastVehicleRequest = 0

-- Point véhicule : prend la voiture (touche E)
local function takeVehicle(g)
    local now = GetGameTimer()
    if now - lastVehicleRequest < 2000 then return end
    lastVehicleRequest = now
    CreateThread(function()
        local veh = exports.gf_core:GiveModeVehicle(map.vehicle or Config.Vehicle, g.x, g.y, g.z + 0.5, g.h or 0.0)
        if veh and veh ~= 0 then myVehicle = veh end
    end)
end

local intouchables = {} -- [joueur] = true : rendu intouchable sur ce jeu (règle de zone)
local mortTraitee = false -- mort courante déjà nettoyée (voiture et corps)
local CORPS_DELAI_MS = 1500 -- le tueur voit la chute avant que le corps disparaisse

local function clear()
    map, centre, garages = nil, nil, nil
    myVehicle = nil
    removeBlips()
    -- Hors redzone, les autres joueurs redeviennent touchables sur ce jeu.
    for joueur in pairs(intouchables) do
        local autre = GetPlayerPed(joueur)
        if autre ~= 0 then SetEntityCanBeDamaged(autre, true) end
    end
    intouchables = {}
    -- Le joueur local aussi : hors redzone, il redevient normalement touchable.
    local moi = PlayerPedId()
    if moi ~= 0 then SetEntityCanBeDamaged(moi, true) end
end

local function distToZone(pos)
    centre = centre or vector2(map.center.x, map.center.y)
    return #(vector2(pos.x, pos.y) - centre) - map.radius
end

--- Vitesse radiale (m/s) d'un ped : positive quand il s'éloigne du centre de
--- la zone. La position vue par un client retarde ; cette vitesse donne le
--- sens du déplacement (franchissement, regles.lua).
local function vitesseRadiale(ped, pos)
    local c = map.center
    local dx, dy = pos.x - c.x, pos.y - c.y
    local d = math.sqrt(dx * dx + dy * dy)
    if d < 1.0 then return 0.0 end -- au centre : direction indéfinie
    local vel = GetEntityVelocity(ped)
    return (vel.x * dx + vel.y * dy) / d
end

-- Au-delà du seuil d'une cible immobile, aucune vitesse ne permet de la toucher.
local limiteVictime = GFRedzoneRegles.franchissement(0)
local function touchable(ped, pos, distance)
    return distance <= limiteVictime and GFRedzoneRegles.victimeTouchable(distance, vitesseRadiale(ped, pos))
end

-- Hauteur des textes : au-dessus de la vie et du kevlar de gf_ui (bas de l'écran,
-- au centre, de 85 à 95 % de la hauteur), qu'ils recouvraient à 0.84 et 0.9.
local TEXTE_CONSIGNE_Y = 0.73 -- « Rejoins la REDZONE »
local TEXTE_ACTION_Y = 0.77   -- « Appuie sur E / F » (affichable en même temps)

local function drawText(text, y, r, g, b)
    SetTextFont(4)
    SetTextScale(0.55, 0.55)
    SetTextColour(r, g, b, 255)
    SetTextOutline()
    SetTextCentre(true)
    BeginTextCommandDisplayText('STRING')
    AddTextComponentSubstringPlayerName(text)
    EndTextCommandDisplayText(0.5, y)
end

RegisterNetEvent('gf_redzone:map', function(m)
    map = m
    centre, garages = nil, {}
    for i, g in ipairs(m.garages or {}) do garages[i] = vector3(g.x, g.y, g.z) end
    createBlips()
end)

RegisterNetEvent('gf_redzone:clear', clear)

RegisterNetEvent('gf_core:modeChanged', function(mode)
    if mode ~= 'redzone' then clear() end
end)

RegisterNetEvent('gf_redzone:heal', function()
    local ped = PlayerPedId()
    if IsEntityDead(ped) then return end
    SetEntityHealth(ped, GetEntityMaxHealth(ped))
    SetPedArmour(ped, 100)
end)

-- À chaque réapparition (à pied), l'ancien véhicule a été supprimé
AddEventHandler('gf_core:spawned', function()
    myVehicle = nil
    mortTraitee = false
end)

--- Casier du menu Échap (gf_menu) : ouvert seulement hors de la zone, à pied et
--- en vie, avec la même marge que le serveur (CanChangeWeapons).
exports('CasierAutorise', function()
    if not map then return false end
    local ped = PlayerPedId()
    if IsEntityDead(ped) or IsPedInAnyVehicle(ped, false) then return false end
    return distToZone(GetEntityCoords(ped)) > GFRedzoneRegles.MARGE_TIREUR_SERVEUR
end)

-- Mort en redzone : la voiture disparaît tout de suite, le corps peu après. Le corps
-- est gelé avant d'être masqué et rendu sans collision : sans gel, la coupure de
-- collision le laisse tomber au travers du sol. Invisible pour tous jusqu'à la
-- réapparition, où gf_core (setSpectator) le rend visible, collisionnable et dégelé.
local function nettoyerMort()
    mortTraitee = true
    myVehicle = nil
    if exports.gf_core:GetModeVehicle() then exports.gf_core:DeleteModeVehicle() end
    SetTimeout(CORPS_DELAI_MS, function()
        local moi = PlayerPedId()
        if map and IsEntityDead(moi) then
            FreezeEntityPosition(moi, true)
            SetEntityVisible(moi, false, false)
            SetEntityCollision(moi, false, false)
        end
    end)
end

-- Classement ouvert ou fermé (touche de gf_ui) : le serveur n'envoie toutes les
-- lignes que pendant ce temps. Hors redzone (map absente), rien à demander.
AddEventHandler('gf_ui:scoreboardOpen', function(ouvert)
    if map then TriggerServerEvent('gf_redzone:scoreboard', ouvert) end
end)

-- ---------------------------------------------------------------- Boucle
CreateThread(function()
    while true do
        if not map then
            Wait(500)
        else
            local ped = PlayerPedId()
            local pid = PlayerId()
            local pos = GetEntityCoords(ped)
            local maDist = distToZone(pos)
            local outside = maDist > 0.0
            local mort = IsEntityDead(ped)
            if not mortTraitee and mort then nettoyerMort() end

            -- Cercle rouge au sol
            local c = map.center
            DrawMarker(1, c.x, c.y, c.z - 25.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0,
                map.radius * 2.0, map.radius * 2.0, 70.0, 255, 40, 40, 50,
                false, false, 2, false, nil, nil, false)

            -- Points véhicule (marqueur bleu au sol + icône voiture)
            local enVoiture = IsPedInAnyVehicle(ped, false)
            if not enVoiture and not mort then
                for i, point in ipairs(garages) do
                    local d = #(pos - point)
                    if d < 60.0 then
                        local g = map.garages[i]
                        DrawMarker(1, g.x, g.y, g.z - 1.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0,
                            GARAGE_RADIUS * 2.0, GARAGE_RADIUS * 2.0, 0.8, 70, 150, 255, 120,
                            false, false, 2, false, nil, nil, false)
                        DrawMarker(36, g.x, g.y, g.z + 1.2, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0,
                            1.2, 1.2, 1.2, 70, 150, 255, 220, true, true, 2, false, nil, nil, false)
                        if d <= GARAGE_RADIUS + 0.5 then
                            drawText('Appuie sur ~b~E~w~ pour prendre ton véhicule', TEXTE_ACTION_Y, 255, 255, 255)
                            if IsControlJustPressed(0, 38) then takeVehicle(g) end
                        end
                    end
                end
            end

            -- Véhicule : F = sortir, la voiture disparaît
            if myVehicle then
                if not DoesEntityExist(myVehicle) then
                    myVehicle = nil
                elseif IsPedInVehicle(ped, myVehicle, false) then
                    DisableControlAction(0, 75, true)   -- sortie normale du véhicule
                    if IsDisabledControlJustPressed(0, 75) then
                        local vpos = GetEntityCoords(myVehicle)
                        local speed = GetEntitySpeed(myVehicle)
                        local vel = GetEntityVelocity(myVehicle)
                        myVehicle = nil
                        SetEntityCoords(ped, vpos.x, vpos.y, vpos.z + 0.3, false, false, false, false)
                        exports.gf_core:DeleteModeVehicle()
                        enVoiture = IsPedInAnyVehicle(ped, false)
                        -- on garde un peu d'élan pour que ce soit fluide
                        if speed > 3.0 then SetEntityVelocity(ped, vel.x * 0.3, vel.y * 0.3, 0.0) end
                    else
                        -- Toujours affiché, dans la zone aussi : le joueur doit savoir
                        -- comment descendre (la sortie normale du véhicule est bloquée).
                        drawText('Appuie sur ~r~F~w~ pour sortir du véhicule', TEXTE_ACTION_Y, 255, 255, 255)
                    end
                elseif not mort then
                    -- le joueur est sorti autrement (accident...) : on retire la voiture
                    myVehicle = nil
                    exports.gf_core:DeleteModeVehicle()
                end
            end

            -- Anti-écrasement : gf_core (ecrasement.lua), commun à l'attaque.

            -- Dégâts : chaque joueur que le serveur refuserait de toucher est
            -- rendu intouchable sur CE jeu (regles.lua, même règle que
            -- allowDamage, plus stricte d'un mètre au bord). Sans cela, le jeu
            -- du tireur jouait la mort, que le serveur annulait ensuite : le
            -- tireur voyait un corps, la victime restait vivante.
            local tirPossible = GFRedzoneRegles.tireurDansZone(maDist, GFRedzoneRegles.MARGE_TIREUR_CLIENT)
                and GetVehiclePedIsIn(ped, false) == 0
            for _, joueur in ipairs(GetActivePlayers()) do
                local autre = joueur ~= pid and GetPlayerPed(joueur)
                if autre and autre ~= 0 then
                    local ok = false
                    if tirPossible then
                        local ap = GetEntityCoords(autre)
                        ok = touchable(autre, ap, distToZone(ap))
                    end
                    SetEntityCanBeDamaged(autre, ok)
                    intouchables[joueur] = not ok or nil
                end
            end
            -- Le joueur local aussi : hors de la zone, il ne prend plus de
            -- dégâts, même d'un tireur dont la position serveur retarde ou
            -- d'un tir parti avant la ligne.
            if not mort then
                SetEntityCanBeDamaged(ped, touchable(ped, pos, maDist))
            end

            -- Pas de tir depuis un véhicule, ni en dehors de la zone
            if enVoiture then
                DisableControlAction(0, 69, true)  -- tir en véhicule
                DisableControlAction(0, 70, true)
                DisableControlAction(0, 92, true)
                DisableControlAction(0, 114, true)
                DisableControlAction(0, 68, true)  -- viser en véhicule
            end
            if outside then
                DisablePlayerFiring(pid, true)
                DisableControlAction(0, 24, true)
                DisableControlAction(0, 25, true)  -- viser
                DisableControlAction(0, 140, true)
                DisableControlAction(0, 141, true)
                DisableControlAction(0, 142, true)
                DisableControlAction(0, 257, true)
                if not enVoiture and not mort then
                    drawText('Rejoins la ~r~REDZONE~w~ pour combattre', TEXTE_CONSIGNE_Y, 255, 255, 255)
                end
            end
            Wait(0)
        end
    end
end)
