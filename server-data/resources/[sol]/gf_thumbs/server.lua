-- =============================================================================
--  gf_thumbs - SERVEUR
--  Stocke les photos (thumbs/<famille>/<id>.png) et les envoie aux clients en
--  data URL, à la demande. Pas d'index : le serveur lit directement le fichier,
--  ce qui reste juste quand le volume de production mélange les photos de
--  l'image et celles prises en jeu.
--
--  Commande admin : /thumbs <famille> [id]  -> le client de l'admin prend les photos
--  Événements client -> serveur :
--    gf_thumbs:save    (admin) une photo prise par le studio
--    gf_thumbs:request (tous)  demande les photos d'une famille
--    gf_thumbs:lobbyReady (tous) arrivée au lobby ; si admin -> photos manquantes
-- =============================================================================

local RES = GetCurrentResourceName()
local core = exports.gf_core
local PNG_PREFIX = 'data:image/png;base64,'

local Cache = {}       -- [famille] = { [id] = dataURL | false (pas de photo) }
local requestLimit = {} -- [uid] = horodatages, géré par RateLimit

-- ---------------------------------------------------------------- Liste livrée
-- Photos présentes au démarrage = celles que le jeu télécharge avec la
-- ressource (files { 'thumbs/**/*.png' }). Publiées pour que le client donne
-- leur adresse cfx-nui sans relire chaque fichier. Sans liste native le
-- client vérifie les fichiers locaux lui-même.
local function listerFamille(kind)
    if not kind:match('^%w+$') then return nil end
    local ok, lignes = pcall(function()
        local dossier = ('@%s/%s/%s'):format(RES, Config.Folder, kind)
        local f = assert(io.readdir(dossier))
        local liste = {}
        for ligne in f:lines() do liste[#liste + 1] = ligne end
        f:close()
        return liste
    end)
    if not ok or type(lignes) ~= 'table' then return nil end
    local index = ThumbsIndex.depuisListe(lignes)
    for id in pairs(index) do
        local lu, brut = GfStockage.lire(('%s/%s/%s.png'):format(Config.Folder, kind, id))
        if not lu or not ThumbsIndex.pngValide(brut) then index[id] = nil end
    end
    return index
end

do
    local publie, total = {}, 0
    for kind in pairs(Config.Kinds) do
        local index = listerFamille(kind)
        if index then
            publie[kind] = index
            for _ in pairs(index) do total = total + 1 end
        end
    end
    GlobalState:set('gf_thumbs_fichiers', publie, true)
    if next(publie) then
        print(('[gf_thumbs] %d photos livrées avec la ressource'):format(total))
    end
end

local function visite(src)
    if GetResourceState('gf_db') == 'started' then return GfVisites.lire(src) end
end

local function photographe(src, notifier)
    local v = visite(src)
    if not v then return end
    local droit = core:Peut(src, 'photos')
    if not v.presente() then return end
    if droit then return v end
    if notifier then core:Notify(src, 'Réservé aux administrateurs.') end
end

local function validId(id)
    return type(id) == 'string' and #id >= 1 and #id <= 64 and id:match('^[%w_]+$') ~= nil
end

local function photoPath(kind, id)
    return ('%s/%s/%s.png'):format(Config.Folder, kind, id)
end

local function dataURL(kind, id)
    Cache[kind] = Cache[kind] or {}
    local cached = Cache[kind][id]
    if cached ~= nil then return cached or nil end
    local ok, raw = GfStockage.lire(photoPath(kind, id))
    if not ok or not ThumbsIndex.pngValide(raw) then
        Cache[kind][id] = false
        return nil
    end
    local url = PNG_PREFIX .. Base64.encode(raw)
    Cache[kind][id] = url
    return url
end

-- ---------------------------------------------------------------- Prise de photos
RegisterCommand('thumbs', function(src, args)
    if src == 0 then return print('[gf_thumbs] La commande /thumbs s\'utilise en jeu.') end
    if not photographe(src, true) then return end
    local kind, id = args[1], args[2]
    if not Config.Kinds[kind] then
        local names = {}
        for k in pairs(Config.Kinds) do names[#names + 1] = k end
        table.sort(names)
        return core:Notify(src, 'Usage : /thumbs <' .. table.concat(names, '|') .. '> [id]')
    end
    if id ~= nil and not validId(id) then return core:Notify(src, 'Identifiant invalide.') end
    TriggerClientEvent('gf_thumbs:capture', src, kind, id)
end, false)

RegisterNetEvent('gf_thumbs:save', function(kind, id, url, automatic)
    local src = tonumber(source)
    if not photographe(src) then return end
    if not Config.Kinds[kind] or not validId(id) then return end
    if type(url) ~= 'string' or url:sub(1, #PNG_PREFIX) ~= PNG_PREFIX then return end
    -- Une capture automatique ne remplace jamais une photo déjà disponible.
    local chemin = photoPath(kind, id)
    local lu, ancienne = GfStockage.lire(chemin)
    if not lu then return core:Notify(src, 'Photo illisible. Le fichier existant est conservé.') end
    if automatic == true and ThumbsIndex.pngValide(ancienne) then
        if Cache[kind] then Cache[kind][id] = nil end
        TriggerClientEvent('gf_thumbs:updated', -1, kind, id)
        return
    end
    if #url > #PNG_PREFIX + 4*math.ceil(Config.MaxImageBytes/3) then return end
    local raw = Base64.decode(url:sub(#PNG_PREFIX + 1))
    if not raw or #raw > Config.MaxImageBytes or not ThumbsIndex.pngValide(raw) then return end

    local ok, message = GfStockage.remplacer(chemin, ancienne, raw)
    if not ok then
        if message then return core:Notify(src, message) end
        print(('^1[gf_thumbs] Impossible d\'écrire %s (dossier %s/%s manquant ?)^0'):format(photoPath(kind, id), Config.Folder, kind))
        return core:Notify(src, ('Photo %s/%s non enregistrée (voir la console serveur).'):format(kind, id))
    end
    if Cache[kind] then Cache[kind][id] = nil end
    TriggerClientEvent('gf_thumbs:updated', -1, kind, id)
    print(('[gf_thumbs] Photo %s/%s enregistrée (%d Ko)'):format(kind, id, math.ceil(#raw / 1024)))
    -- Prise manuelle d'un admin journalisée ; les captures automatiques ne le sont pas.
    if automatic ~= true and GetResourceState('gf_admin') == 'started' then
        pcall(function() exports.gf_admin:LogAction(src, 'photo', nil, ('%s/%s'):format(kind, id)) end)
    end
end)

-- Arrivée d'un joueur au lobby : si c'est un admin, son jeu prend les photos
-- manquantes. Une limite évite les demandes répétées d'un client.
RegisterNetEvent('gf_thumbs:lobbyReady', function()
    local src = tonumber(source)
    if not Config.AutoCapture then return end
    local v = photographe(src)
    if not v then return end
    local now = GetGameTimer()
    if v.derniereCapture and now - v.derniereCapture < 3000 then return end
    v.derniereCapture = now
    TriggerClientEvent('gf_thumbs:autoCapture', src)
end)

-- ---------------------------------------------------------------- Distribution
RegisterNetEvent('gf_thumbs:request', function(reqId, kind, ids)
    local src = tonumber(source)
    if type(reqId) ~= 'number' or not Config.Kinds[kind] or type(ids) ~= 'table' then return end
    local v = visite(src)
    if not v or not RateLimit.autoriser(requestLimit, v.uid, 1, 250, GetGameTimer()) then return end

    local result = {}
    local count = 0
    for _, id in ipairs(ids) do
        count = count + 1
        if count > 100 then break end
        if validId(id) then result[id] = dataURL(kind, id) end
    end
    -- Envoi « latent » : étalé dans le temps pour ne pas saturer la connexion.
    -- 2 Mo/s : le catalogue d'armes pèse plusieurs dizaines de Mo en base64.
    TriggerLatentClientEvent('gf_thumbs:data', src, 2 * 1024 * 1024, reqId, kind, result)
end)

GfVisites.auRetrait(function(v) RateLimit.oublier(requestLimit, v.uid) end)
AddEventHandler('playerDropped', function() GfVisites.depart(tonumber(source)) end)
AddEventHandler('gf_db:sessionRouverte', function(route, compte, jeton)
    local v, avant = GfVisites.rouvrir(route, compte, jeton)
    if avant then
        v.derniereCapture, v.panneSignalee = avant.derniereCapture, avant.panneSignalee
    end
end)

-- Un client signale qu'un modèle l'a fait planter pendant sa photo (marqueur KVP
-- resté posé). Simple alerte dans la console : le modèle est sans doute corrompu
-- et doit être retiré (voir docs/ajouter-un-modele.md, « Dépannage »).
RegisterNetEvent('gf_thumbs:broken', function(ref)
    local src = tonumber(source)
    local v = visite(src)
    if not v or v.panneSignalee or type(ref) ~= 'string' or #ref > 80 or not ref:match('^[%w_]+/[%w_]+$') then return end
    v.panneSignalee = true
    print(('^1[gf_thumbs] %s : le modèle %s a fait planter son jeu pendant la photo (modèle corrompu ?)^0')
        :format(GetPlayerName(src) or '?', ref))
end)
