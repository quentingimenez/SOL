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

local Watching = {} -- [admin] = vue, durée et budget du relais
local Viewer = {}   -- [cible] = admin
local Demandes = {} -- dernière commande par joueur, même pendant la vérification des droits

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

-- Cible connectée : GetPlayerName est vérifié avant toute action.
local function cibleValide(args)
    local cible = tonumber(args[1])
    if not flux.identifiant(cible) then return nil, nil end
    local nom = GetPlayerName(cible)
    if not nom then return nil, nil end
    return cible, nom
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

-- Arrêt complet d'une vue. silencieux = vrai lors d'un changement de cible ou
-- d'un départ d'administrateur : aucun reply, mais les events partent quand même.
local function stop(admin, message, silencieux)
    local etat = Watching[admin]
    if not etat then return end
    local cible = etat.target
    TriggerClientEvent('gf_screen:captureStop', cible, etat.session)
    TriggerClientEvent('gf_screen:viewStop', admin, etat.session)
    Watching[admin] = nil
    if Viewer[cible] == admin then Viewer[cible] = nil end

    if not silencieux and GetPlayerName(admin) ~= nil then
        reply(admin, message or 'Écran arrêté.')
    end
end

-- Un clic tardif ne peut arrêter ni une autre vue ni celle d'un autre admin.
RegisterNetEvent('gf_screen:quitter', function(session)
    local src = source
    local etat = Watching[src]
    if etat and etat.session == session then stop(src) end
end)

-- Après une perte, le lecteur peut demander une nouvelle référence VP8.
-- Ne jamais retransmettre de données de l'admin ni relancer la capture.
RegisterNetEvent('gf_screen:cle', function(session, revision)
    local vue = Watching[source]
    if not vue or vue.session ~= session or vue.revision ~= revision then return end
    local now = GetGameTimer()
    if now - vue.startedAt >= Config.MaxSeconds * 1000 or now < (vue.prochaineCle or 0) then return end
    vue.prochaineCle = now + 1000
    TriggerClientEvent('gf_screen:cle', vue.target, { session = vue.session, revision = vue.revision })
end)

-- Une révision identifie l'encodeur actif. La session et son échéance ne
-- changent pas lorsque l'administrateur règle la qualité de la même vue.
local function configurer(etat, preset)
    etat.preset = preset
    etat.revision = etat.revision + 1
    local bps = flux.debit(tonumber(GetConvar('rateLimiter_latentEventFlood_rate', '150')))
    etat.reserve = flux.reserve(GetGameTimer(), Config.Presets[preset].fps, bps)
    TriggerClientEvent('gf_screen:captureStart', etat.target, {
        session = etat.session, revision = etat.revision, preset = preset, bps = bps,
    })
end

local function demarrerVue(src, cible, nom, preset)
    numeroVue = numeroVue % 2147483647 + 1
    local etat = { target = cible, startedAt = GetGameTimer(), session = numeroVue, revision = 0 }
    Watching[src] = etat
    Viewer[cible] = src
    configurer(etat, preset)
    TriggerClientEvent('gf_screen:viewStart', src, {
        target = cible, name = nom, preset = preset, session = etat.session,
    })
    reply(src, ('Écran de %s (%s). Tape screen pour arrêter.'):format(nom, preset))
    if GetResourceState('gf_admin') == 'started' then
        pcall(function() exports.gf_admin:LogAction(src, 'screen', cible, 'qualite=' .. preset) end)
    end
end

