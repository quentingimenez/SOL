-- =============================================================================
--  gf_screen - SERVEUR
--  Visionnage discret de l'écran d'un joueur par un administrateur : la cible
--  n'est jamais prévenue. Aucune image n'est stockée côté serveur : elle est
--  relayée au seul administrateur qui regarde, sous limite de débit.
-- =============================================================================

local core = exports.gf_core
local flux = GFScreenFlux
local numeroVue = GetGameTimer() % 2147483647

-- Clés exactes de la table meta acceptée (ni plus, ni moins).
local META_KEYS = {
    hp = true, armour = true, weapon = true, clip = true, ammo = true,
    mode = true, vehicle = true, speed = true, w = true, h = true,
}
local META_COUNT = 10

local V = GfVisites
local vues, captures = {}, {} -- une vue et une capture au plus par compte

local function reply(src, msg)
    if src == 0 then
        print('[gf_screen] ' .. msg)
    else
        core:Notify(src, msg)
    end
end

-- Droits : un refus ne produit RIEN d'autre que la notification d'origine.
local function estAdmin(src, cible)
    if src == 0 then return true end
    local ok, admin = pcall(function() return core:Peut(src, 'screen', cible) end)
    return ok and admin == true
end

local function nombreFini(valeur)
    if type(valeur) ~= 'number' then return false end
    if valeur ~= valeur then return false end
    return valeur ~= math.huge and valeur ~= -math.huge
end

-- Entier au sens mathématique : 50.0 passe, 50.5 est refusé.
local function entier(valeur, min, max)
    if not nombreFini(valeur) or valeur % 1 ~= 0 then return nil end
    if valeur < min or valeur > max then return nil end
    return math.floor(valeur)
end

-- Méta strictement validée : table invalide ou incomplète → nil (non bloquant).
local function metaValide(meta)
    if type(meta) ~= 'table' then return nil end
    local count = 0
    for key in pairs(meta) do
        if not META_KEYS[key] then return nil end
        count = count + 1
    end
    if count ~= META_COUNT then return nil end

    local hp = entier(meta.hp, 0, 100)
    local armour = entier(meta.armour, 0, 100)
    local clip = entier(meta.clip, 0, 9999)
    local ammo = entier(meta.ammo, 0, 9999)
    local w = entier(meta.w, 1, 4096)
    local h = entier(meta.h, 1, 4096)
    if not hp or not armour or not clip or not ammo or not w or not h then return nil end
    if type(meta.weapon) ~= 'string' or type(meta.mode) ~= 'string' then return nil end
    if type(meta.vehicle) ~= 'boolean' then return nil end
    if not nombreFini(meta.speed) or meta.speed < 0 or meta.speed > 999 then return nil end

    return {
        hp = hp, armour = armour, clip = clip, ammo = ammo,
        weapon = meta.weapon:sub(1, 32), mode = meta.mode:sub(1, 16),
        vehicle = meta.vehicle, speed = meta.speed, w = w, h = h,
    }
end

-- Le registre peut être brièvement indisponible sans s'arrêter. Couper
-- immédiatement le relais et garder uniquement les ordres d'arrêt à livrer.
local fins = {}
local function fermer(v, evenement, session)
    if v.presente() then
        TriggerClientEvent(evenement, v.route, session)
        return true
    end
    if V.contact(v.route) == v then
        fins[v] = fins[v] or {}
        fins[v][evenement] = session
    end
    return false
end

local function terminer()
    for v, ordres in pairs(fins) do
        if V.contact(v.route) ~= v or not GetPlayerName(v.route) then
            fins[v] = nil
        elseif v.presente() then
            for evenement, session in pairs(ordres) do TriggerClientEvent(evenement, v.route, session) end
            fins[v] = nil
        end
    end
end

-- Invalider les deux index avant de prévenir les seules visites encore présentes.
local function stop(vue, message, silencieux)
    if not vue or vues[vue.admin.compte] ~= vue then return end
    local admin, joueur = vue.admin, vue.joueur
    vues[admin.compte] = nil
    if captures[joueur.compte] == vue then captures[joueur.compte] = nil end
    fermer(joueur, 'gf_screen:captureStop', vue.session)
    if fermer(admin, 'gf_screen:viewStop', vue.session) then
        if not silencieux and GetPlayerName(admin.route) then reply(admin.route, message or 'Écran arrêté.') end
    end
