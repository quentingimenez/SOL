-- =============================================================================
--  gf_lobby - PROFIL CFX.RE (règles pures, sans natif FiveM)
--  Le serveur lit l'identifiant `fivem:` du joueur (son compte Cfx.re, qui est
--  aussi son compte du forum), demande sa carte publique au forum
--  (user-cards.json) et n'en garde que des valeurs vérifiées : photo, pseudo,
--  date d'inscription, titre. Sans profil sur le forum, la photo vient du profil
--  Steam public, sinon de Discord (jeton de bot requis). Utilisé par
--  cfx_serveur.lua ; testé par tests/lua/lobby_cfx_test.lua.
-- =============================================================================

GFLobbyCfx = {}

GFLobbyCfx.FORUM = 'https://forum.cfx.re'
GFLobbyCfx.TAILLE = 120          -- px : photo carrée affichée jusqu'à 64 px, nette en 4K
GFLobbyCfx.MAX_PAR_REQUETE = 50

-- Une clé reçue sous forme de chaîne décimale reste une chaîne. Au-delà
-- des entiers exacts, une valeur flottante du décodeur JSON est ambiguë.
local function decimal(id)
    if type(id) == 'number' then
        if math.type(id) == 'float' and id > 9007199254740991 then return nil end
        local n = math.tointeger(id)
        return n and n > 0 and tostring(n) or nil
    end
    if type(id) == 'string' and #id <= 58 then return id:match('^[1-9]%d*$') end
end

function GFLobbyCfx.idCfx(identifiants)
    local resultat
    for _, identifiant in ipairs(type(identifiants) == 'table' and identifiants or {}) do
        if type(identifiant) == 'string' and identifiant:match('^fivem:') then
            local id = decimal(identifiant:sub(7))
            if not id or (resultat and resultat ~= id) then return nil end
            resultat = id
        end
    end
    return resultat
end

