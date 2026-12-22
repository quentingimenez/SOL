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
local membres = {}         -- [idDiscord] = date de validation, renouvelée sur un succès en cache

-- Réutiliser uniquement les champs publics du compte validé à la connexion.
local profils = {}

-- Une reconnexion renouvelle l'adhésion, mais seule une réponse Discord
-- actualise le profil. Balayer les deux dates séparément, au plus une fois
-- par période de cache et seulement à l'arrivée d'un joueur.
local prochainePurge = 0
local function purgerCaches(maintenant)
    if maintenant < prochainePurge then return end
    prochainePurge = maintenant + CACHE_S
    for id, date in pairs(membres) do
        if maintenant - date >= CACHE_S then membres[id] = nil end
    end
    for id, entree in pairs(profils) do
        if maintenant - entree.date >= CACHE_S then profils[id] = nil end
    end
end

exports('ProfilMembre', function(id)
    local entree = profils[id]
    if entree and os.time() - entree.date < CACHE_S then return entree.user end
end)

local function journal(texte)
    print(('[gf_discord] %s'):format(texte))
end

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
    local function terminer(code, corps)
        if fini then return end
        fini = true
        if code == 200 and type(corps) == 'string' then
            local ok, membre = pcall(json.decode, corps)
            local user = ok and type(membre) == 'table' and membre.user
            if type(user) == 'table' and user.id == id then
                profils[id] = { date = os.time(), user = {
                    id = id, avatar = user.avatar, username = user.username, global_name = user.global_name,
                } }
            end
        end
        suite(code, A.codeErreur(corps))
    end
    SetTimeout(DELAI_MS, function() terminer(-1) end)
    PerformHttpRequest(A.urlMembre(r.guilde, id), function(code, corps)
        terminer(tonumber(code) or 0, corps)
    end, 'GET', '', { ['Authorization'] = 'Bot ' .. r.jeton, ['User-Agent'] = 'SOLServer' })
end

AddEventHandler('playerConnecting', function(nom, _, deferrals)
    local src = source
    local r = reglages()
    if not A.actif(r) then return end

    deferrals.defer()
    Wait(0)
    deferrals.update('Vérification de ton compte Discord...')

    local id = A.idDiscord(GetPlayerIdentifiers(src))
    local admin = IsPlayerAceAllowed(src, 'sol.admin')

    local function conclure(code, erreurDiscord)
        local d = A.decider({
            idDiscord = id, admin = admin, code = code, erreurDiscord = erreurDiscord, invitation = r.invitation,
        })
        if d.panne then
            journal(('Discord injoignable ou mal configuré (HTTP %s, code %s) : %s accepté sans vérification')
                :format(tostring(code), tostring(erreurDiscord), nom))
        end
        if d.accepte then
            if code == 200 then membres[id] = os.time() end
            deferrals.done()
        else
            journal(('accès refusé à %s (%s)'):format(nom, id and ('HTTP ' .. tostring(code)) or 'Discord non lié'))
            deferrals.done(d.message)
        end
    end

    local maintenant = os.time()
    purgerCaches(maintenant)
    if admin or not id then return conclure(nil) end
    if membres[id] and maintenant - membres[id] < CACHE_S then return conclure(200) end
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