end

local function active(vue)
    return vue and vue.admin.presente() and vue.joueur.presente()
end

local function vueDe(src)
    local admin = V.contact(tonumber(src))
    local vue = admin and vues[admin.compte]
    if vue and vue.admin == admin then return vue end
end

-- Un clic tardif ne peut arrêter ni une autre vue ni celle d'un autre admin.
RegisterNetEvent('gf_screen:quitter', function(session)
    local vue = vueDe(source)
    if vue and vue.session == session and vue.admin.presente() then stop(vue) end
end)

-- Après une perte, le lecteur peut demander une nouvelle référence VP8.
-- Ne jamais retransmettre de données de l'admin ni relancer la capture.
RegisterNetEvent('gf_screen:cle', function(session, revision)
    local vue = vueDe(source)
    if not vue or vue.session ~= session or vue.revision ~= revision or not active(vue) then return end
    local now = GetGameTimer()
    if now - vue.startedAt >= Config.MaxSeconds * 1000 or now < (vue.prochaineCle or 0) then return end
    vue.prochaineCle = now + 1000
    TriggerClientEvent('gf_screen:cle', vue.joueur.route, { session = vue.session, revision = vue.revision })
end)

-- Une révision identifie l'encodeur actif. La session et son échéance ne
-- changent pas lorsque l'administrateur règle la qualité de la même vue.
local function configurer(etat, preset)
    etat.preset = preset
    etat.revision = etat.revision + 1
    local bps = flux.debit(tonumber(GetConvar('rateLimiter_latentEventFlood_rate', '150')))
    etat.reserve = flux.reserve(GetGameTimer(), Config.Presets[preset].fps, bps)
    TriggerClientEvent('gf_screen:captureStart', etat.joueur.route, {
        session = etat.session, revision = etat.revision, preset = preset, bps = bps,
    })
end

local function demarrerVue(admin, joueur, nom, preset)
    numeroVue = numeroVue % 2147483647 + 1
    local etat = { admin = admin, joueur = joueur, startedAt = GetGameTimer(), session = numeroVue, revision = 0 }
    vues[admin.compte], captures[joueur.compte] = etat, etat
    configurer(etat, preset)
    local src = admin.route
    TriggerClientEvent('gf_screen:viewStart', src, {
        target = joueur.uid, name = nom, preset = preset, session = etat.session,
    })
    reply(src, ('Écran de %s (%s). Tape screen pour arrêter.'):format(nom, preset))
    if GetResourceState('gf_admin') == 'started' then
        pcall(function() exports.gf_admin:LogAction(src, 'screen', joueur.route, 'qualite=' .. preset) end)
    end
end

-- La première vérification des droits peut déjà attendre la base.
RegisterCommand('screen', function(src, args)
    if src == 0 then reply(src, 'Commande à utiliser en jeu.') return end
    if GetResourceState('gf_db') ~= 'started' then return end
    local admin, joueur = V.lire(src), V.chercher(tonumber(args[1]))
    if not admin then return end
    local nom = joueur and GetPlayerName(joueur.route)
    local initiale, demande, registre = vues[admin.compte], {}, vues
    admin.demande = demande
    local function depassee()
        return registre ~= vues or admin.demande ~= demande or vues[admin.compte] ~= initiale
            or not admin.presente() or (joueur and not joueur.presente())
    end
    local autorise = estAdmin(src)
    if depassee() then return end
    if not autorise then return core:Notify(src, 'Réservé aux administrateurs.') end
    if args[1] == nil then
        if initiale and initiale.admin == admin then
            stop(initiale)
        else
            reply(src, 'Usage : screen <uid> (ex. screen 12) ; screen seul pour arrêter.')
        end
        return
    end
    local preset = args[2] or Config.DefaultPreset
    if not Config.Presets[preset] then
        reply(src, 'Qualité inconnue : basse, moyenne, haute ou ultra.')
        return
    end
    if not nom then
        reply(src, ('Joueur %s introuvable.'):format(tostring(args[1])))
        return
    end
    if joueur == admin then
        reply(src, 'Tu ne peux pas regarder ton propre écran.')
        return
    end

    autorise = estAdmin(src, joueur.route)
    if depassee() then return end
    if not autorise then reply(src, 'Tu ne peux pas agir sur ce joueur.') return end

    local autre = captures[joueur.compte]
    if autre and autre ~= initiale then
        if active(autre) then
            reply(src, ('%s est déjà regardé par un administrateur.'):format(nom))
            return
        end
        stop(autre, nil, true)
    end
    if initiale then
        if initiale.admin == admin and initiale.joueur == joueur then
            if args[2] ~= nil then configurer(initiale, preset) else stop(initiale) end
            return
        end
        stop(initiale, nil, true)
    end
    demarrerVue(admin, joueur, nom, preset)
end, false)

