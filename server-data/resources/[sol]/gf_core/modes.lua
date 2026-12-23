-- =============================================================================
--  gf_core - REGISTRE DES MODES (module pur, aucune native FiveM, aucune horloge)
--
--  Les ressources de mode s'enregistrent auprès de gf_core via l'export
--  RegisterMode. gf_core n'a ainsi jamais à nommer gf_attack ni gf_redzone.
--  Un nom déjà enregistré est remplacé : le redémarrage d'une ressource de mode
--  réenregistre son contrat sans laisser l'ancienne définition.
-- =============================================================================

local GfModes = {}

local function estNombreEntier(value)
    return type(value) == 'number' and value >= 1 and value == math.floor(value)
        and value ~= math.huge and value ~= -math.huge and value == value
end

local function validateLoadout(loadout)
    if type(loadout) ~= 'table' then return false end
    if type(loadout.armour) ~= 'number' or loadout.armour ~= loadout.armour
        or loadout.armour == math.huge or loadout.armour == -math.huge then return false end
    if type(loadout.weapons) ~= 'table' or #loadout.weapons == 0 then return false end
    for _, weapon in ipairs(loadout.weapons) do
        if type(weapon) ~= 'table' or type(weapon[1]) ~= 'string' or weapon[1] == ''
            or not estNombreEntier(weapon[2]) then return false end
    end
    return true
end

function GfModes.new()
    return { defs = {}, owners = {} }
end

function GfModes.register(registry, name, def, owner)
    if type(registry) ~= 'table' then return false, 'registre invalide' end
    if type(name) ~= 'string' or not name:match('^[%a][%w_]*$') then
        return false, 'nom de mode invalide'
    end
    if type(def) ~= 'table' then return false, 'définition invalide' end
    if type(def.label) ~= 'string' or def.label == '' then return false, 'label invalide' end
    if not estNombreEntier(def.bucket) then return false, 'bucket invalide' end
    -- Une fonction ne traverse pas la frontière entre ressources : le contrat
    -- nomme l'export à appeler chez le propriétaire du mode.
    if def.canJoinExport ~= nil and (type(def.canJoinExport) ~= 'string'
        or not def.canJoinExport:match('^[%a_][%w_]*$')) then
        return false, 'canJoinExport invalide'
    end
    if def.allowDamageExport ~= nil and (type(def.allowDamageExport) ~= 'string'
        or not def.allowDamageExport:match('^[%a_][%w_]*$')) then
        return false, 'allowDamageExport invalide'
    end
    if def.maxPlayers ~= nil and not estNombreEntier(def.maxPlayers) then
        return false, 'maxPlayers invalide'
    end
    if def.loadout ~= nil and not validateLoadout(def.loadout) then
        return false, 'loadout invalide'
    end

    registry.defs[name] = def
    registry.owners[name] = owner or '?'
    return true
end

function GfModes.get(registry, name)
    if type(registry) ~= 'table' then return nil end
    return registry.defs[name]
end

function GfModes.unregisterOwner(registry, owner)
    if type(registry) ~= 'table' then return 0 end
    local count = 0
    for name, registeredOwner in pairs(registry.owners) do
        if registeredOwner == owner then
            registry.defs[name] = nil
            registry.owners[name] = nil
            count = count + 1
        end
    end
    return count
end

-- `invoquer(def)` appelle l'export nommé dans le contrat, chez le propriétaire.
-- Le module reste pur : il ne connaît ni `exports` ni le nom des ressources.
function GfModes.canJoin(registry, name, invoquer)
    local def = GfModes.get(registry, name)
    if not def or not def.canJoinExport then return true end
    if type(invoquer) ~= 'function' then return true end
    local ok, result = pcall(invoquer, def)
    if not ok then return false end
    return result
end

-- Places d'un mode (maxPlayers, facultatif). `occupation` = [uid] = mode, la
-- table tenue par gf_core. Renvoie nil si tous ces joueurs peuvent entrer
-- ensemble, sinon le message de refus. Un joueur déjà dans le mode ne demande
-- pas de place : il n'est jamais refusé.
function GfModes.refusPlaces(registry, name, occupation, joueurs, presente)
    local def = GfModes.get(registry, name)
    if not def or not def.maxPlayers then return nil end

    local presents = GfModes.countInMode(occupation, name, presente)
    local entrants, vus = 0, {}
    for _, uid in ipairs(joueurs) do
        if occupation[uid] ~= name and not vus[uid] then
            vus[uid] = true
            entrants = entrants + 1
        end
    end

    if entrants == 0 or presents + entrants <= def.maxPlayers then return nil end
    if presents >= def.maxPlayers then
        return ('%s pleine (%d/%d).'):format(def.label, presents, def.maxPlayers)
    end
    return ('%s : pas assez de places pour ton escouade (%d/%d, il en faut %d).')
        :format(def.label, presents, def.maxPlayers, entrants)
end

-- Rend (autorisé, erreur). Une règle en erreur laisse passer le dégât, sauf si
-- `refuserSiErreur` vaut true (Config.ModeRuleErrorAction) ; l'appelant la signale.
function GfModes.allowDamage(registry, name, sender, victim, invoquer, refuserSiErreur)
    local def = GfModes.get(registry, name)
    if not def or not def.allowDamageExport then return true end
    if type(invoquer) ~= 'function' then return true end
    local ok, result = pcall(invoquer, def, sender, victim)
    if not ok then return refuserSiErreur ~= true, tostring(result) end
    return result
end

function GfModes.all(registry)
    local list = {}
    if type(registry) ~= 'table' then return list end
    for name, def in pairs(registry.defs) do
        local entry = {}
        for key, value in pairs(def) do entry[key] = value end
        entry.name = name
        list[#list + 1] = entry
    end
    table.sort(list, function(a, b) return a.name < b.name end)
    return list
end

-- Nombre de joueurs dans un mode, sans liste : `playerModes` est [uid] = mode.
-- Le lobby le demande à chaque diffusion (gf_lobby, audit PS-01).
function GfModes.countInMode(playerModes, mode, presente)
    local n = 0
    if type(playerModes) ~= 'table' then return n end
    for uid, m in pairs(playerModes) do
        if m == mode and (not presente or presente(uid)) then n = n + 1 end
    end
    return n
end

_G.GfModes = GfModes
