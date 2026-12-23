-- =============================================================================
--  gf_admin - DROITS DU PANNEAU (serveur)
--  Droits envoyés à la NUI (gf_admin:data) pour cacher ce qui n'est pas permis, et
--  rôle affiché de chaque joueur. Le serveur reste seul juge : chaque action est
--  revérifiée à son arrivée par gf_core (Peut). Aucun identifiant n'est renvoyé.
-- =============================================================================

local core = exports.gf_core

GfDroitsAdmin = {}

-- Les commandes et la NUI n'acceptent que l'UID public de l'annuaire.
function GfDroitsAdmin.route(valeur)
    local v = GfVisites.chercher(tonumber(valeur))
    if v then return v.route, v end
end

local function absent() return false end
local console = { route = 0, presente = function() return true end }
function GfDroitsAdmin.garde(src)
    local v = src == 0 and console or GfVisites.commencer(src)
    if not v then return absent end
    return v.presente, v.uid, v
end

GfVisites.auRetrait(function(v)
    if v.quitterVue then v.quitterVue() end
    if v.suivie then v.suivie() end
    if v.quitterService then v.quitterService() end
end)
AddEventHandler('playerDropped', function() GfVisites.depart(tonumber(source)) end)

-- Lors d'une réouverture de la base sans départ, le personnage peut
-- toujours être gelé. Rendre le monde de la caméra avant de quitter
-- la terrasse, dont la sortie choisit le monde définitif.
AddEventHandler('gf_db:sessionRouverte', function(id, compte, jeton)
    local v, avant = GfVisites.rouvrir(id, compte, jeton)
    if not v or v.reouvertureTraitee then return end
    v.reouvertureTraitee = true
    if avant then
        v.gele = avant.gele
        if GfDroitsAdmin.fermerVue then GfDroitsAdmin.fermerVue(v) end
        if avant.suivie then avant.suivie() end
    end
    if Service.reouvrir and v.presente() then Service.reouvrir(v, avant) end
    if GfDroitsAdmin.indexer then GfDroitsAdmin.indexer(v) end
end)

-- Rôle affiché d'un joueur (helper, moderateur, admin, fondateur ou joueur).
-- Clé envoyée à la NUI -> droit demandé à gf_core (Peut). Chaque clé couvre un bouton
-- ou un onglet du panneau ; un droit absent est caché, jamais affiché par défaut.
local ACTIONS_DROITS = {
    avertir = 'avertir', outils = 'maps.editer', ban = 'ban', unban = 'unban', mp = 'mp', role = 'role',
    bansVoir = 'bans.voir', journalVoir = 'journal.voir', journalEffacer = 'journal.effacer',
    kick = 'kick', ['goto'] = 'goto', bring = 'bring', freeze = 'freeze',
    screen = 'screen', resetchar = 'resetchar',
    donArme = 'don.arme', donVoiture = 'don.voiture', donTrefles = 'don.trefles',
    annonce = 'annonce', partie = 'partie',
    killcams = 'killcams',
}

-- Droits du panneau, envoyés à la NUI pour cacher ce qui n'est pas permis.
-- Le serveur reste seul juge : chaque action est revérifiée à l'arrivée.
function GfDroitsAdmin.droitsDe(src, present)
    local function ouvert(action)
        local ok, permis = pcall(function() return core:Peut(src, action) end)
        return ok and permis == true
    end
    local droits = {}
    for cle, action in pairs(ACTIONS_DROITS) do
        if not present() then return {} end
        droits[cle] = ouvert(action)
    end
    return droits
end

-- Relire les rôles en une fois. Le panneau peut encore attendre les
-- catalogues et les droits. Filtrer les départs juste avant l'envoi.
function GfDroitsAdmin.joueurs()
    local ids, visites = {}, {}
    for _, valeur in ipairs(GetPlayers()) do
        local v = GfVisites.lire(tonumber(valeur))
        if v then
            ids[#ids + 1] = v.route
            visites[#visites + 1] = v
        end
    end
    local okRoles, roles = pcall(function() return core:Roles(ids) end)
    if not okRoles or type(roles) ~= 'table' then roles = {} end
    local lignes = {}
    for _, v in ipairs(visites) do
        if v.presente() then
            local id = v.route
            local okMode, mode = pcall(function() return core:GetMode(id) end)
            local okTeam, team = pcall(function() return core:GetTeam(id) end)
            local avatar = Service.photo and Service.photo(id, v.uid) or nil
            if v.presente() then
                lignes[v] = {
                    uid = v.uid, avatar = avatar, name = GetPlayerName(id),
                    mode = Service.actif(id) and 'service' or (okMode and mode or nil),
                    team = okTeam and team or nil, ping = GetPlayerPing(id), role = roles[id] or 'joueur',
                }
            end
        end
    end
    return function()
        local joueurs = {}
        for v, ligne in pairs(lignes) do
            if v.presente() then joueurs[#joueurs + 1] = ligne end
        end
        table.sort(joueurs, function(a, b) return a.uid < b.uid end)
        return joueurs
    end
end

function GfDroitsAdmin.estAdmin(src, action, cible, silencieux)
    local present = GfDroitsAdmin.garde(src)
    local ciblePresente = cible and GfDroitsAdmin.garde(cible)
    if not present() or (ciblePresente and not ciblePresente()) then return false end
    if src == 0 then return true end
    local ok, admin = pcall(function() return core:Peut(src, action, cible) end)
    if not present() or (ciblePresente and not ciblePresente()) then return false end
    if ok and admin == true then return true end
    if not silencieux then GfAudit.refus(src, action, GetGameTimer()) end
    return false
end

function GfDroitsAdmin.voituresDeclarees()
    if GetResourceState('gf_vehicles') ~= 'started' then return {} end
    local ok, liste = pcall(function() return exports.gf_vehicles:GetVehicles() end)
    local voitures = {}
    for _, v in ipairs(ok and type(liste) == 'table' and liste or {}) do
        if type(v) == 'table' and type(v.model) == 'string' then
            voitures[#voitures + 1] = { model = v.model, label = v.label or v.model, marque = v.marque }
        end
    end
    return voitures
end
