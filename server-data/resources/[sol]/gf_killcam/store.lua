-- =============================================================================
--  gf_killcam - store.lua (serveur) : clips gardés en RAM pour les admins.
--  Expiration après KeepMs, plafonds MaxClips et MaxStoreBytes (le plus ancien
--  part d'abord), liste sans données, lecture par id. Module pur : le temps est
--  passé en paramètre (maintenant, en ms). Seuls les champs de CHAMPS sont
--  copiés : aucun identifiant (licence, IP, ...) n'est jamais gardé ni listé.
--  Lancement (racine du dépôt) : lua5.4 tests/lua/killcam_store_test.lua
-- =============================================================================

GFKillcamStore = {}

local S = GFKillcamStore

-- Champs de meta gardés, et seuls exposés par la liste et par la lecture.
local CHAMPS = {
    'id', 'killedAt', 'killerName', 'killerId', 'victimName', 'victimId',
    'weapon', 'mode', 'durationMs',
}
local ID_MAX = 48

local function entierDe(valeur)
    if type(valeur) ~= 'number' then return nil end
    return math.tointeger(valeur)
end

local Store = {}
Store.__index = Store

-- Copie les seuls champs autorisés d'un clip reçu.
local function metaDe(clip)
    local meta = {}
    for _, champ in ipairs(CHAMPS) do meta[champ] = clip[champ] end
    return meta
end

-- Crée un stock. Options : keepMs, maxClips, maxBytes (entiers strictement
-- positifs). Retourne nil si une option manque ou est invalide.
function S.nouveau(options)
    if type(options) ~= 'table' then return nil end
    local keepMs = entierDe(options.keepMs)
    local maxClips = entierDe(options.maxClips)
    local maxBytes = entierDe(options.maxBytes)
    if keepMs == nil or keepMs < 1 then return nil end
    if maxClips == nil or maxClips < 1 then return nil end
    if maxBytes == nil or maxBytes < 1 then return nil end
    return setmetatable({
        keepMs = keepMs,
        maxClips = maxClips,
        maxBytes = maxBytes,
        -- Du plus ancien au plus récent.
        clips = {},
        octets = 0,
    }, Store)
end

-- Retire le clip de rang donné et rend son budget d’octets.
function Store:_retirer(rang)
    local entree = table.remove(self.clips, rang)
    self.octets = self.octets - entree.bytes
end

-- Retire les clips expirés : ceux dont l'âge atteint KeepMs.
-- Renvoie le délai avant la prochaine expiration ou nil si le stock est vide.
function Store:purger(maintenant)
    while #self.clips > 0 and maintenant - self.clips[1].t >= self.keepMs do
        self:_retirer(1)
    end
    local ancien = self.clips[1]
    if ancien then return ancien.t + self.keepMs - maintenant end
end

-- Rang et entrée d'un clip par identifiant, ou nil.
function Store:_trouver(id)
    for rang, entree in ipairs(self.clips) do
        if entree.id == id then return rang, entree end
    end
    return nil
end

-- Ajoute un clip. Refusé (false) si le clip est invalide, si son identifiant
-- est déjà présent, ou s'il dépasse à lui seul MaxStoreBytes (sans rien effacer).
-- Sinon, efface le plus ancien tant que MaxClips ou MaxStoreBytes seraient dépassés.
function Store:ajouter(maintenant, clip)
    if type(clip) ~= 'table' then return false end
    if type(clip.id) ~= 'string' or #clip.id == 0 or #clip.id > ID_MAX then return false end
    if type(clip.parts) ~= 'table' or #clip.parts == 0 then return false end
    -- Les chaînes Lua sont immuables. Seule leur liste est dupliquée, sans
    -- concaténer puis découper à nouveau la vidéo à chaque relecture.
    local parts, bytes = {}, 0
    for i = 1, #clip.parts do
        local data = clip.parts[i]
        if type(data) ~= 'string' or #data == 0 then return false end
        bytes = bytes + #data
        if bytes > self.maxBytes then return false end
        parts[i] = data
    end

    self:purger(maintenant)
    if self:_trouver(clip.id) then return false end
    while #self.clips >= self.maxClips do self:_retirer(1) end
    while #self.clips > 0 and self.octets + bytes > self.maxBytes do self:_retirer(1) end

    self.clips[#self.clips + 1] = {
        id = clip.id,
        t = maintenant,
        bytes = bytes,
        parts = parts,
        meta = metaDe(clip),
    }
    self.octets = self.octets + bytes
    return true
end

-- Liste sans données, du plus récent au plus ancien : champs gardés et longueur.
function Store:liste(maintenant)
    self:purger(maintenant)
    local resultat = {}
    for rang = #self.clips, 1, -1 do
        local entree = self.clips[rang]
        local ligne = metaDe(entree.meta)
        ligne.bytes = entree.bytes
        resultat[#resultat + 1] = ligne
    end
    return resultat
end

-- Clip complet (champs gardés et données) par identifiant, ou nil si absent ou
-- expiré. Retourne une copie : modifier le résultat ne touche pas au stock.
function Store:get(id, maintenant)
    self:purger(maintenant)
    local _, entree = self:_trouver(id)
    if entree == nil then return nil end
    local copie = metaDe(entree.meta)
    copie.parts = table.move(entree.parts, 1, #entree.parts, 1, {})
    return copie
end

-- Nombre de clips gardés et total d’octets, après purge.
function Store:bilan(maintenant)
    self:purger(maintenant)
    return #self.clips, self.octets
end
