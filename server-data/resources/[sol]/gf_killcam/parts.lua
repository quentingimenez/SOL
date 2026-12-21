-- =============================================================================
--  gf_killcam - morceaux de clip vidéo (parts.lua) : découpage, validation et
--  rassemblement par index. Module pur, partagé par le serveur et le client
--  (shared_scripts) : aucune fonction FiveM, aucune lecture de Config.
--  Lancement (racine du dépôt) : lua5.4 tests/lua/killcam_parts_test.lua
-- =============================================================================

GFKillcamParts = {}

local P = GFKillcamParts

-- Valeurs par défaut de l'assembleur quand l'appelant n'en passe pas : le
-- serveur et le client passent celles de Config.Video.
local DELAI_MS = 15000
local MAX_PARTS = 32
local PART_BYTES = 65536
-- Identifiant de clip : caractères [%w%-], 48 au plus (contrat réseau).
local ID_MAX = 48
-- Nombre d'identifiants terminés, abandonnés ou expirés dont les morceaux
-- tardifs sont ignorés. Borné : seul le plus récent compte vraiment.
local MORTS_MAX = 16

-- Entier au sens strict : 2 et 2.0 sont acceptés, '2' et 2.5 sont refusés.
-- Retourne la valeur entière, ou nil.
local function entierDe(valeur)
    if type(valeur) ~= 'number' then return nil end
    return math.tointeger(valeur)
end

local function idValide(id)
    return type(id) == 'string' and #id >= 1 and #id <= ID_MAX and id:find('^[%w%-]+$') ~= nil
end

-- Découpe une chaîne en morceaux de `taille` octets ; le reste va dans le
-- dernier morceau. Retourne nil si la chaîne ou la taille sont invalides.
function P.split(chaine, taille)
    if type(chaine) ~= 'string' or #chaine == 0 then return nil end
    local pas = entierDe(taille)
    if pas == nil or pas < 1 then return nil end
    local morceaux = {}
    for debut = 1, #chaine, pas do
        morceaux[#morceaux + 1] = chaine:sub(debut, debut + pas - 1)
    end
    return morceaux
end

-- Signature EBML sur quatre octets. La suite du conteneur inclut des
-- octets nuls et des suites arbitraires. La NUI vérifie la piste VP8.
local SIGNATURE = '\x1a\x45\xdf\xa3'

function P.webm(data)
    return type(data) == 'string' and data:sub(1, #SIGNATURE) == SIGNATURE
end

-- Vrai si le morceau (index, total, données) est acceptable. Les plafonds sont
-- passés en argument : une valeur absente ferme la validation.
function P.valide(index, total, data, maxParts, partBytes)
    local i = entierDe(index)
    local t = entierDe(total)
    local plafondParts = entierDe(maxParts)
    local plafondOctets = entierDe(partBytes)
    if i == nil or t == nil or plafondParts == nil or plafondOctets == nil then return false end
    if t < 1 or t > plafondParts then return false end
    if i < 1 or i > t then return false end
    return type(data) == 'string' and #data > 0 and #data <= plafondOctets
end

-- Assembleur : rassemble les morceaux d'un clip par identifiant, dans n'importe
-- quel ordre. Un seul clip est en cours : un nouvel identifiant le remplace.
-- Le clip est complet quand tous ses index sont reçus ET que sa meta (portée
-- par le morceau 1 seul) l'est aussi. Options : delaiMs (délai depuis le
-- premier morceau), maxParts, partBytes, maxBytes.
function P.assembleur(options)
    options = options or {}
    local delai = entierDe(options.delaiMs) or DELAI_MS
    local maxParts = entierDe(options.maxParts) or MAX_PARTS
    local partBytes = entierDe(options.partBytes) or PART_BYTES
    local maxBytes = entierDe(options.maxBytes) or maxParts * partBytes

    local a = {}
    -- Clip en cours : { id, debut, total, morceaux, recus, meta }.
    local courant = nil
    -- Identifiants terminés, abandonnés ou expirés : leurs morceaux tardifs sont ignorés.
    local morts = {}

    local function marquerMort(id)
        morts[#morts + 1] = id
        if #morts > MORTS_MAX then table.remove(morts, 1) end
    end

    local function estMort(id)
        for _, mort in ipairs(morts) do
            if mort == id then return true end
        end
        return false
    end

    -- Reçoit un morceau. Retourne le clip { id, data, meta } quand il est
    -- complet, nil sinon. La meta n'est retenue que sur le morceau 1.
    function a:recevoir(maintenant, id, index, total, data, meta)
        if not idValide(id) then return nil end
        if not P.valide(index, total, data, maxParts, partBytes) then return nil end
        local i = math.tointeger(index)
        local t = math.tointeger(total)

        if courant ~= nil and maintenant - courant.debut > delai then
            marquerMort(courant.id)
            courant = nil
        end
        if estMort(id) then return nil end
        if courant ~= nil and courant.id ~= id then
            marquerMort(courant.id)
            courant = nil
        end
        if courant == nil then
            courant = { id = id, debut = maintenant, total = t, morceaux = {}, recus = 0, octets = 0, meta = nil }
        end

        if courant.total ~= t then return nil end
        if courant.morceaux[i] ~= nil then return nil end
        if courant.octets + #data > maxBytes then
            marquerMort(id)
            courant = nil
            return nil
        end
        courant.octets = courant.octets + #data
        courant.morceaux[i] = data
        courant.recus = courant.recus + 1
        if i == 1 and type(meta) == 'table' then courant.meta = meta end

        if courant.recus < courant.total or courant.meta == nil then return nil end
        local clip = {
            id = courant.id,
            data = table.concat(courant.morceaux, '', 1, courant.total),
            meta = courant.meta,
        }
        marquerMort(courant.id)
        courant = nil
        return clip
    end

    -- Jette le clip en cours s'il porte cet identifiant. Retourne vrai si un
    -- clip a été jeté.
    function a:abandonner(id)
        if courant == nil or courant.id ~= id then return false end
        marquerMort(courant.id)
        courant = nil
        return true
    end

    -- Vrai si un clip est en cours de rassemblement.
    function a:encours()
        return courant ~= nil
    end

    return a
end