-- Les lots sont latents dans les deux sens. Un accusé léger permet à la
-- cible de borner les fragments encore en vol, même avec une liaison lente.
RegisterNetEvent('gf_screen:frame', function(payload)
    local src = tonumber(source)
    local joueur = V.contact(src)
    local vue = joueur and captures[joueur.compte]
    if not vue or vue.joueur ~= joueur or type(payload) ~= 'table' then return end
    if payload.session ~= vue.session or payload.revision ~= vue.revision
        or not flux.sequence(payload.seq) or not active(vue) then return end
    local now = GetGameTimer()
    if now - vue.startedAt >= Config.MaxSeconds * 1000 then return end
    local frames, octets = flux.valider(payload.frames)
    if not frames then return end
    -- Champ facultatif du trajet montant, jamais relayé au spectateur.
    local complement = payload.complement
    if complement ~= nil and (type(complement) ~= 'string'
        or #complement ~= flux.complement(octets)) then return end
    local relayer, accuser = flux.accepter(vue.reserve, now, #frames, flux.fragments(octets))
    if not accuser then return end
    TriggerClientEvent('gf_screen:ack', src, {
        session = vue.session, revision = vue.revision, seq = payload.seq,
    })
    if not relayer then return end
    TriggerLatentClientEvent('gf_screen:frame', vue.admin.route, Config.ForwardBps, {
        session = vue.session, revision = vue.revision, seq = payload.seq,
        frames = frames, meta = metaValide(payload.meta), preset = vue.preset,
    })
end)

-- Les droits peuvent changer pendant une vue ou pendant leur relecture.
local function suivre(vue)
    local admin, cible = vue.admin.route, vue.joueur.route
    if not GetPlayerName(admin) or not vue.admin.presente() then
        stop(vue, nil, true)
    elseif not GetPlayerName(cible) or not vue.joueur.presente() then
        stop(vue, 'Le joueur a quitté le serveur : écran arrêté.')
    elseif GetGameTimer() - vue.startedAt >= Config.MaxSeconds * 1000 then
        stop(vue, 'Durée maximale atteinte : écran arrêté.')
    elseif not estAdmin(admin, cible) or not active(vue) then
        stop(vue, 'Autorisation retirée : écran arrêté.')
    end
end

CreateThread(function()
    while true do
        terminer()
        local enCours = {}
        for _, vue in pairs(vues) do enCours[#enCours + 1] = vue end
        for _, vue in ipairs(enCours) do
            if vues[vue.admin.compte] == vue then suivre(vue) end
        end
        Wait(1000)
    end
end)

V.auRetrait(function(v)
    fins[v] = nil
    local vue, capture = vues[v.compte], captures[v.compte]
    if vue and vue.admin == v then stop(vue, nil, true) end
    if capture and capture.joueur == v then stop(capture, 'Le joueur a quitté le serveur : écran arrêté.') end
end)

AddEventHandler('playerDropped', function() V.depart(tonumber(source)) end)

AddEventHandler('onResourceStop', function(nom)
    if nom ~= 'gf_db' then return end
    -- Sans registre, ne transmettre aucune référence de vue ou de joueur.
    TriggerClientEvent('gf_screen:fermerVues', -1)
    vues, captures, fins = {}, {}, {}
end)
