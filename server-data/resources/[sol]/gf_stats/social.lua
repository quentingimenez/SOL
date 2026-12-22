-- =============================================================================
--  gf_stats - SOCIAL (serveur)
--  Classement du lobby (victoires en attaque de zone) et liste d'amis.
--
--  Le client (gf_lobby/hub.lua) envoie :
--    gf_stats:leaderboard               classement + rang du joueur
--    gf_stats:friends                   liste d'amis (en ligne ou non)
--    gf_stats:search      (texte)       joueurs connectés dont le pseudo contient le texte
--    gf_stats:addFriend   (id serveur)  ajoute un joueur connecté
--    gf_stats:removeFriend (index)      retire l'ami à cette place de la dernière liste
--  et reçoit gf_stats:hub (type, données). Aucun identifiant (licence) ne
--  quitte le serveur : un ami se désigne par sa place dans la liste envoyée.
--
--  Tables : gf_stats_players.attack_wins, gf_friends (migration 0006).
-- =============================================================================

GFSocial = {}

GFSocial.MAX_AMIS = 100
GFSocial.MAX_RESULTATS = 20
GFSocial.TAILLE_CLASSEMENT = 50

--- Texte de recherche nettoyé : minuscules, 32 caractères au plus.
function GFSocial.normaliser(texte)
    if type(texte) ~= 'string' then return '' end
    return texte:lower():gsub('^%s+', ''):gsub('%s+$', ''):sub(1, 32)
end

