-- Carte native temporaire, sans modifier la position du joueur ni son itinéraire.
local ouverte, reperes = false, {}
local ressource = GetCurrentResourceName()

local function fermer()
    if not ouverte then return end
    ouverte = false
    for _, b in ipairs(reperes) do
        if DoesBlipExist(b) then RemoveBlip(b) end
    end
    reperes = {}
    if IsPauseMenuActive() then SetFrontendActive(false) end
    TriggerEvent('gf_menu:carteNative', false)
    exports.gf_ui:PopLayer(ressource)
end

local function rouge(b)
    if b == 0 then return end
    reperes[#reperes + 1] = b
    SetBlipColour(b, 1)
    SetBlipDisplay(b, 3)
    SetBlipAlpha(b, 161)
end

local function crane(c, nom)
    local b = AddBlipForCoord(c.x, c.y, c.z)
    rouge(b)
    if b == 0 then return end
    SetBlipSprite(b, 84)
    SetBlipAlpha(b, 255)
    SetBlipScale(b, 0.78)
    BeginTextCommandSetBlipName('STRING')
    AddTextComponentSubstringPlayerName(nom)
    EndTextCommandSetBlipName(b)
end

-- Remplissage par bandes horizontales, y compris pour les polygones concaves.
local function tracer(points, lignes, nom)
    if #points < 3 then return end
    local bas, haut, z = math.huge, -math.huge, points[1].z
    for _, p in ipairs(points) do bas, haut = math.min(bas, p.y), math.max(haut, p.y) end
    local pas = (haut - bas) / lignes
    local centre, meilleur = nil, -math.huge
    for i = 1, lignes do
        local y = bas + (i - 0.5) * pas
        local xs, a = {}, points[#points]
        for _, b in ipairs(points) do
            if (a.y > y) ~= (b.y > y) then
                xs[#xs + 1] = a.x + (y - a.y) * (b.x - a.x) / (b.y - a.y)
            end
            a = b
        end
        table.sort(xs)
        for k = 2, #xs, 2 do
            local x, w = (xs[k] + xs[k-1]) / 2, xs[k] - xs[k-1]
            local score = w - math.abs(y - (bas + haut) / 2)
            if score > meilleur then centre, meilleur = {x=x, y=y, z=z}, score end
            local b = AddBlipForArea(x, y, z, w, pas + 0.03)
            rouge(b)
            if b ~= 0 then SetBlipRotation(b, 0) end
        end
    end
    if centre then crane(centre, nom) end
end

RegisterNetEvent('gf_maps:atlas', function(maps)
    if ouverte or IsPauseMenuActive() then return end
    ouverte = true
    exports.gf_ui:PushLayer(ressource)
    TriggerEvent('gf_menu:carteNative', true)
    if type(maps.redzone) ~= 'table' or type(maps.attack) ~= 'table' then fermer() return end
    for _, m in ipairs(maps.redzone) do
        local c = m.center
        rouge(AddBlipForRadius(c.x, c.y, c.z, m.radius + 0.0))
        crane(c, 'Redzone · ' .. m.name)
    end
    local lignes = math.min(96, math.max(1, math.floor(300 / math.max(1, #maps.attack))))
    for _, m in ipairs(maps.attack) do tracer(m.points, lignes, 'Attaque · ' .. m.name) end
    Wait(0)
    ActivateFrontendMenu(joaat('FE_MENU_VERSION_MP_PAUSE'), false, -1)
    local limite = GetGameTimer() + 3000
    repeat Wait(0) until IsPauseMenuActive() or GetGameTimer() > limite
    if IsPauseMenuActive() then
        while not IsFrontendReadyForControl() and GetGameTimer() < limite do Wait(0) end
        if IsPauseMenuActive() then PauseMenuceptionGoDeeper(0) end
        while IsPauseMenuActive() do Wait(100) end
    end
    fermer()
end)

AddEventHandler('onClientResourceStop', function(res)
    if res == ressource then fermer() end
end)
