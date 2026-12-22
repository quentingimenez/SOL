-- =============================================================================
--  gf_lobby - PROFIL DU JOUEUR : DISCORD, SINON CFX.RE, SINON STEAM (serveur)
--  À l'arrivée d'un joueur :
--   0. profil Discord (`discord:`) d'abord, si la convar gf_discord_bot_token
--      contient un jeton de bot (secret, hors Git) : Discord est requis pour
--      jouer (gf_discord, ADR 0008) ;
--   1. sans photo Discord : carte publique du forum Cfx.re (`fivem:`, photo,
--      pseudo, inscription, titre), arrivées proches groupées en une requête ;
--   2. sans photo Cfx.re : profil Steam public (`steam:`), sans clé d'API ;
--   3. sinon : profil Discord, s'il n'a pas déjà été essayé.
--  Profils gardés en cache. Sans photo disponible, le lobby affiche le logo SOL.
--  Règles et vérifications : cfx.lua. docs/lobby.md § Profil Cfx.re.
-- =============================================================================

local Etat = GfLobbyEtat
local Cfx = GFLobbyCfx

local CACHE_S = 6 * 3600      -- un profil est redemandé au plus toutes les 6 h
local ABSENCE_S = 60          -- une photo absente est redemandée après une minute
local REGROUPEMENT_MS = 1500  -- arrivées proches : une seule requête au forum
local ECHEC_S = 300           -- service injoignable : nouvel essai après 5 min
local ENTETES = { ['Accept'] = 'application/json', ['User-Agent'] = 'SOLServer' }

local cache = {}       -- ['source:id'] = { profil (ou false : rien trouvé), expiration }
local prochainePurge = math.huge
local echecs = {}      -- [source] = os.time() du dernier échec
local attenteCfx = {}  -- [idCfx] = { [src] = true }
local envoiPrevu = false
local sessions = {}
local function actuel(src, session)
    return session ~= nil and sessions[src] == session and GetPlayerName(src) ~= nil
end

local function attribuer(src, profil)
    if not GetPlayerName(src) then return end
    Etat.Cfx[src] = profil
    local party = Etat.findParty(src)
    if party then Etat.broadcastParty(party.id) else Etat.sendState(src) end
end

-- Première arrivée après expiration, au plus un parcours par minute.
-- Les joueurs présents gardent leur propre référence dans Etat.Cfx.
local function purgerCache()
    local maintenant = os.time()
    if maintenant < prochainePurge then return end
    local prochaine = math.huge
    for cle, entree in pairs(cache) do
        if maintenant >= entree.expiration then cache[cle] = nil
        else prochaine = math.min(prochaine, entree.expiration) end
    end
    prochainePurge = math.max(maintenant + ABSENCE_S, prochaine)
end

-- Chaque lecture vérifie son échéance exacte, même entre deux purges.
local function depuisCache(src, cle)
    local entree = cache[cle]
    if not entree then return false end
    if os.time() >= entree.expiration then cache[cle] = nil return false end
    if entree.profil then attribuer(src, entree.profil) end
    return true, entree.profil
end

local function noter(cle, profil)
    local expiration = os.time() + (profil and CACHE_S or ABSENCE_S)
    cache[cle] = { profil = profil or false, expiration = expiration }
    prochainePurge = math.min(prochainePurge, expiration)
end

local function disponible(source)
    return os.time() - (echecs[source] or 0) >= ECHEC_S
end

local function jetonDiscord()
    return GetConvar('gf_discord_bot_token', '')
end

-- Discord, si un jeton de bot est configuré. `suite` est appelée quand
-- Discord ne donne pas de photo (absent, sans photo, injoignable).
local function essayerDiscord(src, identifiants, suite)
    suite = suite or function() end
    local id = Cfx.idDiscord(identifiants)
    local jeton = jetonDiscord()
    if not id or jeton == '' then return suite() end
    local session = sessions[src]
    if not session or session.discord then return suite() end
    session.discord = true
    local cle = 'discord:' .. id
    if GetResourceState('gf_discord') == 'started' then
        local ok, user = pcall(function() return exports.gf_discord:ProfilMembre(id) end)
        if ok and type(user) == 'table' and user.id == id then
            local profil = Cfx.lireDiscord(user)
            noter(cle, profil)
            if profil then return attribuer(src, profil) end
            return suite()
        end
    end
    local connu, trouve = depuisCache(src, cle)
    if connu then
        if not trouve then suite() end
        return
    end
    local entetes = { ['Authorization'] = 'Bot ' .. jeton, ['User-Agent'] = ENTETES['User-Agent'] }
    local function tentative(essai)
        if not actuel(src, session) then return end
        local fini = false
        local function reponse(code, corps)
            if fini or not actuel(src, session) then return end
            fini = true
            if code ~= 200 then
                if code == 404 then noter(cle, nil) end
                if essai == 1 and (code == 429 or code >= 500 or code <= 0) then
                    SetTimeout(code == 429 and 15000 or 3000, function() tentative(2) end)
                end
                Etat.log(('profil Discord indisponible (HTTP %s)'):format(tostring(code)))
                if essai == 1 then suite() end
                return
            end
            local ok, user = pcall(json.decode, corps or '')
            local profil = ok and type(user) == 'table' and user.id == id and Cfx.lireDiscord(user) or nil
            noter(cle, profil)
            if profil then attribuer(src, profil) elseif essai == 1 then suite() end
        end
        SetTimeout(8000, function() reponse(-1) end)
        PerformHttpRequest(Cfx.urlDiscord(id), reponse, 'GET', '', entetes)
    end
    tentative(1)