--- Joueurs connectés dont le pseudo contient la recherche (sans le demandeur).
--- joueurs = { { id = <serveur>, nom = ..., identifiant = ... }, ... }
--- amis = { [identifiant] = true } ; recherche vide = tous les joueurs.
function GFSocial.rechercher(joueurs, moi, recherche, amis)
    local texte = GFSocial.normaliser(recherche)
    local resultat = {}
    for _, joueur in ipairs(joueurs) do
        if joueur.id ~= moi and (texte == '' or joueur.nom:lower():find(texte, 1, true)) then
            resultat[#resultat + 1] = { id = joueur.id, name = joueur.nom, friend = amis[joueur.identifiant] == true }
        end
    end
    table.sort(resultat, function(a, b) return a.name:lower() < b.name:lower() end)
    while #resultat > GFSocial.MAX_RESULTATS do table.remove(resultat) end
    return resultat
end

--- Liste d'amis pour le client : en ligne d'abord, puis par nom.
--- lignes = { { friend_identifier, friend_name }, ... } ; enLigne = { [identifiant] = { id, nom } }
--- Renvoie la liste envoyée et, dans le même ordre, les identifiants gardés au serveur.
function GFSocial.amis(lignes, enLigne)
    local liste = {}
    for _, ligne in ipairs(lignes) do
        local present = enLigne[ligne.friend_identifier]
        liste[#liste + 1] = {
            identifiant = ligne.friend_identifier,
            name = present and present.nom or (ligne.friend_name ~= '' and ligne.friend_name or '?'),
            online = present ~= nil,
        }
    end
    table.sort(liste, function(a, b)
        if a.online ~= b.online then return a.online end
        return a.name:lower() < b.name:lower()
    end)
    local client, identifiants = {}, {}
    for i, ami in ipairs(liste) do
        client[i] = { name = ami.name, online = ami.online }
        identifiants[i] = ami.identifiant
    end
    return client, identifiants
end

--- Classement : rang, pseudo, victoires en attaque, victoires, kills.
function GFSocial.classement(lignes)
    local top = {}
    for i, ligne in ipairs(lignes) do
        top[i] = {
            rank = i,
            name = (ligne.display_name ~= nil and ligne.display_name ~= '') and ligne.display_name or '?',
            attackWins = tonumber(ligne.attack_wins) or 0,
            wins = tonumber(ligne.wins) or 0,
            kills = tonumber(ligne.kills) or 0,
            deaths = tonumber(ligne.deaths) or 0,
            matches = tonumber(ligne.matches) or 0,
            memberSince = ligne.member_since,
            slot1 = ligne.slot1, slot2 = ligne.slot2,
        }
    end
    return top
end

-- Le reste ne s'exécute que dans FXServer (les tests chargent seulement GFSocial).
if type(RegisterNetEvent) ~= 'function' or type(GFStats) ~= 'table' then return end

local function publicLoadout(row, catalog, defaults)
    local result, seen = {}, {}
    local function add(id)
        local weapon = catalog[id]
        if weapon and not seen[id] and #result < 2 then
            result[#result + 1] = { name = weapon.name, label = weapon.label }
            seen[id] = true
        end
    end
    add(row.slot1)
    add(row.slot2)
    for _, id in ipairs(defaults) do add(id) end
    row.weapons = result
    row.slot1, row.slot2 = nil, nil
end

local function equipment(rows)
    if #rows == 0 or GetResourceState('gf_core') ~= 'started' then return end
    local ok, weapons, defaults = pcall(function()
        return exports.gf_core:GetWeaponCatalog(), exports.gf_core:GetStarterWeapons()
    end)
    if not ok or type(weapons) ~= 'table' or type(defaults) ~= 'table' then return end
    local catalog = {}
    for _, weapon in ipairs(weapons) do catalog[weapon.id] = weapon end
    for _, row in ipairs(rows) do publicLoadout(row, catalog, defaults) end
end
GFStats.equipment = equipment

local derniereListe = {} -- [src] = identifiants des amis, dans l'ordre envoyé
local derniereDemande = {} -- [src][type] = GetGameTimer(), anti-spam par type de demande

local function trop(src, type)
    local maintenant = GetGameTimer()
    local par = derniereDemande[src] or {}
    derniereDemande[src] = par
    if par[type] and maintenant - par[type] < 250 then return true end
    par[type] = maintenant
    return false
end

local function envoyer(src, type, donnees)
    TriggerClientEvent('gf_stats:hub', src, type, donnees)
end

local function requete(methode, sql, params, suite)
    local ok, err = pcall(function() exports.oxmysql[methode](exports.oxmysql, sql, params, suite) end)
    if not ok then
        print(('[gf_stats] requête sociale impossible : %s'):format(tostring(err)))
        suite(nil)
    end
end

local function joueursEnLigne(visiter)
    for _, id in ipairs(GetPlayers()) do
        local src = tonumber(id)
        local identifiant = src and GFStats.identifierOf(src)
        if identifiant then visiter(src, identifiant) end
    end
end

local function listeAmis(src, suite)
    local moi = GFStats.identifierOf(src)
    if not moi then return suite({}) end
    requete('query', 'SELECT friend_identifier, friend_name FROM gf_friends WHERE identifier = ?', { moi },
        function(lignes) suite(type(lignes) == 'table' and lignes or {}) end)
end

local function envoyerAmis(src)
    listeAmis(src, function(lignes)
        local enLigne = {}
        if #lignes > 0 then
            local amis = {}
            for _, ligne in ipairs(lignes) do amis[ligne.friend_identifier] = true end
            joueursEnLigne(function(joueur, id)
                if amis[id] then enLigne[id] = { id = joueur, nom = GFStats.nameOf(joueur) } end
            end)
        end
        local client, identifiants = GFSocial.amis(lignes, enLigne)
        derniereListe[src] = identifiants
        envoyer(src, 'friends', client)
    end)
end

RegisterNetEvent('gf_stats:leaderboard', function()
    local src = source
    if trop(src, 'leaderboard') then return end
    requete('query', [[
        SELECT p.identifier, p.display_name, p.attack_wins, p.wins, p.kills, p.deaths, p.matches,
               l.slot1, l.slot2, DATE_FORMAT(p.first_seen, '%d/%m/%Y') AS member_since
        FROM gf_stats_players p LEFT JOIN gf_player_loadout l ON l.identifier = p.identifier
        WHERE p.matches > 0 ORDER BY p.attack_wins DESC, p.wins DESC, p.kills DESC, p.identifier ASC LIMIT ?
    ]], { GFSocial.TAILLE_CLASSEMENT }, function(lignes)
        local top = GFSocial.classement(type(lignes) == 'table' and lignes or {})
        equipment(top)
        local moi = GFStats.identifierOf(src)
        local parId = {}
        for index, row in ipairs(top) do
            local id = lignes[index].identifier
            if id then parId[id] = row end
        end
        if #top > 0 then
            joueursEnLigne(function(joueur, id)
                local row = parId[id]
                if row then row.onlineId = joueur end
            end)
        end
        if not moi then return envoyer(src, 'leaderboard', { top = top }) end
        -- Le ORDER BY départage aussi les ex æquo par identifiant, comme le
        -- COUNT ci-dessous. Le rang est donc déjà connu dans le top.
        local maLigne = parId[moi]
        if maLigne then
            return envoyer(src, 'leaderboard', {
                top = top, me = { rank = maLigne.rank, attackWins = maLigne.attackWins },
            })
        end
        requete('single', [[
            SELECT attack_wins, 1 + (SELECT COUNT(*) FROM gf_stats_players o
                WHERE o.matches > 0 AND (
                    o.attack_wins > p.attack_wins OR
                    (o.attack_wins = p.attack_wins AND o.wins > p.wins) OR
                    (o.attack_wins = p.attack_wins AND o.wins = p.wins AND o.kills > p.kills) OR
                    (o.attack_wins = p.attack_wins AND o.wins = p.wins AND o.kills = p.kills
                     AND o.identifier < p.identifier))) AS rang
            FROM gf_stats_players p WHERE p.identifier = ? AND p.matches > 0
        ]], { moi }, function(ligne)
            local me = type(ligne) == 'table' and { rank = tonumber(ligne.rang) or 0,
                attackWins = tonumber(ligne.attack_wins) or 0 } or nil
            envoyer(src, 'leaderboard', { top = top, me = me })
        end)
    end)
end)

RegisterNetEvent('gf_stats:friends', function()
    local src = source
    if trop(src, 'friends') then return end
    envoyerAmis(src)
end)

RegisterNetEvent('gf_stats:search', function(texte)
    local src = source
    if trop(src, 'search') then return end
    listeAmis(src, function(lignes)
        local amis = {}
        for _, ligne in ipairs(lignes) do amis[ligne.friend_identifier] = true end
        local joueurs = {}
        joueursEnLigne(function(joueur, id)
            joueurs[#joueurs + 1] = { id = joueur, nom = GFStats.nameOf(joueur), identifiant = id }
        end)
        envoyer(src, 'search', GFSocial.rechercher(joueurs, src, texte, amis))
    end)
end)

RegisterNetEvent('gf_stats:addFriend', function(cible)
    local src = source
    if trop(src, 'addFriend') then return end
    cible = tonumber(cible)
    if not cible or cible == src or not GetPlayerName(cible) then return end
    local moi, ami = GFStats.identifierOf(src), GFStats.identifierOf(cible)
    if not moi or not ami or moi == ami then return end
    listeAmis(src, function(lignes)
        if #lignes >= GFSocial.MAX_AMIS then
            return envoyer(src, 'error', ('Tu as déjà %d amis.'):format(GFSocial.MAX_AMIS))
        end
        requete('execute', [[
            INSERT INTO gf_friends (identifier, friend_identifier, friend_name) VALUES (?, ?, ?)
            ON DUPLICATE KEY UPDATE friend_name = VALUES(friend_name)
        ]], { moi, ami, GFStats.nameOf(cible) }, function() envoyerAmis(src) end)
    end)
end)

RegisterNetEvent('gf_stats:removeFriend', function(index)
    local src = source
    if trop(src, 'removeFriend') then return end
    local identifiants = derniereListe[src]
    local ami = type(index) == 'number' and identifiants and identifiants[math.floor(index)]
    local moi = GFStats.identifierOf(src)
    if not ami or not moi then return end
    requete('execute', 'DELETE FROM gf_friends WHERE identifier = ? AND friend_identifier = ?', { moi, ami },
        function() envoyerAmis(src) end)
end)

AddEventHandler('playerDropped', function()
    derniereListe[source] = nil
    derniereDemande[source] = nil
end)
