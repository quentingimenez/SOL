-- Le mode est partagé avec les invités, jamais les permissions.
Service = {}
local core = exports.gf_core
local V = GfVisites
SetRoutingBucketPopulationEnabled(900001, false)

function Service.actif(id)
    local v = V.contact(id)
    return v ~= nil and v.service ~= nil and v.presente() and core:GetMode(id) == v.service
        and (v.service ~= 'staff' or GetPlayerRoutingBucket(id) == 900001)
end

function Service.invite(id)
    local v = V.contact(id)
    return v ~= nil and v.responsable ~= nil and v.presente()
end

local function liberer(v)
    if not v then return end
    v.service, v.permanence, v.quitterService = nil, nil, nil
    if v.responsable then
        local groupe = v.responsable.invites
        if groupe and groupe[v.compte] == v then groupe[v.compte] = nil end
        v.responsable, v.invitation = nil, nil
    end
    local invites = v.invites
    v.invites = nil
    for _, invite in pairs(invites or {}) do
        if invite.responsable == v then
            invite.responsable, invite.invitation, invite.quitterService = nil, nil, nil
            if invite.presente() and core:GetMode(invite.route) == 'staff' then
                core:SetMode(invite.route, 'lobby')
            end
        end
    end
end

local function entrer(v, responsable, permanence)
    local id = v.route
    local mode = core:GetMode(id)
    if not mode or mode == 'staff' or not v.presente() then return false end
    if not responsable and mode ~= 'lobby' then
        -- En partie, le staff reste sur place et ne déplace personne.
        v.service, v.permanence = mode, {}
        TriggerClientEvent('gf_admin:enService', id, true, true)
        return true
    end
    if responsable and (mode ~= 'lobby' or exports.gf_lobby:EnRecherche(id)
        or responsable.permanence ~= permanence
        or not responsable.presente() or not Service.actif(responsable.route)) then return false end
    if not v.presente() or not core:SetMode(id, 'staff') or not v.presente() then return false end
    if responsable then
        if responsable.permanence ~= permanence or not responsable.presente() or not Service.actif(responsable.route) then
            if core:GetMode(id) == 'staff' then core:SetMode(id, 'lobby') end
            return false
        end
        v.responsable, v.invitation = responsable, {}
        responsable.invites = responsable.invites or {}
        responsable.invites[v.compte] = v
    else
        v.service, v.permanence = 'staff', {}
        TriggerClientEvent('gf_admin:enService', id)
    end
    v.quitterService = function() liberer(v) end
    local angle = (v.uid % 24) * math.pi / 12
    local rayon = responsable and 4 or 7
    TriggerEvent('gf:teleported', id)
    core:Spawn(id, {
        x = rayon * math.cos(angle), y = -14 + rayon * math.sin(angle), z = 1551.1,
        heading = 0.0, protected = true, freeze = true, plateformeStaff = true,
    })
    return true
end

function Service.convoquer(id, cible)
    local agent = V.contact(id)
    if id == cible or not Service.actif(id) or agent.service ~= 'staff' then return false end
    local permanence = agent.permanence
    local invite = V.lire(cible)
    return invite ~= nil and core:Peut(id, 'bring', cible) and invite.presente()
        and agent.presente() and agent.permanence == permanence and Service.actif(id) and entrer(invite, agent, permanence)
end

local function sortir(v)
    v.demandeService = nil
    local id = v.route
    local mode = core:GetMode(id)
    if mode ~= 'staff' and not v.service then return end
    liberer(v)
    -- Le retour des invités peut attendre. Une nouvelle permanence ou
    -- une partie commencée entre-temps doit garder son propre monde.
    if not v.presente() or v.service or core:GetMode(id) ~= mode then return end
    if mode == 'staff' then core:SetMode(id, 'lobby')
    else TriggerClientEvent('gf_admin:enService', id, false) end
end

RegisterNetEvent('gf_admin:service', function(entrerEnService)
    local id = tonumber(source)
    local v = V.commencer(id)
    if not v or not GetPlayerName(id) then return end
    if entrerEnService == false then return sortir(v) end
    local now = GetGameTimer()
    if entrerEnService ~= true or (v.derniereDemande and now - v.derniereDemande < 1000) then return end
    local demande = {}
    v.derniereDemande, v.demandeService = now, demande
    local autorise = core:Peut(id, 'panneau')
    if v.demandeService ~= demande then return end
    v.demandeService = nil
    if not autorise or not v.presente() then return end
    if not entrer(v) and v.presente() then core:Notify(id, 'Prise de service indisponible pour le moment.') end
end)

AddEventHandler('gf_admin:roleRetire', function(id)
    local v = V.contact(id)
    if v and v.presente() and (v.service or v.demandeService) then sortir(v) end
end)
AddEventHandler('gf:modeLeft', function(id, mode)
    local v = V.contact(id)
    if not v then return end
    v.demandeService = nil
    if mode == 'staff' or v.service then liberer(v) end
end)
function Service.reouvrir(v, avant)
    local id = v.route
    if avant and avant ~= v then liberer(avant) end
    if not v.presente() or v.service then return end
    v.derniereDemande = nil
    if core:GetMode(id) == 'staff' then sortir(v)
    else TriggerClientEvent('gf_admin:enService', id, false) end
end

AddEventHandler('onResourceStop', function(nom)
    if nom ~= GetCurrentResourceName() then return end
    for _, id in ipairs(GetPlayers()) do
        local v = V.lire(tonumber(id))
        if v and core:GetMode(v.route) == 'staff' then core:SetMode(v.route, 'lobby') end
    end
end)
