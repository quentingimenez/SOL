-- =============================================================================
--  gf_menu - SERVEUR
--  Autorité de l'état affiché dans le menu pause : lecture du mode gf_core et
--  des statistiques gf_stats, puis envoi au client. Aucune donnée ne vient du
--  client : tout part de `source`. Aucun SQL ici : gf_stats seule lit la base.
-- =============================================================================

local RESOURCE = 'gf_menu'

-- La visite détient son cache et ses délais. Une adresse ne désigne
-- jamais l'ancien titulaire quand le moteur l'attribue de nouveau.
local V = GfVisites

local function journaliserRefus(evenement, raison)
    print(('[%s] %s refusé : %s'):format(RESOURCE, evenement, raison))
end

local function assurerSession(src)
    if GetResourceState('gf_db') ~= 'started' then return end
    local v = V.lire(src)
    if v and not v.joinedAt then
        v.joinedAt = GetGameTimer()
        v.etat, v.quitter = {}, {}
    end
    return v
end

-- Version du build déployé : même filtrage que gf_lobby, cette valeur finit
-- dans l'interface. Sans convar, on affiche le libellé de configuration.
local function buildSha()
    local sha = tostring(GetConvar('gf_build_sha', '') or ''):gsub('%s+', '')
    if not sha:match('^[%w._-]+$') then return Config.BuildFallback end
    return sha
end

-- Photo de profil Cfx.re lue dans gf_lobby (cfx_serveur.lua), si démarré.
local function photoCfx(src)
    if GetResourceState('gf_lobby') ~= 'started' then return nil end
    local ok, profil = pcall(function() return exports.gf_lobby:GetCfxProfile(src) end)
    return ok and type(profil) == 'table' and profil.avatar or nil
end

local function actuelle(src, session)
    return session and session.route == src and GetResourceState('gf_db') == 'started' and session.presente()
end

-- Une lecture tardive ne doit pas écraser le cache de la dernière ouverture.
local function lireStats(src, session, courante, callback)
    local maintenant = GetGameTimer()
    local cached = session.cache
    if cached and maintenant - cached.at < Config.StatsCacheMs then
        callback(cached.stats)
        return
    end

    local repondu = false
    local function livrer(stats)
        if repondu then return end
        repondu = true
        if not courante() then return end
        if stats then session.cache = { at = GetGameTimer(), stats = stats } end
        callback(stats)
    end

    if GetResourceState('gf_stats') ~= 'started' then
        livrer(nil)
        return
    end
    local ok = pcall(function()
        exports.gf_stats:GetPlayerStats(src, livrer)
    end)
    if not ok then
        print('[gf_menu] lecture des statistiques indisponible')
        livrer(nil)
        return
    end
    if not repondu then
        SetTimeout(Config.StatsTimeoutMs, function() livrer(nil) end)
    end
end

--- Construit et envoie l'état. Le mode et les droits admin sont lus sous pcall :
--- gf_core peut être arrêté indépendamment de gf_menu. Les droits ne viennent
--- jamais du client : seule la source serveur est consultée.
local function envoyerEtat(src, session)
    local demande = {}
    session.demande = demande
    local function courante()
        return session.demande == demande and actuelle(src, session)
    end
    local nom = GetPlayerName(src)
    if not nom then return end

    local okMode, mode = pcall(function()
        return exports.gf_core:GetMode(src)
    end)
    if not okMode then
        print('[gf_menu] mode indisponible')
        mode = nil
    end

    if not courante() then return end
    local okAdmin, isAdmin = pcall(function()
        return exports.gf_core:Peut(src, 'panneau')
    end)
    if not okAdmin then
        print('[gf_menu] droits indisponibles')
        isAdmin = false
    end

    if not courante() then return end
    lireStats(src, session, courante, function(stats)
        -- Le joueur peut partir pendant l'attente de gf_stats : ne rien envoyer
        -- à une session déconnectée.
        if not courante() then return end
        local profil
        if GetResourceState('gf_admin') == 'started' then
            local ok, fiche = pcall(function() return exports.gf_admin:GetPublicProfile(src) end)
            if ok and type(fiche) == 'table' and fiche.uid == session.uid then profil = fiche end
        end
        if not courante() then return end
        local ctx = {
            id = session.uid,
            uid = session.uid,
            name = nom,
            mode = mode,
            build = buildSha(),
            online = #GetPlayers(),
            maxPlayers = GetConvarInt('sv_maxclients', Config.MaxPlayersFallback),
            stats = stats,
            now = GetGameTimer(),
            joinedAt = session.joinedAt,
            isAdmin = isAdmin,
            avatar = (profil and profil.avatar) or photoCfx(src),
        }
        if courante() then TriggerClientEvent('gf_menu:state', src, GFMenuState.buildState(ctx)) end
    end)
end

-- ---------------------------------------------------------------- Événements
-- Tout handler vérifie d'abord `source`, puis l'absence d'argument, puis le
-- rate-limit. Chaque refus est journalisé, sans identifiant de licence.

RegisterNetEvent('gf_menu:requestState', function(...)
    local src = source
    if select('#', ...) > 0 then
        journaliserRefus('gf_menu:requestState', 'arguments inattendus')
        return
    end
    if not GetPlayerName(src) then
        journaliserRefus('gf_menu:requestState', 'joueur invalide')
        return
    end
    local session = assurerSession(src)
    if not session then return end
    if not GFMenuState.cooldown(session.etat, GetGameTimer(), Config.StateCooldownMs) then
        journaliserRefus('gf_menu:requestState', 'trop de requêtes')
        return
    end

    envoyerEtat(src, session)
end)

RegisterNetEvent('gf_menu:quit', function(...)
    local src = source
    if select('#', ...) > 0 then
        journaliserRefus('gf_menu:quit', 'arguments inattendus')
        return
    end
    if not GetPlayerName(src) then
        journaliserRefus('gf_menu:quit', 'joueur invalide')
        return
    end
    -- Quitter vise exclusivement l'émetteur de cet événement synchrone.
    -- Une panne du registre ne doit pas empêcher sa déconnexion.
    local session = assurerSession(src)
    if session and not GFMenuState.cooldown(session.quitter, GetGameTimer(), Config.QuitCooldownMs) then
        journaliserRefus('gf_menu:quit', 'trop de requêtes')
        return
    end

    DropPlayer(src, Config.QuitReason)
end)

-- ---------------------------------------------------------------- Cycle de vie

AddEventHandler('playerJoining', function()
    local src = source
    assurerSession(src)
end)

AddEventHandler('playerDropped', function() V.depart(tonumber(source)) end)
AddEventHandler('gf_db:sessionRouverte', function(src, compte, jeton)
    local v, avant = V.rouvrir(src, compte, jeton)
    if not v or not avant then return end
    v.joinedAt, v.etat, v.quitter = avant.joinedAt, {}, {}
end)