--- URL de la carte publique de ces comptes (ids uniques, MAX_PAR_REQUETE au plus).
function GFLobbyCfx.urlCartes(ids)
    local vus, liste = {}, {}
    for _, id in ipairs(type(ids) == 'table' and ids or {}) do
        id = decimal(id)
        if id and not vus[id] and #liste < GFLobbyCfx.MAX_PAR_REQUETE then
            vus[id] = true
            liste[#liste + 1] = tostring(id)
        end
    end
    if #liste == 0 then return nil end
    return GFLobbyCfx.FORUM .. '/user-cards.json?user_ids=' .. table.concat(liste, ',')
end

--- Photo : modèle du forum (`/user_avatar/...` ou `/letter_avatar_proxy/...`,
--- avec `{size}`) -> URL https du forum, ou nil si le modèle est douteux.
function GFLobbyCfx.avatarUrl(modele)
    if type(modele) ~= 'string' or #modele > 200 then return nil end
    if not (modele:find('^/user_avatar/') or modele:find('^/letter_avatar_proxy/')) then return nil end
    if modele:find('%.%.') then return nil end
    local chemin = modele:gsub('{size}', tostring(GFLobbyCfx.TAILLE))
    if not chemin:match('^[%w%._%-/]+$') then return nil end
    return GFLobbyCfx.FORUM .. chemin
end

local function texteSur(valeur, max)
    if type(valeur) ~= 'string' or valeur == '' or #valeur > max then return nil end
    if valeur:find('[%c<>"]') then return nil end
    return valeur
end

--- Réponse décodée de user-cards.json -> { [idCfx] = profil }.
--- profil = { avatar, pseudo, depuis (AAAA-MM-JJ), titre }, chaque champ vérifié.
function GFLobbyCfx.lireCartes(donnees)
    local profils = {}
    local users = type(donnees) == 'table' and donnees.users
    if type(users) ~= 'table' then return profils end
    for _, carte in ipairs(users) do
        local id = type(carte) == 'table' and decimal(carte.id)
        if id then
            local pseudo = type(carte.username) == 'string' and carte.username:match('^[%w%._%-]+$')
            profils[id] = {
                source = 'cfx',
                avatar = GFLobbyCfx.avatarUrl(carte.avatar_template),
                pseudo = pseudo and #pseudo <= 60 and pseudo or nil,
                depuis = type(carte.created_at) == 'string' and carte.created_at:match('^(%d%d%d%d%-%d%d%-%d%d)') or nil,
                titre = texteSur(carte.title, 60),
            }
        end
    end
    return profils
end

-- ------------------------------------------------------------------ Steam

local STEAM_BASE = 0x0110000100000000 -- steamID64 = base + numéro de compte

--- steamID64 (texte décimal) tiré de l'identifiant `steam:` (hexadécimal), ou nil.
function GFLobbyCfx.idSteam(identifiants)
    for _, identifiant in ipairs(type(identifiants) == 'table' and identifiants or {}) do
        local hex = type(identifiant) == 'string' and identifiant:match('^steam:(%x+)$')
        local valeur = hex and #hex <= 16 and tonumber(hex, 16)
        if valeur and valeur >= STEAM_BASE then return ('%d'):format(valeur) end
    end
    return nil
end

--- Profil Steam public au format XML : aucune clé d'API n'est nécessaire.
function GFLobbyCfx.urlSteam(id64)
    if type(id64) ~= 'string' or not id64:match('^%d+$') then return nil end
    return 'https://steamcommunity.com/profiles/' .. id64 .. '/?xml=1'
end

local function cdata(xml, balise)
    return xml:match('<' .. balise .. '><!%[CDATA%[(.-)%]%]></' .. balise .. '>')
        or xml:match('<' .. balise .. '>([^<]*)</' .. balise .. '>')
end

--- XML du profil Steam -> profil { source, avatar, pseudo }, ou nil.
function GFLobbyCfx.lireSteam(xml)
    if type(xml) ~= 'string' or not xml:find('<profile>', 1, true) then return nil end
    local avatar = cdata(xml, 'avatarFull')
    if type(avatar) ~= 'string'
        or not avatar:match('^https://avatars%.[%w%.]*steamstatic%.com/[%w_/]+%.jpg$') then
        return nil
    end
    return { source = 'steam', avatar = avatar, pseudo = texteSur(cdata(xml, 'steamID'), 60) }
end

-- ---------------------------------------------------------------- Discord

--- Identifiant Discord (texte) tiré de `discord:`, ou nil.
function GFLobbyCfx.idDiscord(identifiants)
    for _, identifiant in ipairs(type(identifiants) == 'table' and identifiants or {}) do
        local id = type(identifiant) == 'string' and identifiant:match('^discord:(%d+)$')
        if id then return id end
    end
    return nil
end

--- API Discord (un jeton de bot est requis dans l'en-tête Authorization).
function GFLobbyCfx.urlDiscord(id)
    if type(id) ~= 'string' or not id:match('^%d+$') then return nil end
    return 'https://discord.com/api/v10/users/' .. id
end

--- Réponse décodée de l'API -> profil { source, avatar, pseudo }, ou nil sans photo.
function GFLobbyCfx.lireDiscord(utilisateur)
    if type(utilisateur) ~= 'table' then return nil end
    local id = type(utilisateur.id) == 'string' and utilisateur.id:match('^%d+$')
    local hash = type(utilisateur.avatar) == 'string' and utilisateur.avatar:match('^[%w_]+$')
    if not id or not hash then return nil end
    return {
        source = 'discord',
        avatar = ('https://cdn.discordapp.com/avatars/%s/%s.png?size=128'):format(id, hash),
        pseudo = texteSur(utilisateur.global_name, 60) or texteSur(utilisateur.username, 60),
    }
end

--- Première source de photo à essayer : Discord quand le joueur l'a lié et
--- qu'un jeton de bot est configuré (Discord est requis pour jouer, ADR 0008),
--- sinon le compte Cfx.re (puis Steam, puis Discord en dernier recours).
function GFLobbyCfx.premiereSource(identifiants, jetonDiscord)
    if jetonDiscord and GFLobbyCfx.idDiscord(identifiants) then return 'discord' end
    return 'cfx'
end
