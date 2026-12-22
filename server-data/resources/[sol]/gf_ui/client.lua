-- =============================================================================
--  gf_ui - CLIENT
--  Reçoit les événements du serveur et les transmet à la page HTML (NUI).
--
--  Événements utilisables par les autres ressources (TriggerClientEvent) :
--    gf_ui:hud        (data | nil)   { title, subtitle, timer, badge{text,color},
--                                      left{label,value,sub,color}, right{...} }
--    gf_ui:announce   (data)         { title, subtitle, duration }
--    gf_ui:notify     (data)         { text, level, title, duration, clovers, mult, reason }
--                                      clovers (entier) : carte « +N trèfles »
--    gf_ui:killfeed   (entry)        { killer, killerTeam, victim, victimTeam, weapon }
--    gf_ui:scoreboard (data | nil)   { title, columns{}, rows{ {cells{}, color} } }
--
--  Événement local gf_ui:hudMessage(msg) : chaque message NUI déjà envoyé à la
--  page, dans le même ordre (capture de la killcam vidéo).
--  Export GetHudState : derniers états hud, vitals, items, weapons et scoreboard,
--  et photos d'armes connues (nom -> url).
--  Exports GetPrefs / SetPref et événement local gf_ui:prefsChanged(prefs) :
--  préférences d'affichage du joueur (prefs.lua), réglées dans le lobby.
-- =============================================================================

-- ------------------------------------------------------------------ Calques NUI
-- Protocole : les autres ressources poussent/retirent leur nom dans la pile
-- avec les exports PushLayer / PopLayer au lieu d'émettre l'ancien événement
-- d'overlay du lobby.
-- Tout changement effectif est annoncé par gf_ui:layersChanged(count, top) ;
-- un calque resté empilé lors de l'arrêt de sa ressource est retiré automatiquement.

local layers = Layers.new()

exports('PushLayer', function(nom)
    local changed = layers:push(nom)
    if changed then TriggerEvent('gf_ui:layersChanged', layers:count(), layers:top()) end
    return changed
end)

exports('PopLayer', function(nom)
    local changed = layers:pop(nom)
    if changed then TriggerEvent('gf_ui:layersChanged', layers:count(), layers:top()) end
    return changed
end)

-- Lecture seule de la pile, pour la passerelle de test NUI (T5).
exports('GetLayers', function()
    return { count = layers:count(), top = layers:top() }
end)

AddEventHandler('onClientResourceStop', function(resource)
    if layers:pop(resource) then
        TriggerEvent('gf_ui:layersChanged', layers:count(), layers:top())
    end
end)

-- ------------------------------------------------------- Préférences d'affichage
-- Ce que le joueur choisit de voir en combat (prefs.lua), réglé dans les
-- Paramètres du lobby. Gardé sur le poste (KVP), pas sur le serveur : un
-- réglage d'affichage ne regarde que cet écran.
--   export GetPrefs()           -> copie des préférences ;
--   export SetPref(cle, valeur) -> préférences à jour, ou nil si refusé ;
--   événement local gf_ui:prefsChanged(prefs) à chaque changement accepté.
local KVP_PREFS = 'gf_ui:prefs'

local function lirePrefs()
    local texte = GetResourceKvpString(KVP_PREFS)
    if type(texte) ~= 'string' or texte == '' then return GFPrefs.normaliser(nil) end
    local ok, valeur = pcall(json.decode, texte)
    return GFPrefs.normaliser(ok and valeur or nil)
end

local prefs = lirePrefs()

exports('GetPrefs', function()
    return GFPrefs.normaliser(prefs)
end)

exports('SetPref', function(cle, valeur)
    local nouvelles = GFPrefs.definir(prefs, cle, valeur)
    if not nouvelles then return nil end
    prefs = nouvelles
    SetResourceKvp(KVP_PREFS, json.encode(prefs))
    SendNUIMessage({ type = 'prefs', data = GFPrefs.normaliser(prefs) })
    TriggerEvent('gf_ui:prefsChanged', GFPrefs.normaliser(prefs))
    return GFPrefs.normaliser(prefs)
end)

