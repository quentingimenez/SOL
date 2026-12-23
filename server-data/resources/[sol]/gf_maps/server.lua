-- =============================================================================
--  gf_maps - SERVEUR
--  Stocke les maps créées en jeu dans data/maps.json (dans le dossier de la
--  ressource, donc conservé entre les redémarrages).
--
--  Format :
--   redzone : { id, name, enabled, center{x,y,z}, radius,
--               spawns{ {x,y,z,h} } (apparition à pied), garages{ {x,y,z,h} } (prise du véhicule) }
--   attack  : { id, name, enabled, points{ {x,y,z}, ... }, attackSpawn{x,y,z,h}, defenseSpawn{x,y,z,h} }
--   enabled = false : map décochée, elle n'est pas jouée (ni proposée au vote plus tard)
--
--  Pour les autres ressources :
--   exports.gf_maps:GetMaps('redzone' | 'attack')        -> toutes les maps
--   exports.gf_maps:GetActiveMaps('redzone' | 'attack')  -> seulement les maps cochées
--   événement serveur 'gf_maps:updated' (kind)     -> une map a été créée/modifiée/supprimée
-- =============================================================================

local core = exports.gf_core
local Maps, sauver = GfStockage.ouvrirJson('data/maps.json', GfMapsValidation.catalogue)
Maps = Maps or { redzone = {}, attack = {} }
print(('[gf_maps] %d redzone(s), %d zone(s) d\'attaque chargée(s)'):format(#Maps.redzone, #Maps.attack))

exports('GetMaps', function(kind)
    return Maps[kind] or {}
end)

-- Seulement les maps cochées "en jeu" dans l'éditeur (celles qui tournent / seront votables)
exports('GetActiveMaps', function(kind)
    local list = {}
    for _, m in ipairs(Maps[kind] or {}) do
        if m.enabled ~= false then list[#list + 1] = m end
    end
    return list
end)

-- Préparer une nouvelle liste sans changer les objets encore visibles
-- dans les modes de jeu. Tout ce parcours est synchrone.
local function enregistrer(src, kind, i, carte)
    local suivant = { attack = Maps.attack, redzone = Maps.redzone }
    local liste = {}
    for j,m in ipairs(Maps[kind]) do liste[j] = m end
    if carte then liste[i] = carte else table.remove(liste,i) end
    suivant[kind] = liste
    local ok, message = sauver(suivant)
    if not ok then
        TriggerClientEvent('gf_maps:error', src, message or 'Enregistrement impossible. Les cartes restent inchangées.')
        return false
    end
    Maps = suivant
    return true
end

local function position(kind, id)
    for i,m in ipairs(Maps[kind]) do
        if id == m.id then return i end
    end
end

-- ---------------------------------------------------------------- Éditeur
local function openEditor(src)
    if src == 0 then return print('[gf_maps] La commande /editor s\'utilise en jeu.') end
    if not core:Peut(src, 'maps.editer') then
        return core:Notify(src, 'Réservé aux administrateurs.')
    end
    core:SetMode(src, 'lobby', 'volontaire')
    TriggerClientEvent('gf_maps:open', src, Maps)
end
RegisterCommand('editor', openEditor, false)
RegisterCommand('maps', openEditor, false)
RegisterCommand('cartezones', function(src)
    if src == 0 or not core:Peut(src, 'maps.editer') then return end
    TriggerClientEvent('gf_maps:atlas', src, Maps)
end, false)

RegisterNetEvent('gf_maps:save', function(kind, data)
    local src = source
    if not core:Peut(src, 'maps.editer') then return end
    if not Maps[kind] then return end

    local clean, err = GfMapsValidation.carte(kind, data)
    if not clean then
        return TriggerClientEvent('gf_maps:error', src, err)
    end

    local i
    if data.id ~= nil then
        i = position(kind, data.id)
        if not i then return TriggerClientEvent('gf_maps:error', src, 'Carte introuvable. Rouvre la liste.') end
        clean.id, clean.enabled = data.id, Maps[kind][i].enabled ~= false
    else
        local numero = math.random(1000, 9999)
        repeat
            clean.id = ('%s_%d_%d'):format(kind, os.time(), numero)
            numero = numero + 1
        until not position(kind, clean.id)
        clean.enabled = true
        i = #Maps[kind]+1
    end
    if not enregistrer(src, kind, i, clean) then return end
    print(('[gf_maps] %s a enregistré la map "%s" (%s)'):format(GetPlayerName(src), clean.name, kind))
    TriggerClientEvent('gf_maps:saved', src, Maps, clean.id)
    TriggerEvent('gf_maps:updated', kind)
    if GetResourceState('gf_admin') == 'started' then
        pcall(function() exports.gf_admin:LogAction(src, 'map_save', nil, 'map=' .. kind .. '/' .. clean.id) end)
    end
end)

-- Cocher / décocher une map (en jeu ou non)
RegisterNetEvent('gf_maps:setEnabled', function(kind, id, enabled)
    local src = source
    if not core:Peut(src, 'maps.editer') or not Maps[kind] then return end
    if type(enabled) ~= 'boolean' then return end
    for i, ancienne in ipairs(Maps[kind]) do
        if ancienne.id == id then
            local m = {}
            for k,v in pairs(ancienne) do m[k] = v end
            m.enabled = enabled
            if not enregistrer(src, kind, i, m) then return end
            print(('[gf_maps] %s a %s la map "%s" (%s)'):format(GetPlayerName(src),
                m.enabled and 'activé' or 'désactivé', m.name, kind))
            TriggerClientEvent('gf_maps:list', src, Maps)
            TriggerEvent('gf_maps:updated', kind)
            if GetResourceState('gf_admin') == 'started' then
                pcall(function() exports.gf_admin:LogAction(src, 'map_enable', nil, 'map=' .. kind .. '/' .. id .. '=' .. (m.enabled and 'true' or 'false')) end)
            end
            return
        end
    end
end)

RegisterNetEvent('gf_maps:delete', function(kind, id)
    local src = source
    if not core:Peut(src, 'maps.editer') or not Maps[kind] then return end
    for i, m in ipairs(Maps[kind]) do
        if m.id == id then
            if not enregistrer(src, kind, i) then return end
            print(('[gf_maps] %s a supprimé la map "%s" (%s)'):format(GetPlayerName(src), m.name, kind))
            TriggerClientEvent('gf_maps:saved', src, Maps, nil)
            TriggerEvent('gf_maps:updated', kind)
            if GetResourceState('gf_admin') == 'started' then
                pcall(function() exports.gf_admin:LogAction(src, 'map_delete', nil, 'map=' .. kind .. '/' .. id) end)
            end
            return
        end
    end
end)
