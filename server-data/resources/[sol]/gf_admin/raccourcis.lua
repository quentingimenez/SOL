local service, vol, noms = false, false, false
local origine, pilote, opacite
local vitesses, cran = { 4, 12, 25, 45, 70 }, 3
local identites, prochain = {}, 0
RegisterNetEvent('gf_admin:identites', function(ids)
    if tonumber(source) == 65535 and noms then identites = ids end
end)
local touches = {}
local actions = { vol = true, noms = true, sortie = true }
local function valide(k)
    return type(k) == 'number' and k % 1 == 0 and
        (k == 0 or (k >= 65 and k <= 90) or (k >= 48 and k <= 57)
        or (k >= 112 and k <= 123 and k ~= 121 and k ~= 119))
end
for action in pairs(actions) do
    local k = GetResourceKvpInt('staff_' .. action)
    touches[action] = valide(k) and k or 0
end

local function etat()
    SendNUIMessage({ type = 'raccourcis', touches = touches, vol = vol, noms = noms })
end

local function atterrir()
    if not vol then return end
    vol = false
    local ped = pilote
    if not DoesEntityExist(ped) then return end
    if ped == PlayerPedId() and TerrassePrete then
        local p = GetEntityCoords(ped)
        local ok, z = GetGroundZFor_3dCoord(p.x, p.y, 1553.0, false)
        if ok and math.abs(z - 1550) < 0.2 and p.x*p.x+p.y*p.y < 35*35 then
            SetEntityCoordsNoOffset(ped,p.x,p.y,z+1.05,false,false,false)
        else
            SetEntityCoordsNoOffset(ped,origine.x,origine.y,origine.z,false,false,false)
        end
    end
    SetEntityAlpha(ped, opacite, false)
    SetEntityCollision(ped, true, true)
    FreezeEntityPosition(ped, false)
    origine = nil
end

local function basculer(action)
    if not service or not TerrassePrete then return end
    if action == 'vol' then
        if vol then atterrir() else
            local ped = PlayerPedId()
            if IsPedInAnyVehicle(ped, false) or IsEntityDead(ped) then return end
            pilote, opacite = ped, GetEntityAlpha(ped)
            SetEntityAlpha(ped, 153, false)
            origine = GetEntityCoords(ped)
            FreezeEntityPosition(ped, true)
            SetEntityCollision(ped, false, false)
            vol = true
            TriggerEvent('gf_admin:repriseVol')
        end
    elseif action == 'noms' then
        noms = not noms
        identites, prochain = {}, 0
    elseif action == 'sortie' then
        TriggerEvent('gf_admin:sortieRapide')
    end
    etat()
end

RegisterNUICallback('raccourcis', function(d, cb)
    if service and TerrassePrete and type(d) == 'table' then
        if actions[d.action] and valide(d.touche) then
            for autre, k in pairs(touches) do
                if autre ~= d.action and k == d.touche and k ~= 0 then cb({ ok = false }) return end
            end
            touches[d.action] = d.touche
            SetResourceKvpInt('staff_' .. d.action, d.touche)
        elseif actions[d.action] and d.touche == nil then
            basculer(d.action)
        end
        etat()
    end
    cb({ ok = true })
end)

local function mouvement()
    local ped = PlayerPedId()
    local pos = GetEntityCoords(ped)
    local cam = GetGameplayCamRot(2)
    local a, b = math.rad(cam.z), math.rad(cam.x)
    local avant = vector3(-math.sin(a)*math.cos(b), math.cos(a)*math.cos(b), math.sin(b))
    local droite = vector3(math.cos(a), math.sin(a), 0.0)
    for _, key in ipairs({21,22,24,25,32,33,34,35,36,37,14,15}) do DisableControlAction(0,key,true) end
    local function axe(i,j)
        return (IsDisabledControlPressed(0,i) and 1 or 0) - (IsDisabledControlPressed(0,j) and 1 or 0)
    end
    if IsDisabledControlJustPressed(0,15) then cran = math.min(#vitesses,cran+1) end
    if IsDisabledControlJustPressed(0,14) then cran = math.max(1,cran-1) end
    local vitesse = vitesses[cran] * (IsDisabledControlPressed(0,21) and 3 or 1)
    local direction = avant*axe(32,33) + droite*axe(35,34) + vector3(0,0,axe(22,36))
    local p = pos + direction * (math.min(GetFrameTime(),0.1)*vitesse/math.max(1,#direction))
    local facteur = math.max(1, math.sqrt(p.x*p.x+p.y*p.y)/120)
    SetEntityHeading(ped, cam.z)
    SetEntityCoordsNoOffset(ped,p.x/facteur,p.y/facteur,math.max(1550.7, math.min(1650.0,p.z)),true,true,false)
end

local function etiquette(joueur)
    local ped = GetPlayerPed(joueur)
    if not DoesEntityExist(ped) then return end
    local p = GetPedBoneCoords(ped,31086,0.0,0.0,0.0)
    local visible,x,y = GetScreenCoordFromWorldCoord(p.x,p.y,p.z+0.36)
    if not visible then return end
    local uid = identites[tostring(GetPlayerServerId(joueur))] or '…'
    local nom = (GetPlayerName(joueur) or ''):gsub('[~%c]', '')
    local max = math.max(1,GetEntityMaxHealth(ped)-100)
    local pv = math.max(0,math.min(100,math.floor((GetEntityHealth(ped)-100)*100/max+0.5)))
    SetTextScale(0.0,0.32)
    SetTextCentre(true)
    SetTextOutline()
    BeginTextCommandDisplayText('STRING')
    AddTextComponentSubstringPlayerName(('#%s  %s  ·  %d PV'):format(uid,nom,pv))
    EndTextCommandDisplayText(x,y)
end

local function afficherNoms()
    if GetGameTimer() >= prochain then
        prochain = GetGameTimer()+2000
        TriggerServerEvent('gf_admin:demandeIdentites')
    end
    local moi = PlayerId()
    etiquette(moi)
    for _, joueur in ipairs(GetActivePlayers()) do
        if joueur ~= moi then etiquette(joueur) end
    end
end

RegisterNetEvent('gf_admin:enService', function()
    if tonumber(source) ~= 65535 then return end
    service = true
end)
local function quitter()
    service, noms = false, false
    atterrir()
    etat()
end
RegisterNetEvent('gf_core:modeChanged', quitter)
AddEventHandler('gf_admin:avantSpectate', function() atterrir() noms = false etat() end)
AddEventHandler('onResourceStop', function(nom)
    if nom == GetCurrentResourceName() then quitter() end
end)
CreateThread(function()
    while true do
        if vol and (not TerrassePrete or pilote ~= PlayerPedId() or IsEntityDead(pilote)) then
            atterrir()
            etat()
        end
        if service and TerrassePrete then
            if not IsNuiFocused() and not IsPauseMenuActive() and not NetworkIsInSpectatorMode() then
                for action,k in pairs(touches) do
                    if k ~= 0 and IsRawKeyPressed(k) then basculer(action) end
                end
                if vol then mouvement() end
            end
            if noms then afficherNoms() end
            Wait(0)
        else
            Wait(250)
        end
    end
end)