-- La page demande les préférences à son chargement : un message envoyé avant
-- qu'elle n'écoute serait perdu.
RegisterNUICallback('prefs', function(_, cb)
    cb(GFPrefs.normaliser(prefs))
end)

-- ---------------------------------------------------------------- État du HUD
-- Derniers messages de chaque calque, rendus à la capture de la killcam par
-- l'export GetHudState.
local hudState = {
    hud = nil,
    vitals = nil,
    items = nil,
    weapons = nil,
    scoreboard = nil,
}
-- Photos d'armes reçues de gf_thumbs : nom -> url.
local hudPhotos = {}

-- Envoie un message à la page, puis le relaie aux ressources locales. L'ordre
-- compte : la page et la capture de killcam voient les mêmes messages.
local function afficher(msg)
    SendNUIMessage(msg)
    TriggerEvent('gf_ui:hudMessage', msg)
end

-- Le repère frontend.xml peut sous-estimer la largeur du radar en 4:3
-- étiré. Calculer aussi la largeur visible à partir du ratio choisi en jeu.
local suiviRadio

local function ancrerRadio()
    if not suiviRadio then return end
    SetScriptGfxAlign(string.byte('L'), string.byte('B'))
    local x, y = GetScriptGfxPosition(-0.0045 + 0.150, 0.002)
    ResetScriptGfxAlign()
    local marge = (1.0 - GetSafeZoneSize()) * 0.5
    local ratio = GetAspectRatio(false)
    if ratio > 0 then x = math.max(x, marge + 0.25 / ratio) end
    -- Le fond de la carte s'arrête au-dessus des jauges GTA masquées.
    y = math.min(y, 1.0 - marge - 0.018)
    if x ~= suiviRadio.x or y ~= suiviRadio.y then
        suiviRadio.x, suiviRadio.y = x, y
        SendNUIMessage({ type = 'radio_anchor', x = x, y = y })
    end
    SetTimeout(500, suiviRadio.rappel)
end

AddEventHandler('gf_ui:radio', function(data)
    if data.team ~= 'A' and data.team ~= 'B' then
        suiviRadio = nil
    elseif not suiviRadio then
        local session = {}
        suiviRadio = session
        session.rappel = function()
            if suiviRadio == session then ancrerRadio() end
        end
        ancrerRadio()
    end
    SendNUIMessage({ type = 'radio', data = data })
end)

-- Copie superficielle : chaque appel rend une table neuve, les valeurs peuvent
-- rester les mêmes références.
exports('GetHudState', function()
    local photos = {}
    for nom, url in pairs(hudPhotos) do photos[nom] = url end
    return {
        hud = hudState.hud,
        vitals = hudState.vitals,
        items = hudState.items,
        weapons = hudState.weapons,
        scoreboard = hudState.scoreboard,
        photos = photos,
    }
end)

local WEAPON_LABELS = {
    WEAPON_PISTOL = 'Pistolet', WEAPON_PISTOL50 = 'Pistolet .50', WEAPON_COMBATPISTOL = 'Pistolet de combat',
    WEAPON_APPISTOL = 'Pistolet AP', WEAPON_HEAVYPISTOL = 'Pistolet lourd', WEAPON_REVOLVER = 'Revolver',
    WEAPON_MICROSMG = 'Micro SMG', WEAPON_SMG = 'SMG', WEAPON_COMBATPDW = 'PDW',
    WEAPON_ASSAULTRIFLE = 'Fusil d\'assaut', WEAPON_CARBINERIFLE = 'Carabine', WEAPON_SPECIALCARBINE = 'Carabine spéciale',
    WEAPON_BULLPUPRIFLE = 'Fusil bullpup', WEAPON_ADVANCEDRIFLE = 'Fusil avancé', WEAPON_COMPACTRIFLE = 'Fusil compact',
    WEAPON_PUMPSHOTGUN = 'Fusil à pompe', WEAPON_SAWNOFFSHOTGUN = 'Canon scié', WEAPON_ASSAULTSHOTGUN = 'Fusil à pompe d\'assaut',
    WEAPON_SNIPERRIFLE = 'Sniper', WEAPON_HEAVYSNIPER = 'Sniper lourd', WEAPON_MARKSMANRIFLE = 'Fusil de précision',
    WEAPON_MG = 'Mitrailleuse', WEAPON_COMBATMG = 'Mitrailleuse de combat',
    WEAPON_GRENADE = 'Grenade', WEAPON_KNIFE = 'Couteau', WEAPON_UNARMED = 'Poings',
}

