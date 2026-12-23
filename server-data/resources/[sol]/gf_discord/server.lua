-- =============================================================================
--  gf_discord - CONTRÔLE D'ACCÈS À LA CONNEXION (serveur)
--  À chaque connexion (playerConnecting, avec report) : lit l'identifiant
--  `discord:` du joueur et demande à l'API Discord s'il est membre du serveur
--  Discord. La règle est dans acces.lua.
--
--  Convars (posées par docker/entrypoint.sh dans secrets.cfg) :
--    gf_discord_bot_token   jeton du bot (secret, partagé avec discord-bot/) ;
--    gf_discord_guild_id    identifiant du serveur Discord ;
--    gf_discord_invite      lien d'invitation affiché au joueur refusé ;
--    gf_discord_required    "false" pour couper le contrôle (défaut : "true").
--  Sans jeton ou sans serveur, le contrôle est coupé (développement, CI).
--  docs/discord.md § Accès au serveur.
-- =============================================================================

local A = GFDiscordAcces

local DELAI_MS = 8000      -- pas de réponse de Discord : accès laissé ouvert
local CACHE_S = 300        -- un membre accepté n'est pas redemandé pendant 5 min
local purgeEnCours = false
local MAX_MEMBRES = 4096   -- au-delà, le prochain accès interroge de nouveau Discord
local membres, taille = {}, 0
local dernieresDemandes = {}

local function journal(texte)
    print(('[gf_discord] %s'):format(texte))
end

-- Une seule entrée pour l'accès et la photo. Seule la réponse HTTP peut la dater.
local function membreRecent(id, guilde, maintenant, horloge)
    local entree = membres[id]
    if not entree then return end
    -- Un réglage de l'heure système ne doit jamais rallonger la durée réelle.
    local age = maintenant - entree.date
    local ecoule = horloge - entree.reception
    if entree.guilde == guilde and age >= 0 and age < CACHE_S
        and ecoule >= 0 and ecoule < CACHE_S * 1000 then return entree.user end
    membres[id], taille = nil, taille - 1
end

local function purger()
    local guilde = GetConvar('gf_discord_guild_id', '')
    local maintenant, horloge = os.time(), GetGameTimer()
    for id in pairs(membres) do membreRecent(id, guilde, maintenant, horloge) end
    purgeEnCours = taille > 0
    if purgeEnCours then SetTimeout(CACHE_S * 1000, purger) end
end

local function memoriser(guilde, id, corps)
    local ok, membre = pcall(json.decode, corps)
    local user = ok and type(membre) == 'table' and membre.user
    if type(user) ~= 'table' or user.id ~= id then
        journal('profil Discord invalide ou incohérent, réponse non mémorisée')
        return
    end
    if not membres[id] then
        if taille >= MAX_MEMBRES then return end
        taille = taille + 1
    end
    -- Un seul réveil pour l'ensemble du cache. Les lectures continuent à
    -- vérifier les deux horloges indépendamment de ce nettoyage.
    if not purgeEnCours then
        purgeEnCours = true
        SetTimeout(CACHE_S * 1000, purger)
    end
    membres[id] = { guilde = guilde, date = os.time(), reception = GetGameTimer(), user = {
        id = id, avatar = user.avatar, username = user.username, global_name = user.global_name,
    } }
end

exports('ProfilMembre', function(id)
    return membreRecent(id, GetConvar('gf_discord_guild_id', ''), os.time(), GetGameTimer())
end)

local function reglages()
    return {
        jeton = GetConvar('gf_discord_bot_token', ''),
        guilde = GetConvar('gf_discord_guild_id', ''),
        invitation = GetConvar('gf_discord_invite', ''),
        requis = GetConvar('gf_discord_required', 'true') ~= 'false',
    }
end

local function demanderMembre(r, id, suite)
    local fini = false
    local demande = {}
    dernieresDemandes[id] = demande
    local function terminer(code, corps)
        if fini then return end
        fini = true
        -- Chaque connexion reçoit sa décision, seule la plus récente remplit le cache.
        if dernieresDemandes[id] == demande then
            dernieresDemandes[id] = nil
            if code == 200 and type(corps) == 'string' then memoriser(r.guilde, id, corps) end
        end
        suite(code, A.codeErreur(corps))
    end
    SetTimeout(DELAI_MS, function() terminer(-1) end)
    local envoye = pcall(PerformHttpRequest, A.urlMembre(r.guilde, id), function(code, corps)
        terminer(tonumber(code) or 0, corps)
    end, 'GET', '', { ['Authorization'] = 'Bot ' .. r.jeton, ['User-Agent'] = 'SOLServer' })
    if not envoye then terminer(-1) end -- panne journalisée sans exposer les en-têtes HTTP
end

AddEventHandler('playerConnecting', function(nom, _, deferrals)
    local src = source
    local r = reglages()
    if not A.actif(r) then return end

    -- Le numéro de connexion peut déjà désigner un autre joueur après une attente.
    local id = A.idDiscord(GetPlayerIdentifiers(src))
    local admin = IsPlayerAceAllowed(src, 'sol.admin')

    deferrals.defer()
    Wait(0)
    deferrals.update('Vérification de ton compte Discord...')
    Wait(0) -- done exige aussi un tick distinct, même avec une réponse immédiate.

    local function conclure(code, erreurDiscord)
        local d = A.decider({
            idDiscord = id, admin = admin, code = code, erreurDiscord = erreurDiscord, invitation = r.invitation,
        })
        if d.panne then
            journal(('Discord injoignable ou mal configuré (HTTP %s, code %s) : %s accepté sans vérification')
                :format(tostring(code), tostring(erreurDiscord), nom))
        end
        if d.accepte then
            deferrals.done()
        else
            journal(('accès refusé à %s (%s)'):format(nom, id and ('HTTP ' .. tostring(code)) or 'Discord non lié'))
            deferrals.done(d.message)
        end
    end

    if admin or not id then return conclure(nil) end
    if membreRecent(id, r.guilde, os.time(), GetGameTimer()) then return conclure(200) end
    demanderMembre(r, id, conclure)
end)

AddEventHandler('onResourceStart', function(resource)
    if resource ~= GetCurrentResourceName() then return end
    local r = reglages()
    if A.actif(r) then
        journal('accès réservé aux membres du serveur Discord ' .. r.guilde)
    elseif not r.requis then
        journal('contrôle Discord désactivé (gf_discord_required = false)')
    else
        journal('contrôle Discord inactif : jeton ou serveur Discord non configuré')
    end
end)
