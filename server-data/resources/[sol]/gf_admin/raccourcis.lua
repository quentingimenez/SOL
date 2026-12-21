local service, vol, noms = false, false, false
local origine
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
    local ped = PlayerPedId()
    SetEntityCoordsNoOffset(ped, origine.x, origine.y, origine.z, false, false, false)
    SetEntityCollision(ped, true, true)
    FreezeEntityPosition(ped, false)
    origine = nil
end

local function basculer(action)
    if not service or not TerrassePrete then return end
    if action == 'vol' then
        if vol then atterrir() else
            local ped = PlayerPedId()
            if IsPedInAnyVehicle(ped, false) or IsEntityPositionFrozen(ped) then return end
            origine = GetEntityCoords(ped)
            FreezeEntityPosition(ped, true)
            SetEntityCollision(ped, false, false)
            vol = true
        end
    elseif action == 'noms' then
        noms = not noms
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
    local function axe(i,j)
        return (IsControlPressed(0,i) and 1 or 0) - (IsControlPressed(0,j) and 1 or 0)
    end
    local vitesse = IsControlPressed(0,21) and 20 or 7
    local direction = avant*axe(32,33) + droite*axe(35,34) + vector3(0,0,axe(22,36))
    local p = pos + direction * (math.min(GetFrameTime(),0.05)*vitesse/math.max(1,#direction))
    if p.x*p.x + p.y*p.y < 55*55 then
        SetEntityCoordsNoOffset(ped,p.x,p.y,math.max(1550.7, math.min(1585.0,p.z)),false,false,false)
    end
end

local function afficherNoms()
    local moi = GetEntityCoords(PlayerPedId())
    for _, joueur in ipairs(GetActivePlayers()) do
        if joueur ~= PlayerId() then
            local p = GetEntityCoords(GetPlayerPed(joueur))
            if #(moi-p) < 85 then
                local visible,x,y = GetScreenCoordFromWorldCoord(p.x,p.y,p.z+1.15)
                if visible then
                    SetTextScale(0.0,0.32)
                    SetTextCentre(true)
                    SetTextOutline()
                    BeginTextCommandDisplayText('STRING')
                    AddTextComponentSubstringPlayerName((GetPlayerName(joueur) or ''):gsub('~',''))
                    EndTextCommandDisplayText(x,y)
                end
            end
        end
    end
end

RegisterNetEvent('gf_admin:enService', function()
    if source ~= 65535 then return end
    service = true
end)
local function quitter()
    service, noms = false, false
    atterrir()
end
RegisterNetEvent('gf_core:modeChanged', quitter)
RegisterNetEvent('gf_admin:spectateStart', function() atterrir() noms = false end)
AddEventHandler('onResourceStop', function(nom)
    if nom == GetCurrentResourceName() then quitter() end
end)
CreateThread(function()
    while true do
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