local labels = {}
for name, label in pairs(WEAPON_LABELS) do
    local h = joaat(name)
    labels[h] = label
    labels[h & 0xFFFFFFFF] = label
    if h > 0x7FFFFFFF then labels[h - 0x100000000] = label end
end

RegisterNetEvent('gf_ui:hud', function(d)
    hudState.hud = d
    afficher({ type = 'hud', data = d })
end)

RegisterNetEvent('gf_ui:announce', function(d)
    afficher({ type = 'announce', data = d })
end)

-- Notifications (toasts en haut à gauche, hors HUD / killfeed / minimap)
RegisterNetEvent('gf_ui:notify', function(d)
    if type(d) ~= 'table' or type(d.text) ~= 'string' or d.text == '' then return end

    local text = d.text
    if #text > 300 then text = text:sub(1, 300) end

    local level = d.level
    if level ~= 'info' and level ~= 'success' and level ~= 'error' then level = 'info' end

    local title = type(d.title) == 'string' and d.title or 'SOL PVP'
    if #title > 40 then title = title:sub(1, 40) end

    local duration = type(d.duration) == 'number' and d.duration or 5000
    if duration < 1500 then duration = 1500 elseif duration > 15000 then duration = 15000 end

    -- Trèfles gagnés : montant entier borné, multiplicateur et motif facultatifs.
    local clovers = type(d.clovers) == 'number' and math.tointeger(d.clovers) or nil
    if clovers and (clovers < 1 or clovers > 1000000) then clovers = nil end
    local mult = type(d.mult) == 'number' and d.mult > 1 and d.mult <= 100 and d.mult or nil
    local reason = type(d.reason) == 'string' and d.reason:sub(1, 80) or nil

    afficher({ type = 'notify', data = {
        text = text,
        level = level,
        title = title,
        duration = duration,
        clovers = clovers,
        mult = clovers and mult or nil,
        reason = clovers and reason or nil,
    } })
end)

-- Touché : chiffre de dégâts + marqueur + son
RegisterNetEvent('gf_ui:hit', function(d)
    afficher({ type = 'hit', data = d })
end)

-- Kill : son + message (DOUBLÉ, TRIPLÉ, ...)
RegisterNetEvent('gf_ui:kill', function(d)
    afficher({ type = 'kill', data = d })
end)

-- ---------------------------------------------------------------- Choix des armes
-- data = { title, weapons = { {id,label,category} }, selected = {id,id}, count, seconds }
local loadoutFocus = false
local requestWeaponPhotos
local currentLoadout

local function releaseLoadoutFocus()
    if loadoutFocus then
        loadoutFocus = false
        SetNuiFocus(false, false)
    end
end

-- Familles de coloris du menu Échap (gf_menu/html/data/coloris.json, dans ses
-- files) : la grille réunit les couleurs d'une même arme (html/loadout.js).
local coloris = nil
local function lireColoris()
    if coloris then return coloris end
    local ok, data = pcall(function() return json.decode(LoadResourceFile('gf_menu', 'html/data/coloris.json') or '') end)
    coloris = ok and type(data) == 'table' and data or {}
    return coloris
end

