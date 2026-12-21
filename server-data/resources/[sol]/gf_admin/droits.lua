-- =============================================================================
--  gf_admin - DROITS DU PANNEAU (serveur)
--  Droits envoyés à la NUI (gf_admin:data) pour cacher ce qui n'est pas permis, et
--  rôle affiché de chaque joueur. Le serveur reste seul juge : chaque action est
--  revérifiée à son arrivée par gf_core (Peut). Aucun identifiant n'est renvoyé.
-- =============================================================================

local core = exports.gf_core

GfDroitsAdmin = {}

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
function GfDroitsAdmin.droitsDe(src)
    local function ouvert(action)
        local ok, permis = pcall(function() return core:Peut(src, action) end)
        return ok and permis == true
    end
    local droits = {}
    for cle, action in pairs(ACTIONS_DROITS) do droits[cle] = ouvert(action) end
    return droits
end

function GfDroitsAdmin.joueurs()
    -- Rôles de toute la liste en une seule lecture (gf_core : Roles), jamais un appel par joueur.
    local ids = {}
    for _, valeur in ipairs(GetPlayers()) do
        local id = tonumber(valeur)
        if id then ids[#ids + 1] = id end
    end
    local okRoles, roles = pcall(function() return core:Roles(ids) end)
    if not okRoles or type(roles) ~= 'table' then roles = {} end
    local players = {}
    for _, id in ipairs(ids) do
        do
            local okMode, mode = pcall(function() return core:GetMode(id) end)
            if not okMode then mode = nil end
            local okTeam, team = pcall(function() return core:GetTeam(id) end)
            if not okTeam then team = nil end
            players[#players + 1] = {
                id = id,
                name = GetPlayerName(id),
                mode = Service.actif(id) and 'service' or mode,
                team = team,
                ping = GetPlayerPing(id),
                role = roles[id] or 'joueur',
            }
        end
    end
    table.sort(players, function(a, b) return a.id < b.id end)
    if Service.completer then Service.completer(players) end
    return players
end
