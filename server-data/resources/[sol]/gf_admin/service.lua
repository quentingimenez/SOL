-- Le mode est partagé avec les invités, jamais les permissions.
Service = {}
local core = exports.gf_core
local equipe, invites, demandes = {}, {}, {}
SetRoutingBucketPopulationEnabled(900001, false)

function Service.actif(id)
    return equipe[id] == true and core:GetMode(id) == 'staff'
        and GetPlayerRoutingBucket(id) == 900001
end

function Service.invite(id) return invites[id] ~= nil end

local function liberer(id)
    equipe[id], invites[id] = nil, nil
    local retours = {}
    for joueur, responsable in pairs(invites) do
        if responsable == id then retours[#retours + 1] = joueur end
    end
    for _, joueur in ipairs(retours) do
        invites[joueur] = nil
        if core:GetMode(joueur) == 'staff' then core:SetMode(joueur, 'lobby') end
    end
end

local function entrer(id, responsable)
    if core:GetMode(id) ~= 'lobby' or exports.gf_lobby:EnRecherche(id) then return false end
    if not core:SetMode(id, 'staff') then return false end
    if responsable then invites[id] = responsable else equipe[id] = true end
    if not responsable then TriggerClientEvent('gf_admin:enService', id) end
    local angle = (id % 24) * math.pi / 12
    local rayon = responsable and 4 or 7
    TriggerEvent('gf:teleported', id)
    core:Spawn(id, {
        x = rayon * math.cos(angle), y = -14 + rayon * math.sin(angle), z = 1551.1,
        heading = 0.0, protected = true, freeze = true, plateformeStaff = true,
    })
    return true
end

function Service.convoquer(id, cible)
    return Service.actif(id) and id ~= cible and core:Peut(id, 'bring', cible)
        and entrer(cible, id)
end

RegisterNetEvent('gf_admin:service', function(entrerEnService)
    local id = tonumber(source)
    if not id or id < 1 or not GetPlayerName(id) then return end
    if entrerEnService == false then
        if core:GetMode(id) == 'staff' then
            liberer(id)
            core:SetMode(id, 'lobby')
        end
        return
    end
    local now = GetGameTimer()
    if entrerEnService ~= true or (demandes[id] and now - demandes[id] < 1000) then return end
    demandes[id] = now
    if not core:Peut(id, 'panneau') then return end
    if not entrer(id) then core:Notify(id, 'Reviens à l’accueil et quitte la file pour prendre ton service.') end
end)

AddEventHandler('gf_admin:roleRetire', function(id)
    if equipe[id] and core:GetMode(id) == 'staff' then
        liberer(id)
        core:SetMode(id, 'lobby')
    end
end)

AddEventHandler('gf:modeLeft', function(id, mode)
    if mode == 'staff' then liberer(id) end
end)
AddEventHandler('playerDropped', function()
    local id = tonumber(source)
    demandes[id] = nil
    liberer(id)
end)
AddEventHandler('onResourceStop', function(nom)
    if nom ~= GetCurrentResourceName() then return end
    for _, id in ipairs(GetPlayers()) do
        if core:GetMode(tonumber(id)) == 'staff' then core:SetMode(tonumber(id), 'lobby') end
    end
end)