RegisterNetEvent('gf_ui:loadout_open', function(d)
    -- Libérer le lecteur avant de donner le focus à la sélection, sans attendre le spawn.
    TriggerEvent('gf_ui:beforeLoadout')
    if type(d) == 'table' then d.coloris = lireColoris() end
    loadoutFocus = true
    SetNuiFocus(true, true)
    SetNuiFocusKeepInput(false)
    currentLoadout = type(d) == 'table' and d.weapons or nil
    SendNUIMessage({ type = 'loadout_open', data = d })
    requestWeaponPhotos(currentLoadout)
end)

RegisterNetEvent('gf_ui:loadout_close', function()
    releaseLoadoutFocus()
    currentLoadout = nil
    SendNUIMessage({ type = 'loadout_close' })
end)

-- Chaque changement de sélection est envoyé au serveur (il valide)
RegisterNUICallback('loadout', function(d, cb)
    TriggerServerEvent('gf:loadoutChosen', d.ids)
    cb({ ok = true })
end)

-- Bouton « Valider » : on rend la main au joueur, le choix reste enregistré
RegisterNUICallback('loadout_done', function(_, cb)
    releaseLoadoutFocus()
    cb({ ok = true })
end)

-- Affiche le classement pendant X ms (fin de partie)
RegisterNetEvent('gf_ui:scoreboard_show', function(ms)
    afficher({ type = 'scoreboard_visible', visible = true })
    SetTimeout(ms or 8000, function()
        afficher({ type = 'scoreboard_visible', visible = false })
    end)
end)

RegisterNetEvent('gf_ui:killfeed', function(e)
    if not e then
        afficher({ type = 'killfeed_clear' })
        return
    end
    local me = GetPlayerName(PlayerId())
    e.weaponLabel = e.weapon and labels[e.weapon] or nil
    e.involvesMe = (e.killer == me) or (e.victim == me)
    afficher({ type = 'killfeed', data = e })
end)

RegisterNetEvent('gf_ui:scoreboard', function(d)
    hudState.scoreboard = d
    afficher({ type = 'scoreboard', data = d })
end)

-- Classement : maintenir la touche (TAB par défaut, modifiable dans
-- Paramètres > Raccourcis clavier > FiveM). TAB est libre ici : gf_core coupe
-- déjà en permanence le contrôle GTA de la roue d'armes (37).
-- L'événement local gf_ui:scoreboardOpen(ouvert) prévient le mode de jeu (gf_redzone).
local classementOuvert = false
RegisterCommand('+gf_scoreboard', function()
    if classementOuvert then return end
    classementOuvert = true
    CreateThread(function()
        while classementOuvert do
            if hudState.scoreboard and hudState.scoreboard.total then
                if IsControlJustPressed(0, 10) then
                    afficher({ type = 'scoreboard_scroll', direction = -1 })
                elseif IsControlJustPressed(0, 11) then
                    afficher({ type = 'scoreboard_scroll', direction = 1 })
                end
            end
            Wait(0)
        end
    end)
    afficher({ type = 'scoreboard_visible', visible = true })
    TriggerEvent('gf_ui:scoreboardOpen', true)
end, false)
RegisterCommand('-gf_scoreboard', function()
    classementOuvert = false
    afficher({ type = 'scoreboard_visible', visible = false })
    TriggerEvent('gf_ui:scoreboardOpen', false)
end, false)
RegisterKeyMapping('+gf_scoreboard', 'SOL PVP : afficher le classement', 'keyboard', 'TAB')

-- Résultat du match, conservé à l'écran jusqu'au changement de mode.
RegisterNetEvent('gf_ui:match_results', function(data)
    SendNUIMessage({ type = 'match_results', data = data })
end)


-- Objets de soin affichés sous les barres (envoyés par le mode de jeu, ex. gf_attack)
-- list = { { id, key, label, count }, ... } ou nil pour masquer
AddEventHandler('gf_ui:items', function(list)
    hudState.items = list
    afficher({ type = 'items', data = list })
end)

-- HUD des armes en bas à droite (envoyé par gf_core)
-- list = { { key, name, label, clip, clipMax, active }, ... } ou nil pour masquer
local weaponPhotoRequests = {}
local currentWeapons = nil

