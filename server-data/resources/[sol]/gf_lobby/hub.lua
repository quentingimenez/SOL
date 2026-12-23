-- =============================================================================
--  gf_lobby - ONGLETS DU LOBBY (client)
--  Relaie entre la page du lobby (html/js/hub.js) et les ressources :
--    - Inventaire > Armes : casier de gf_inventory (armes possédées, emplacements),
--      photos de gf_thumbs ;
--    - Leaderboard, Amis : gf_stats (social.lua) ;
--    - Trèfles (solde, multiplicateur) et Caisses : gf_stats (trefles.lua) ;
--    - Pass de combat : gf_pass (XP, paliers, piste premium, récompenses) ;
--    - Boutique (packs payés en coins) : gf_stats (boutique.lua).
--  Messages vers la page : hubLocker, hubLeaderboard, hubFriends, hubSearch,
--  hubEconomy, hubCrates, hubCrateResult, hubPass, hubClaim, hubPremium,
--  hubBoutique, hubBoutiqueResult,
--  hubError.
-- =============================================================================

local lockerOuvert = false -- la page attend le casier (onglet Armes affiché)
local lectureCasier
local colorisEnvoyes = false
local photosEnvoyees = {}  -- [nom d'arme] = true : la page les garde, inutile de les renvoyer
local photosVoitures = {}  -- [modèle] = true : idem pour l'onglet VOITURES

-- Familles de coloris du menu Échap (gf_menu/html/data/coloris.json, déclaré
-- dans ses files) : lues ici, car la page ne peut pas les charger elle-même.
local coloris = nil
local function lireColoris()
    if coloris then return coloris end
    local ok, data = pcall(function() return json.decode(LoadResourceFile('gf_menu', 'html/data/coloris.json') or '') end)
    coloris = ok and type(data) == 'table' and data or {}
    return coloris
end

-- FiveM transmet le callback NUI comme référence de fonction : une table avec
-- un métaméthode __call, pas une fonction Lua (même aide que client.lua).
-- Tester seulement type(cb) laissait chaque requête de la page sans réponse.
local function estAppelable(valeur)
    if type(valeur) == 'function' then return true end
    local meta = getmetatable(valeur)
    return type(meta) == 'table' and rawget(meta, '__call') ~= nil
end

local function repondre(cb, donnees)
    if estAppelable(cb) then cb(donnees or { ok = true }) end
end

-- Casier : la page le demande, gf_inventory répond par gf_inventory:locker
-- (aussi reçu par gf_menu ; seule la page du lobby en attente le transmet).
RegisterNUICallback('hubLocker', function(_, cb)
    lockerOuvert = true
    TriggerServerEvent('gf_inventory:requestLocker')
    repondre(cb)
end)

RegisterNUICallback('hubLockerClosed', function(_, cb)
    lockerOuvert, lectureCasier = false, nil
    repondre(cb)
end)

RegisterNUICallback('hubEquip', function(data, cb)
    if type(data) == 'table' and (data.slot == 1 or data.slot == 2) and type(data.id) == 'string' then
        TriggerServerEvent('gf_inventory:equip', data.slot, data.id)
    end
    repondre(cb)
end)

-- Onglet VOITURES : équiper une voiture du garage (gf_inventory vérifie la
-- possession et renvoie le casier).
RegisterNUICallback('hubEquipVehicle', function(data, cb)
    if type(data) == 'table' and type(data.model) == 'string' and #data.model <= 32 then
        TriggerServerEvent('gf_inventory:equipVehicle', data.model)
    end
    repondre(cb)
end)

-- Onglet VOITURES : bouton CUSTOM (gf_inventory ouvre le menu de gf_vehicles
-- dans un monde privé, sur le toit de la Maze Bank).
RegisterNUICallback('hubCustomVehicle', function(data, cb)
    if type(data) == 'table' and type(data.model) == 'string' and #data.model <= 32 then
        TriggerServerEvent('gf_inventory:customVehicle', data.model)
    end
    repondre(cb)
end)

local function manquantes(liste, champ, envoyees)
    if type(liste) ~= 'table' then return end
    local noms
    for _, objet in ipairs(liste) do
        local nom = type(objet) == 'table' and objet[champ]
        if type(nom) == 'string' and not envoyees[nom] then
            noms = noms or {}
            noms[#noms + 1] = nom
        end
    end
    return noms
end

local function lirePhotos(famille, noms)
    if not noms then return {} end
    local ok, resultat = pcall(function() return exports.gf_thumbs:Get(famille, noms) end)
    if not ok then
        print(('[gf_lobby] photos %s : %s'):format(famille, tostring(resultat)))
        return {}
    end
    return type(resultat) == 'table' and resultat or {}
end

local function afficherCasier(data, photos, voitures)
    local message = { locker = data, photos = photos, vehiclePhotos = voitures }
    if not colorisEnvoyes then message.coloris = lireColoris() end
    SendNUIMessage({ type = 'hubLocker', data = message })
    -- Un chargement interrompu n'a rien livré à la page.
    colorisEnvoyes = true
    for nom in pairs(photos) do photosEnvoyees[nom] = true end
    for modele in pairs(voitures) do photosVoitures[modele] = true end
end

RegisterNetEvent('gf_thumbs:updated', function(famille, nom)
    if tonumber(source) ~= 65535 or type(nom) ~= 'string' then return end
    if famille == 'vehicles' then
        photosVoitures[nom] = nil
    elseif famille == 'weapons' then
        photosEnvoyees[nom] = nil
        -- Les photos du garage peuvent encore être en cours de chargement.
        if lectureCasier and lectureCasier.photos then lectureCasier.photos[nom] = nil end
    end
end)

-- Seule une nouvelle réponse remplace la précédente. Le serveur peut ignorer
-- un deuxième clic rapproché, auquel cas la première reste nécessaire.
RegisterNetEvent('gf_inventory:locker', function(data)
    if not lockerOuvert or type(data) ~= 'table' then return end
    lectureCasier = nil
    local noms = manquantes(data.weapons, 'name', photosEnvoyees)
    local modeles = manquantes(data.vehicles, 'model', photosVoitures)
    if not (noms or modeles) or GetResourceState('gf_thumbs') ~= 'started' then
        afficherCasier(data, {}, {})
        return
    end
    local lecture = {}
    lectureCasier = lecture
    CreateThread(function()
        if lectureCasier ~= lecture then return end
        lecture.photos = lirePhotos('weapons', noms)
        if lectureCasier ~= lecture then return end
        local voitures = lirePhotos('vehicles', modeles)
        if lectureCasier ~= lecture then return end
        lectureCasier = nil
        afficherCasier(data, lecture.photos, voitures)
    end)
end)

-- Classement et amis : gf_stats répond par gf_stats:hub (type, données).
RegisterNUICallback('hubProfile', function(data, cb)
    repondre(cb)
    if type(data) == 'table' and type(data.id) == 'number' then
        TriggerServerEvent('gf_lobby:profile', data.id, data.request)
    end
end)

RegisterNUICallback('hubLeaderboard', function(_, cb)
    TriggerServerEvent('gf_stats:leaderboard')
    repondre(cb)
end)

RegisterNUICallback('hubFriends', function(_, cb)
    TriggerServerEvent('gf_stats:friends')
    repondre(cb)
end)

RegisterNUICallback('hubSearch', function(data, cb)
    local texte = type(data) == 'table' and type(data.query) == 'string' and data.query:sub(1, 32) or ''
    TriggerServerEvent('gf_stats:search', texte)
    repondre(cb)
end)

RegisterNUICallback('hubAddFriend', function(data, cb)
    local id = type(data) == 'table' and tonumber(data.id)
    if id then TriggerServerEvent('gf_stats:addFriend', id) end
    repondre(cb)
end)

RegisterNUICallback('hubRemoveFriend', function(data, cb)
    local index = type(data) == 'table' and tonumber(data.index)
    if index and type(data.revision) == 'number' then
        TriggerServerEvent('gf_stats:removeFriend', index, data.revision)
    end
    repondre(cb)
end)

-- Trèfles et caisses (gf_stats/trefles.lua).
-- Le transfert à Chromium ne prouve pas que la page a traité le reçu.
-- La page signale elle-même l'affichage, le serveur en vérifie le titulaire.
RegisterNUICallback('hubReceipt', function(data, cb)
    local numero = type(data) == 'table' and data.id
    if type(numero) == 'number' and math.tointeger(numero) and numero > 0 then
        TriggerServerEvent('gf_stats:confirmerRecu', numero)
    end
    repondre(cb)
end)

RegisterNUICallback('hubEconomy', function(_, cb)
    TriggerServerEvent('gf_stats:economy')
    repondre(cb)
end)

RegisterNUICallback('hubCrates', function(_, cb)
    TriggerServerEvent('gf_stats:crates')
    repondre(cb)
end)

-- Boutique (gf_stats/boutique.lua) : catalogue, solde, états possédés.
RegisterNUICallback('hubBoutique', function(_, cb)
    TriggerServerEvent('gf_stats:boutique')
    repondre(cb)
end)

-- Achat d'un pack payé en coins (le serveur valide le pack et le solde).
RegisterNUICallback('hubBuyPack', function(data, cb)
    local id = type(data) == 'table' and type(data.id) == 'string' and data.id:sub(1, 32)
    if id then TriggerServerEvent('gf_stats:buyPack', id) end
    repondre(cb)
end)

-- Ouverture d'une caisse, par 1 ou par 5 (le serveur valide le nombre).
RegisterNUICallback('hubOpenCrate', function(data, cb)
    local id = type(data) == 'table' and type(data.id) == 'string' and data.id:sub(1, 32)
    local nombre = type(data) == 'table' and tonumber(data.count) == 5 and 5 or 1
    if id then TriggerServerEvent('gf_stats:openCrate', id, nombre) end
    repondre(cb)
end)

-- Pass de combat (gf_pass) : ouverture de l'onglet, réclamation d'une
-- récompense, achat de la piste premium. Le serveur revalide tout.
RegisterNUICallback('hubPass', function(_, cb)
    TriggerServerEvent('gf_pass:pass')
    repondre(cb)
end)

-- Réclamation : niveau entier dans 1..30 (nombre de paliers du pass, ADR 0014)
-- et piste connue ; sinon la demande est ignorée, sans requête serveur.
RegisterNUICallback('hubClaim', function(data, cb)
    local niveau = type(data) == 'table' and math.tointeger(tonumber(data.level))
    local piste = type(data) == 'table' and (data.track == 'free' or data.track == 'premium') and data.track or nil
    if niveau and niveau >= 1 and niveau <= 30 and piste then
        TriggerServerEvent('gf_pass:claim', niveau, piste)
    end
    repondre(cb)
end)

RegisterNUICallback('hubBuyPremium', function(_, cb)
    TriggerServerEvent('gf_pass:buyPremium')
    repondre(cb)
end)

-- ------------------------------------------------------------------ Paramètres
-- Fenêtre PARAMÈTRES (html/js/parametres.js). Rien ne part au serveur :
--   - AFFICHAGE : préférences gardées par gf_ui sur le poste (GetPrefs / SetPref) ;
--   - COMMANDES : touches réellement réglées, lues dans le jeu (touches.lua) ;
--   - VISEUR : gf_menu ouvre son onglet CROSSHAIR au-dessus du lobby.
-- Chaque appel à une autre ressource est sous pcall : la page reçoit toujours
-- une réponse, même si gf_ui ou gf_menu est arrêté.
local CLE_MAX = 32

-- Ressource en marche ? Chaque appelant demande l'état avec un nom littéral :
-- le registre des contrats (scripts/contrats.py) y lit la dépendance optionnelle.
local function demarree(lireEtat)
    local ok, etat = pcall(lireEtat)
    return ok and etat == 'started'
end

local function uiDemarree()
    return demarree(function() return GetResourceState('gf_ui') end)
end

local function menuDemarre()
    return demarree(function() return GetResourceState('gf_menu') end)
end

local function prefsAffichage()
    if not uiDemarree() then return {} end
    local ok, prefs = pcall(function() return exports.gf_ui:GetPrefs() end)
    return ok and type(prefs) == 'table' and prefs or {}
end

-- Touche d'une commande RegisterKeyMapping : pad 2 (clavier et souris), hash de
-- la commande marqué par 0x80000000. Rend « t_E », « b_1002 »…
local function toucheReglee(commande)
    return GetControlInstructionalButton(2, joaat(commande) | 0x80000000, true)
end

RegisterNUICallback('settingsGet', function(_, cb)
    repondre(cb, {
        ok = true,
        prefs = prefsAffichage(),
        touches = GFTouches.construire(toucheReglee),
        viseur = menuDemarre(),
    })
end)

-- gf_ui revalide la clé et la valeur (prefs.lua) ; ici, seulement la forme.
RegisterNUICallback('settingsSet', function(data, cb)
    if type(data) == 'table' and type(data.key) == 'string' and #data.key <= CLE_MAX
        and type(data.value) == 'boolean' and uiDemarree() then
        pcall(function() return exports.gf_ui:SetPref(data.key, data.value) end)
    end
    repondre(cb, { ok = true, prefs = prefsAffichage() })
end)

RegisterNUICallback('hubAccessories', function(data, cb)
    if lockerOuvert and menuDemarre() and type(data) == 'table' and type(data.id) == 'string' then
        TriggerEvent('gf_menu:openAccessories', data.id)
    end
    repondre(cb)
end)

RegisterNUICallback('settingsCrosshair', function(_, cb)
    local ouvert = menuDemarre()
    if ouvert then TriggerEvent('gf_menu:openCrosshair') end
    repondre(cb, { ok = true, ouvert = ouvert })
end)

-- Solde à jour au retour au lobby (les gains arrivent aussi pendant les parties).
RegisterNetEvent('gf_core:modeChanged', function(mode)
    if mode == 'lobby' then TriggerServerEvent('gf_stats:economy') end
end)

-- Photos du contenu des caisses (gf_thumbs : armes et véhicules), ajoutées
-- avant l'envoi à la page, indexées par nom d'arme ou modèle de véhicule.
local function avecPhotos(items, suite)
    CreateThread(function()
        local parFamille = { weapons = {}, vehicles = {} }
        for _, item in ipairs(items) do
            if type(item) == 'table' and type(item.name) == 'string' then
                local famille = item.kind == 'vehicule' and parFamille.vehicles or parFamille.weapons
                famille[#famille + 1] = item.name
            end
        end
        local photos = {}
        if GetResourceState('gf_thumbs') == 'started' then
            for famille, noms in pairs(parFamille) do
                if #noms > 0 then
                    local ok, resultat = pcall(function() return exports.gf_thumbs:Get(famille, noms) end)
                    if ok and type(resultat) == 'table' then
                        for nom, url in pairs(resultat) do photos[nom] = url end
                    end
                end
            end
        end
        suite(photos)
    end)
end

-- Les miniatures restent côté client. Charger uniquement les deux armes de la fiche ouverte.
RegisterNUICallback('hubProfilePhotos', function(data, cb)
    repondre(cb)
    if type(data) ~= 'table' or type(data.weapons) ~= 'table' or #data.weapons > 2 then return end
    avecPhotos(data.weapons, function(photos)
        SendNUIMessage({ type = 'profilePhotos', data = { request = data.request, photos = photos } })
    end)
end)

RegisterNetEvent('gf_lobby:profileResult', function(data)
    SendNUIMessage({ type = 'hubProfile', data = data })
end)

local TYPES = {
    leaderboard = 'hubLeaderboard', friends = 'hubFriends', search = 'hubSearch', error = 'hubError',
    economy = 'hubEconomy', crateResult = 'hubCrateResult',
    boutique = 'hubBoutique', boutiqueResult = 'hubBoutiqueResult',
}
RegisterNetEvent('gf_stats:hub', function(kind, donnees, recu)
    if kind == 'crates' and type(donnees) == 'table' then
        local items = {}
        for _, caisse in ipairs(donnees) do
            for _, item in ipairs(type(caisse) == 'table' and type(caisse.items) == 'table' and caisse.items or {}) do
                items[#items + 1] = item
            end
        end
        return avecPhotos(items, function(photos)
            SendNUIMessage({ type = 'hubCrates', data = { crates = donnees, photos = photos } })
        end)
    end
    if kind == 'boutique' and type(donnees) == 'table' and type(donnees.packs) == 'table' then
        -- Chaque pack porte son contenu (name d'arme ou modèle de véhicule) :
        -- il sert à chercher la photo, puis ne part pas au client.
        local items = {}
        for _, pack in ipairs(donnees.packs) do
            if type(pack) == 'table' and type(pack.content) == 'table' then
                items[#items + 1] = {
                    kind = pack.kind,
                    name = pack.kind == 'vehicule' and pack.content.model or pack.content.name,
                }
            end
        end
        return avecPhotos(items, function(photos)
            for _, pack in ipairs(donnees.packs) do
                if type(pack) == 'table' and type(pack.content) == 'table' then
                    pack.photo = photos[pack.kind == 'vehicule' and pack.content.model or pack.content.name]
                    pack.content = nil
                end
            end
            SendNUIMessage({ type = 'hubBoutique', data = donnees })
        end)
    end
    local cible = TYPES[kind]
    if cible then
        if type(recu) == 'number' and type(donnees) == 'table' then donnees.receipt = recu end
        SendNUIMessage({ type = cible, data = donnees })
    end
end)

-- Pass de combat : gf_pass répond par gf_pass:hub (kind, données). Les photos
-- des armes et véhicules des 60 récompenses sont ajoutées avant l'envoi. gf_thumbs
-- les range par nom GTA (armes, champ `gta`) ou par modèle (véhicules) : la page
-- les reçoit indexées par identifiant de récompense, comme pass.js les lit.
RegisterNetEvent('gf_pass:hub', function(kind, donnees, recu)
    if kind == 'pass' and type(donnees) == 'table' then
        local items = {}
        for _, recompense in ipairs(type(donnees.rewards) == 'table' and donnees.rewards or {}) do
            if type(recompense) == 'table' and (recompense.kind == 'arme' or recompense.kind == 'vehicule')
                and type(recompense.id) == 'string' then
                items[#items + 1] = { id = recompense.id, name = recompense.gta or recompense.id, kind = recompense.kind }
            end
        end
        return avecPhotos(items, function(photos)
            local parId = {}
            for _, item in ipairs(items) do parId[item.id] = photos[item.name] end
            SendNUIMessage({ type = 'hubPass', data = { pass = donnees, photos = parId } })
        end)
    end
    local cible = kind == 'claim' and 'hubClaim'
        or kind == 'premium' and 'hubPremium'
        or kind == 'error' and 'hubError'
    if cible then
        if type(recu) == 'number' and type(donnees) == 'table' then donnees.receipt = recu end
        SendNUIMessage({ type = cible, data = donnees })
    end
end)