-- screen <id> [basse|moyenne|haute|ultra] : ouvre une vue ; screen seul : arrête la vue.
RegisterCommand('screen', function(src, args)
    -- Chaque lecture du rôle peut attendre la base. Un clic sur Quitter
    -- ou un changement de vue intervenu entre-temps doit rester prioritaire.
    local initiale, demande = Watching[src], {}
    Demandes[src] = demande
    local function depassee()
        return Demandes[src] ~= demande or Watching[src] ~= initiale
    end
    if not estAdmin(src) then
        core:Notify(src, 'Réservé aux administrateurs.')
        return
    end
    if depassee() then return end
    if src == 0 then
        reply(src, 'Commande à utiliser en jeu.')
        return
    end

    if args[1] == nil then
        if Watching[src] then
            stop(src)
        else
            reply(src, 'Usage : screen <id> (ex. screen 12) ; screen seul pour arrêter.')
        end
        return
    end

    -- Validation du préréglage avant toute modification d'état.
    local preset = args[2] or Config.DefaultPreset
    if not Config.Presets[preset] then
        reply(src, 'Qualité inconnue : basse, moyenne, haute ou ultra.')
        return
    end

    local cible, nom = cibleValide(args)
    if not cible then
        reply(src, ('Joueur %s introuvable.'):format(tostring(args[1])))
        return
    end
    if cible == src then
        reply(src, 'Tu ne peux pas regarder ton propre écran.')
        return
    end
    -- Hiérarchie : jamais sur un rôle égal ou supérieur (Peut, avec la cible).
    if not estAdmin(src, cible) then
        reply(src, 'Tu ne peux pas agir sur ce joueur.')
        return
    end
    if depassee() then return end

    -- Deux administrateurs ne peuvent pas regarder la même cible : refus
    -- explicite, sans toucher à la vue déjà en cours.
    if Viewer[cible] ~= nil and Viewer[cible] ~= src then
        reply(src, ('%s est déjà regardé par un administrateur.'):format(nom))
        return
    end

    if Watching[src] then
        local etat = Watching[src]
        if etat.target == cible then
            if args[2] ~= nil then
                -- Même cible, nouvelle qualité : on ne fait que réorienter la capture.
                configurer(etat, preset)
            else
                stop(src) -- même cible sans qualité : arrêt simple
            end
            return
        end
        stop(src, nil, true) -- autre cible : arrêt muet puis nouvelle vue
    end

    demarrerVue(src, cible, nom, preset)
end, false)

-- Les lots sont latents dans les deux sens. Un accusé léger permet à la
-- cible de borner les fragments encore en vol, même avec une liaison lente.
RegisterNetEvent('gf_screen:frame', function(payload)
    local src = source
    local admin = Viewer[src]
    local vue = Watching[admin]
    if not vue or vue.target ~= src or type(payload) ~= 'table' then return end
    if payload.session ~= vue.session or payload.revision ~= vue.revision
        or not flux.sequence(payload.seq) then return end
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
    TriggerLatentClientEvent('gf_screen:frame', admin, Config.ForwardBps, {
        session = vue.session, revision = vue.revision, seq = payload.seq,
        frames = frames, meta = metaValide(payload.meta), preset = vue.preset,
    })
end)

-- Expiration des vues : admin parti, cible partie, durée maximale atteinte.
CreateThread(function()
    while true do
        for admin, etat in pairs(Watching) do
            if GetPlayerName(admin) == nil then
                stop(admin, nil, true) -- nettoyage muet
            elseif GetPlayerName(etat.target) == nil then
                stop(admin, 'Le joueur a quitté le serveur : écran arrêté.')
            elseif GetGameTimer() - etat.startedAt >= Config.MaxSeconds * 1000 then
                stop(admin, 'Durée maximale atteinte : écran arrêté.')
            -- La lecture du rôle dans Peut peut attendre la base.
            -- Au retour, vérifier que l'admin regarde encore la même vue.
            elseif not estAdmin(admin, etat.target) and Watching[admin] == etat then
                stop(admin, 'Autorisation retirée : écran arrêté.')
            end
        end
        Wait(1000)
    end
end)

-- Déconnexion : libère les deux côtés (admin et cible) et les compteurs.
AddEventHandler('playerDropped', function()
    local src = source

    Demandes[src] = nil
    -- Admin parti : captureStop vers sa cible, aucun message, aucun viewStop
    -- inutile vers un joueur déjà déconnecté.
    if Watching[src] then
        local cible = Watching[src].target
        TriggerClientEvent('gf_screen:captureStop', cible, Watching[src].session)
        Watching[src] = nil
        if Viewer[cible] == src then Viewer[cible] = nil end
    end

    -- Cible partie : l'admin est prévenu et sa vue est arrêtée.
    local admin = Viewer[src]
    if admin then
        if Watching[admin] and Watching[admin].target == src then
            TriggerClientEvent('gf_screen:viewStop', admin, Watching[admin].session)
            Watching[admin] = nil
            if GetPlayerName(admin) ~= nil then
                reply(admin, 'Le joueur a quitté le serveur : écran arrêté.')
            end
        end
        Viewer[src] = nil
    end
end)