requestWeaponPhotos = function(list)
    if type(list) ~= 'table' then return end
    local names
    for _, weapon in ipairs(list) do
        local name = weapon.name
        if type(name) == 'string' and not weaponPhotoRequests[name] and name:match('^[%w_]+$') then
            if not names then
                if GetResourceState('gf_thumbs') ~= 'started' then return end
                names = {}
            end
            weaponPhotoRequests[name] = true
            names[#names + 1] = name
        end
    end
    if not names then return end
    CreateThread(function()
        local ok, photos = pcall(function() return exports.gf_thumbs:Get('weapons', names) end)
        if not ok or type(photos) ~= 'table' then
            for _, name in ipairs(names) do weaponPhotoRequests[name] = nil end
            return
        end
        for nom, url in pairs(photos) do hudPhotos[nom] = url or nil end
        afficher({ type = 'weapon_photos', data = photos })
    end)
end

AddEventHandler('gf_ui:weapons', function(list)
    currentWeapons = list
    hudState.weapons = list
    afficher({ type = 'weapons', data = list })
    requestWeaponPhotos(list)
end)

RegisterNetEvent('gf_thumbs:updated', function(kind, name)
    if kind ~= 'weapons' or type(name) ~= 'string' then return end
    weaponPhotoRequests[name] = nil
    -- L'autre ressource vide son cache pour ce même événement.
    SetTimeout(50, function()
        requestWeaponPhotos(currentWeapons)
        requestWeaponPhotos(currentLoadout)
    end)
end)

-- ---------------------------------------------------------------- Minimap sans barres GTA
-- Les barres vie (verte) / armure (bleue) de GTA sous la minimap font doublon avec
-- notre HUD : le mode « 3 » du scaleform minimap les masque. GTA le réinitialise
-- parfois (respawn, changement de taille), d'où l'envoi à chaque image.
-- La grande carte (radar étendu) reste fermée : GTA l'ouvre avec la touche Z,
-- qui ne sert plus au classement, et la laissait parfois ouverte après la
-- bascule de démarrage (carte géante en bas à gauche).
CreateThread(function()
    local minimap = RequestScaleformMovie('minimap')
    while not HasScaleformMovieLoaded(minimap) do Wait(0) end
    -- bascule grande carte / petite carte pour forcer le scaleform à se réinitialiser
    SetRadarBigmapEnabled(true, false)
    Wait(0)
    SetRadarBigmapEnabled(false, false)
    while true do
        if IsBigmapActive() then SetBigmapActive(false, false) end
        BeginScaleformMovieMethod(minimap, 'SETUP_HEALTH_ARMOUR')
        ScaleformMovieMethodAddParamInt(3)
        EndScaleformMovieMethod()
        Wait(0)
    end
end)

-- ---------------------------------------------------------------- Vie et kevlar
-- Barres en bas au centre, dans les modes de jeu (pas au lobby).
-- Vie d'un joueur GTA : 100 = mort, 200 = pleine -> affichée de 0 à 100.
CreateThread(function()
    local lastH, lastA, shown = -1, -1, false
    while true do
        local ped = PlayerPedId()
        local mode = LocalPlayer.state.gf_mode
        local visible = mode and mode ~= 'lobby' and IsEntityVisible(ped)
        if visible then
            local maxH = GetEntityMaxHealth(ped)
            local h = IsEntityDead(ped) and 0 or math.floor((GetEntityHealth(ped) - 100) / math.max(maxH - 100, 1) * 100 + 0.5)
            local a = GetPedArmour(ped)
            h = math.max(0, math.min(100, h))
            if h ~= lastH or a ~= lastA or not shown then
                hudState.vitals = { health = h, armour = a }
                afficher({ type = 'vitals', data = hudState.vitals })
                lastH, lastA, shown = h, a, true
            end
            Wait(50)
        else
            if shown then
                hudState.vitals = nil
                afficher({ type = 'vitals', data = nil })
                shown, lastH, lastA = false, -1, -1
            end
            Wait(250)
        end
    end
end)