end

-- 2. Profil Steam public, puis Discord s'il n'y a rien.
local function essayerSteam(src, identifiants)
    local id = Cfx.idSteam(identifiants)
    if not id or not disponible('steam') then return essayerDiscord(src, identifiants) end
    local cle = 'steam:' .. id
    local connu, profil = depuisCache(src, cle)
    if connu then
        if not profil then essayerDiscord(src, identifiants) end
        return
    end
    local session = sessions[src]
    PerformHttpRequest(Cfx.urlSteam(id), function(code, corps)
        if not actuel(src, session) or (Etat.Cfx[src] and Etat.Cfx[src].source == 'discord') then return end
        if code ~= 200 then
            echecs.steam = os.time()
            Etat.log(('profil Steam indisponible (HTTP %s)'):format(tostring(code)))
            return essayerDiscord(src, identifiants)
        end
        local trouve = Cfx.lireSteam(corps)
        noter(cle, trouve)
        if trouve then attribuer(src, trouve) else essayerDiscord(src, identifiants) end
    end, 'GET', '', { ['User-Agent'] = ENTETES['User-Agent'] })
end

local function secours(src)
    if GetPlayerName(src) then essayerSteam(src, GetPlayerIdentifiers(src)) end
end

-- 1. Cartes du forum Cfx.re, groupées.
local function envoyerCfx()
    envoiPrevu = false
    local ids, joueurs = {}, attenteCfx
    attenteCfx = {}
    for id in pairs(joueurs) do ids[#ids + 1] = id end
    local url = Cfx.urlCartes(ids)
    if not url then return end
    PerformHttpRequest(url, function(code, corps)
        local profils = {}
        if code == 200 and type(corps) == 'string' then
            local ok, donnees = pcall(json.decode, corps)
            profils = ok and Cfx.lireCartes(donnees) or {}
        else
            echecs.cfx = os.time()
            Etat.log(('profil Cfx.re indisponible (HTTP %s)'):format(tostring(code)))
        end
        for id, srcs in pairs(joueurs) do
            local profil = profils[id]
            if profil and profil.avatar then
                noter('cfx:' .. id, profil)
                for src, session in pairs(srcs) do
                    if actuel(src, session) and not Etat.Cfx[src] then attribuer(src, profil) end
                end
            else
                if code == 200 then noter('cfx:' .. id, nil) end
                for src, session in pairs(srcs) do
                    if actuel(src, session) and not Etat.Cfx[src] then secours(src) end
                end
            end
        end
    end, 'GET', '', ENTETES)
end

local function demanderCfx(src)
    if not GetPlayerName(src) then return end
    local id = Cfx.idCfx(GetPlayerIdentifiers(src))
    if not id or not disponible('cfx') then return secours(src) end
    local connu, profil = depuisCache(src, 'cfx:' .. id)
    if connu then
        if not profil then secours(src) end
        return
    end
    attenteCfx[id] = attenteCfx[id] or {}
    attenteCfx[id][src] = sessions[src]
    if not envoiPrevu then
        envoiPrevu = true
        SetTimeout(REGROUPEMENT_MS, envoyerCfx)
    end
end

local function demander(src)
    src = tonumber(src)
    if not src or not GetPlayerName(src) then return end
    purgerCache()
    sessions[src], Etat.Cfx[src] = {}, nil
    local identifiants = GetPlayerIdentifiers(src)
    if Cfx.premiereSource(identifiants, jetonDiscord() ~= '') == 'discord' then
        return essayerDiscord(src, identifiants, function() demanderCfx(src) end)
    end
    demanderCfx(src)
end

AddEventHandler('playerJoining', function()
    demander(source)
end)

AddEventHandler('playerDropped', function()
    local src = tonumber(source)
    sessions[src], Etat.Cfx[src] = nil, nil
end)

-- Redémarrage de la ressource : les joueurs déjà connectés retrouvent leur photo.
AddEventHandler('onResourceStart', function(resource)
    if resource ~= GetCurrentResourceName() then return end
    for _, joueur in ipairs(GetPlayers()) do demander(joueur) end
end)

--- Profil du joueur ({ source, avatar, pseudo, depuis, titre }) ou nil.
exports('GetCfxProfile', function(src)
    return Etat.Cfx[tonumber(src)]
end)
