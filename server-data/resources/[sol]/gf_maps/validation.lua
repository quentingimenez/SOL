-- Un polygone simple se ferme une seule fois, entre le dernier sommet
-- et le premier. Le chrono de l'Attaque travaille dans ce même plan XY.
GfMapsValidation = {}
local EPS = 1e-8

local function liste(t, max)
    if type(t) ~= 'table' or (max and #t > max) then return false end
    local n = 0
    for i in pairs(t) do
        if math.type(i) ~= 'integer' or i < 1 or i > #t then return false end
        n = n + 1
    end
    return n == #t
end

local function orientation(a,b,c)
    local aire = (b.x-a.x)*(c.y-a.y) - (b.y-a.y)*(c.x-a.x)
    if math.abs(aire) <= EPS then return 0 end
    return aire < 0 and -1 or 1
end

local function coupe(a,b,c,d)
    if math.max(a.x,b.x) < math.min(c.x,d.x) or math.max(c.x,d.x) < math.min(a.x,b.x)
        or math.max(a.y,b.y) < math.min(c.y,d.y) or math.max(c.y,d.y) < math.min(a.y,b.y) then return false end
    return orientation(a,b,c)*orientation(a,b,d) <= 0 and orientation(c,d,a)*orientation(c,d,b) <= 0
end

local function contour(points)
    local n, doubleAire = #points, 0
    for i,a in ipairs(points) do
        local b,c = points[i%n+1],points[(i+1)%n+1]
        if a.x == b.x and a.y == b.y then return false end
        if orientation(a,b,c) == 0 and (b.x-a.x)*(c.x-b.x)+(b.y-a.y)*(c.y-b.y) < 0 then return false end
        for j=i+2,n do
            if (i ~= 1 or j ~= n) and coupe(a,b,points[j],points[j%n+1]) then return false end
        end
        doubleAire = doubleAire + (a.x-points[1].x)*(b.y-points[1].y) - (b.x-points[1].x)*(a.y-points[1].y)
    end
    return math.abs(doubleAire) > EPS
end

local function num(v, min, max)
    v = tonumber(v)
    if not v or v ~= v or v == math.huge or v == -math.huge then return nil end
    if v < min then v = min end
    if v > max then v = max end
    return v + 0.0
end

local function point(p, withHeading)
    if type(p) ~= 'table' then return nil end
    local x, y, z = num(p.x, -10000, 10000), num(p.y, -10000, 10000), num(p.z, -200, 2500)
    if not (x and y and z) then return nil end
    local r = { x = x, y = y, z = z }
    if withHeading then r.h = num(p.h, 0, 360) or 0.0 end
    return r
end

local function cleanName(s)
    if type(s) ~= 'string' or not utf8.len(s) then return end
    s = s:gsub('[%c<>]', ''):gsub('^%s+', ''):gsub('%s+$', '')
    local fin = utf8.offset(s, 41)
    if fin then s = s:sub(1, fin - 1) end
    return s ~= '' and s or nil
end

function GfMapsValidation.carte(kind, m, historique)
    if type(m) ~= 'table' then return nil, 'Données invalides' end
    local name = cleanName(m.name)
    if not name then return nil, 'Donne un nom à la map' end

    if kind == 'redzone' then
        local center = point(m.center)
        if not center then return nil, 'Place le centre de la zone' end
        local radius = num(m.radius, 15, 500)
        if not radius then return nil, 'Rayon invalide' end
        -- Les anciennes Redzones utilisent les apparitions comme garages.
        local vehicules = m.garages
        if historique and (vehicules == nil or (type(vehicules) == 'table' and not next(vehicules))) then
            vehicules = m.spawns
        end
        if not liste(m.spawns,16) or #m.spawns == 0 then return nil, 'Ajoute de 1 à 16 apparitions' end
        if not liste(vehicules,16) or #vehicules == 0 then return nil, 'Ajoute de 1 à 16 points véhicule' end
        local spawns, garages = {}, {}
        for i,s in ipairs(m.spawns) do
            spawns[i] = point(s, true)
            if not spawns[i] then return nil, 'Apparition invalide' end
        end
        for i,s in ipairs(vehicules) do
            garages[i] = point(s, true)
            if not garages[i] then return nil, 'Point véhicule invalide' end
        end
        return { name = name, center = center, radius = radius, spawns = spawns, garages = garages }

    elseif kind == 'attack' then
        if not liste(m.points,64) or #m.points < 3 then return nil, 'La zone doit avoir de 3 à 64 points' end
        local points = {}
        for i,s in ipairs(m.points) do
            points[i] = point(s)
            if not points[i] then return nil, 'Point du contour invalide' end
        end
        if not contour(points) then
            return nil, 'Trace une zone avec une surface, sans croisement ni point répété.'
        end
        local att, def = point(m.attackSpawn, true), point(m.defenseSpawn, true)
        if not att then return nil, 'Place le départ des attaquants' end
        if not def then return nil, 'Place le départ des défenseurs' end
        return { name = name, points = points, attackSpawn = att, defenseSpawn = def }
    end
    return nil, 'Type de map inconnu'
end

-- Normaliser la copie décodée, jamais le fichier d'origine. Les modes et
-- l'éditeur doivent recevoir exactement les coordonnées numériques validées.
function GfMapsValidation.catalogue(data)
    local ids = {}
    for kind in pairs(data) do
        if kind ~= 'attack' and kind ~= 'redzone' then return false end
    end
    for _,kind in ipairs({'redzone','attack'}) do
        if not liste(data[kind]) then return false end
        for i,m in ipairs(data[kind]) do
            local carte = GfMapsValidation.carte(kind,m,true)
            if not carte or type(m.id) ~= 'string'
                or not m.id:match('^[%w_]+$') or ids[m.id]
                or (m.enabled ~= nil and type(m.enabled) ~= 'boolean') then return false end
            ids[m.id] = true
            carte.id, carte.enabled = m.id, m.enabled
            data[kind][i] = carte
        end
    end
    return true
end
