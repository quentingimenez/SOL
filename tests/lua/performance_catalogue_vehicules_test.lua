-- Publication du catalogue, noms des pièces et des armes, photos du casier.
package.path = (os.getenv('GF_ROOT') or '.') .. '/tests/lua/lib/?.lua;' .. package.path
local T, F = require('assert'), require('fivem')
local root = 'server-data/resources/[sol]/'
local function rien() end
local function oui() return true end
local function position() return { x = 1, y = 2, z = 3 } end

do
    local sb = F.sandbox({ resource = 'gf_weapons' })
    local env = sb.env
    local noms, lectures, impact = {}, 0
    env.joaat = function() return 5 end
    env.GetWeaponDamage = function() return 15 end
    env.SetWeaponDamageModifier = function(_, valeur) impact = valeur end
    env.AddTextEntry = function(cle, valeur) noms[#noms + 1] = cle .. ' ' .. valeur end
    env.json = { decode = function(v)
        lectures = lectures + 1
        if v == 'index' then return { 'A', 'B', 'C', 'D', 'E', 'F', 'G' } end
        if v == 'a' then return { REF = 'Poignée', [3] = 'non', cle = 1 } end
        if v == 'b' then return { REF = 'Appui' } end
        if v == 'c' then return 42 end
        error('JSON illisible')
    end }
    sb.files['data/index.json'] = 'index'
    sb.files['data/A/names.json'] = 'a'
    sb.files['data/B/names.json'] = 'a'
    sb.files['data/C/names.json'] = ''
    sb.files['data/D/names.json'] = 'illisible'
    sb.files['data/E/names.json'] = 'c'
    sb.files['data/F/names.json'] = 'b'
    sb:load(root .. 'gf_weapons/client.lua')
    T.equal(lectures, 6, 'ne décoder ni fichier absent ni fichier vide')
    T.deepEqual(noms, { 'REF Poignée', 'REF Appui' }, 'une entrée par nom et par changement')
    T.equal(impact, 2, 'impact ajusté')
    sb:emit('onClientResourceStop', 'autre')
    T.equal(impact, 2, 'arrêt d’une autre ressource')
    sb:emit('onClientResourceStop', 'gf_weapons')
    T.equal(impact, 1, 'impact rétabli')
end

do
    local autorise, fichiers, sauvegardes = true, 0, 0
    local sb = F.sandbox({ resource = 'gf_vehicles', exports = {
        gf_core = { Peut = function() return autorise end, Notify = rien },
    } })
    local env, groupes = sb.env, {}
    env.print = rien
    env.GetPlayerName = function() return 'Test' end
    env.json = require('json')
    local prefixe = '@gf_vehicles/'
    env.os = { rename = function(de, vers)
        assert(de:sub(1, #prefixe) == prefixe and vers:sub(1, #prefixe) == prefixe)
        de, vers = de:sub(#prefixe + 1), vers:sub(#prefixe + 1)
        sb.files[vers], sb.files[de] = assert(sb.files[de]), nil
        return true
    end }
    env.GetResourceState = function() return 'missing' end
    local lire, sauver = env.LoadResourceFile, env.SaveResourceFile
    env.LoadResourceFile = function(res, nom)
        if nom:match('%.yft$') then fichiers = fichiers + 1 return 'version' end
        return lire(res, nom)
    end
    env.SaveResourceFile = function(...)
        sauvegardes = sauvegardes + 1
        return sauver(...)
    end
    function env.GlobalState:set(cle, contenu, partage)
        assert(partage, 'catalogue publié')
        groupes[cle] = (groupes[cle] or 0) + 1
        self[cle] = contenu
    end
    sb:load(root .. 'gf_vehicles/config.lua')
    sb:load(root .. 'gf_vehicles/config_serveur.lua')
    local inclus = #env.Config.Vehicles
    env.Config.AjouterPack({ { model = 'pack', label = 'Test', version = '482' } })
    sb.files[env.Config.CustomFile] = '{"customs":{}}'
    sb:load(root .. 'gf_core/stockage.lua')
    sb:load(root .. 'gf_vehicles/server.lua')
    T.equal(fichiers, inclus, 'une lecture initiale de chaque modèle sans version')
    T.equal(env.GlobalState.gf_vehicle_versions.pack, '482', 'version du pack')
    T.equal(env.GlobalState.gf_vehicle_versions[env.Config.DefaultModel], '7', 'taille du modèle local')
    T.equal(env.GlobalState.gf_vehicle_pack[1].model, 'pack', 'liste du pack publiée')
    T.equal(#sb.provided.GetVehicles(), inclus + 1, 'catalogue complet')
    autorise = false
    sb:emit('gf_vehicles:saveCustom', 'pack', { plate = 'interdit' })
    autorise = true
    sb:emit('gf_vehicles:saveCustom', 'absent', {})
    T.equal(sauvegardes, 0, 'droit et modèle toujours contrôlés')
    for i = 1, 10 do sb:emit('gf_vehicles:saveCustom', 'pack', { plate = 'p!' .. i }) end
    T.equal(fichiers, inclus, 'aucune relecture des modèles lors des dix sauvegardes')
    T.equal(sauvegardes, 10, 'toutes les sauvegardes persistent')
    T.equal(env.json.decode(sb.files[env.Config.CustomFile]).customs.pack.plate, 'P10', 'dernière custom sur disque')
    T.equal(groupes.gf_vehicle_versions, 1, 'versions publiées une seule fois')
    T.equal(groupes.gf_vehicle_pack, 1, 'pack publié une seule fois')
    T.equal(env.GlobalState.gf_vehicle_base, 'pack', 'modèle choisi toujours publié')
    T.equal(groupes.gf_vehicle_customs, 11, 'chaque modification publiée')
    T.equal(env.GlobalState.gf_vehicle_customs.pack.plate, 'P10', 'valeurs nettoyées')
end

do
    local demandes, noms, lectures, controles, applications = {}, {}, 0, 0, 0
    local sb = F.sandbox({ resource = 'gf_vehicles', exports = {
        gf_ui = { PushLayer = rien, PopLayer = rien },
        gf_thumbs = { Get = function(_, famille, ids)
            assert(famille == 'vehicles')
            demandes[#demandes + 1] = ids
            return { pack = 'image' }
        end },
    } })
    local env = sb.env
    for _, nom in ipairs({
        'SetEntityVisible', 'SetEntityCollision', 'SetEntityInvincible', 'FreezeEntityPosition',
        'SetEntityCoordsNoOffset', 'SetFocusPosAndVel', 'NewLoadSceneStartSphere', 'NewLoadSceneStop',
        'RequestCollisionAtCoord', 'RequestModel', 'SetVehicleOnGroundProperly', 'SetVehicleDirtLevel',
        'SetVehicleLights', 'ToggleVehicleMod', 'SetVehicleNeonLightEnabled', 'SetCamCoord',
        'PointCamAtCoord', 'SetCamFov', 'RenderScriptCams', 'DestroyCam', 'SetEntityAsMissionEntity',
        'DeleteVehicle', 'SetModelAsNoLongerNeeded', 'SetEntityHeading', 'ClearFocus',
    }) do env[nom] = rien end
    env.vector3, env.GetEntityCoords, env.GetOffsetFromEntityInWorldCoords = position, position, position
    env.IsEntityVisible, env.IsNewLoadSceneLoaded, env.HasModelLoaded = oui, oui, oui
    env.IsModelInCdimage = oui
    env.GetEntityHeading, env.GetNumVehicleMods = function() return 0 end, function() return 0 end
    env.PlayerPedId, env.CreateVehicle, env.CreateCam = function() return 1 end, function() return 2 end, oui
    env.GetResourceState = function() return 'started' end
    env.joaat = function(nom) return nom end
    env.GetEntityModel = function() return 'pack' end
    env.DoesEntityExist = function(id)
        assert(id and id ~= 0, 'aucune lecture native pour un identifiant manquant')
        controles = controles + 1
        return id == 2
    end
    local plaque
    env.SetVehicleNumberPlateText = function(_, texte) plaque = texte end
    env.SetVehicleModKit = function() applications = applications + 1 end
    env.AddTextEntry = function(cle, nom) noms[cle] = nom end
    env.json = { decode = function(s)
        lectures = lectures + 1
        if s == 'ok' then return { TEST = 'Pièce', invalide = 12 } end
        if s == 'non' then return 42 end
        error('JSON illisible')
    end }
    sb:load(root .. 'gf_vehicles/config.lua')
    local liste = env.Config.Vehicles
    sb.files['data/' .. liste[1].model .. '/names.json'] = 'ok'
    sb.files['data/' .. liste[2].model .. '/names.json'] = ''
    sb.files['data/' .. liste[3].model .. '/names.json'] = 'non'
    sb.files['data/' .. liste[4].model .. '/names.json'] = 'illisible'
    env.GlobalState.gf_vehicle_pack = { { model = 'pack', label = 'Externe' } }
    env.GlobalState.gf_vehicle_customs = { pack = { plate = 'ADMIN' } }
    sb:load(root .. 'gf_vehicles/client.lua')
    T.equal(lectures, 3, 'ne décoder que les fichiers présents et non vides')
    T.equal(noms.TEST, 'Pièce', 'texte du véhicule')
    T.equal(noms.invalide, nil, 'libellé non textuel ignoré')
    T.equal(noms.pack, 'Externe', 'nom du pack publié')
    sb.provided.ApplyCustom(2)
    T.equal(controles, 1, 'un seul contrôle de présence avant application')
    T.equal(plaque, 'ADMIN', 'personnalisation globale en l’absence de personnalisation du joueur')
    sb.provided.ApplyCustom(2, { plate = 'JOUEUR' })
    T.equal(plaque, 'JOUEUR', 'personnalisation explicite prioritaire')
    sb.provided.ApplyCustom(0)
    sb.provided.ApplyCustom(nil)
    sb.provided.ApplyCustom(3, {})
    sb.provided.ApplyCustom(2, 1)
    T.equal(applications, 2, 'entités et réglages invalides ignorés')
    sb:emit('gf_vehicles:openMenu', { joueur = true, base = 'pack', edition = 45 })
    T.deepEqual(demandes[1], { 'pack' }, 'une seule photo pour la voiture du casier')
    local options = sb.nuiMessages[1].options
    T.deepEqual(options.vehicles, { { model = 'pack', label = 'Externe', thumb = 'image' } }, 'seule voiture du joueur')
    local modification = sb:nuiCall('change', { props = {}, rebuild = true })
    T.deepEqual(modification.vehicles, options.vehicles, 'même choix pendant la personnalisation')
    T.deepEqual(sb:nuiCall('selectVehicle', { model = liste[1].model }), {}, 'autre modèle interdit')
    sb:nuiCall('close', {})
    T.equal(sb.sent[1].nom, 'gf_inventory:customClosed', 'retour au lobby signalé')
    T.equal(sb.sent[1].args[1], 45, 'seule la session active se termine')
    sb:emit('gf_vehicles:openMenu', { base = liste[1].model })
    T.equal(#demandes[2], #liste, 'toutes les photos pour le menu complet')
    T.equal(#sb.nuiMessages[3].options.vehicles, #liste, 'liste complète restaurée')
    T.equal(#sb.provided.GetThumbList(), #liste, 'catalogue du studio inchangé')
end

T.finish('Catalogue des véhicules et noms des armes')
