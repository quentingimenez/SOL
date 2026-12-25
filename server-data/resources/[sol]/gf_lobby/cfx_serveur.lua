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
local attenteCfx = {}  -- [décimal Cfx] = visite à confirmer
local envoiPrevu = false
-- Le compte vient de l'admission. Ni l'identifiant du fournisseur d'une
-- photo ni le numéro de connexion ne choisissent le titulaire d'un profil.
local sessions = {}
GfVisites.auRetrait(function(v)
    if sessions[v.compte] == v then sessions[v.compte] = nil end
end)

local function visite(src)
    local v = GfVisites.contact(src)
    if v and sessions[v.compte] == v and v.presente() and GetPlayerName(src) then return v end
end

local function actuel(src, session)
    return session ~= nil and visite(src) == session
end

local function attribuer(session, profil)
    local src = session.route
    if not actuel(src, session) then return end
    session.profil = profil
    TriggerEvent('gf_lobby:profilDisponible', src)
    if not actuel(src, session) then return end
    local party = Etat.findParty(session.uid)
    if party then Etat.broadcastParty(party.id) else Etat.sendState(session.uid) end
end

-- Première arrivée après expiration, au plus un parcours par minute.
-- Les joueurs présents gardent leur propre référence pendant leur visite.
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
local function depuisCache(session, cle)
    local entree = cache[cle]
    if not entree then return false end
    if os.time() >= entree.expiration then cache[cle] = nil return false end
    if entree.profil then attribuer(session, entree.profil) end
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
    local session = visite(src)
    if not session or session.discord then return suite() end
    session.discord = true
    local cle = 'discord:' .. id
    if GetResourceState('gf_discord') == 'started' then
        local ok, user = pcall(function() return exports.gf_discord:ProfilMembre(id) end)
        if not actuel(src, session) then return end
        if ok and type(user) == 'table' and user.id == id then
            local profil = Cfx.lireDiscord(user)
            noter(cle, profil)
            if profil then return attribuer(session, profil) end
            return suite()
        end
    end
    local connu, trouve = depuisCache(session, cle)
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
            if profil then attribuer(session, profil) elseif essai == 1 then suite() end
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
    local session = visite(src)
    if not session then return end
    local connu, profil = depuisCache(session, cle)
    if connu then
        if not profil then essayerDiscord(src, identifiants) end
        return
    end
    PerformHttpRequest(Cfx.urlSteam(id), function(code, corps)
        if not actuel(src, session) or (session.profil and session.profil.source == 'discord') then return end
        if code ~= 200 then
            echecs.steam = os.time()
            Etat.log(('profil Steam indisponible (HTTP %s)'):format(tostring(code)))
            return essayerDiscord(src, identifiants)
        end
        local trouve = Cfx.lireSteam(corps)
        noter(cle, trouve)
        if trouve then attribuer(session, trouve) else essayerDiscord(src, identifiants) end
    end, 'GET', '', { ['User-Agent'] = ENTETES['User-Agent'] })
end

local function secours(session)
    if actuel(session.route, session) then essayerSteam(session.route, GetPlayerIdentifiers(session.route)) end
end

-- Une même visite peut disparaître entre la mise en file et la réponse.
-- Un lot entier est limité au nombre de comptes accepté par le forum.
local function consulter(ids, joueurs)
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
        for _, id in ipairs(ids) do
            local session, profil = joueurs[id], profils[id]
            local present = actuel(session.route, session)
            local cle = 'cfx:' .. id
            -- Une réponse tardive peut compléter une fiche publique absente.
            -- Elle ne remplace ni une fiche plus récente, ni une autre visite.
            if profil and profil.avatar then
                if present or (not sessions[session.compte] and not cache[cle]) then noter(cle, profil) end
                if present and not session.profil then attribuer(session, profil) end
            elseif present then
                if code == 200 then noter(cle, nil) end
                if not session.profil then secours(session) end
            end
        end
    end, 'GET', '', ENTETES)
end

local function envoyerCfx()
    envoiPrevu = false
    local lot, joueurs = {}, attenteCfx
    attenteCfx = {}
    for id, session in pairs(joueurs) do
        if actuel(session.route, session) then
            lot[#lot+1] = id
            if #lot == Cfx.MAX_PAR_REQUETE then
                consulter(lot, joueurs)
                lot = {}
            end
        end
    end
    if #lot > 0 then consulter(lot, joueurs) end
end

local function demanderCfx(session)
    if not actuel(session.route, session) then return end
    local id = Cfx.idCfx({ session.compte })
    if not id or not disponible('cfx') then return secours(session) end
    local connu, profil = depuisCache(session, 'cfx:' .. id)
    if connu then
        if not profil then secours(session) end
        return
    end
    attenteCfx[id] = session
    if not envoiPrevu then
        envoiPrevu = true
        SetTimeout(REGROUPEMENT_MS, envoyerCfx)
    end
end

local function demander(src, compte, jeton)
    src = tonumber(src)
    if not src or not GetPlayerName(src) then return end
    local session
    if compte then session = Etat.rouvrir(src, compte, jeton)
    else session = GfVisites.lire(src) end
    if not session or sessions[session.compte] == session then return end
    purgerCache()
    sessions[session.compte] = session
    local identifiants = GetPlayerIdentifiers(src)
    if Cfx.premiereSource(identifiants, jetonDiscord() ~= '') == 'discord' then
        return essayerDiscord(src, identifiants, function() demanderCfx(session) end)
    end
    demanderCfx(session)
end

AddEventHandler('playerJoining', function() demander(source) end)
AddEventHandler('gf_db:sessionRouverte', demander)

-- Redémarrage de la ressource : les joueurs déjà connectés retrouvent leur photo.
AddEventHandler('onResourceStart', function(resource)
    if resource ~= GetCurrentResourceName() then return end
    for _, joueur in ipairs(GetPlayers()) do demander(joueur) end
end)

--- Profil du joueur ({ source, avatar, pseudo, depuis, titre }) ou nil.
function Etat.profil(src)
    local v = visite(tonumber(src))
    return v and v.profil
end
exports('GetCfxProfile', Etat.profil)
