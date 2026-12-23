-- =============================================================================
--  gf_stats - SOCIAL (serveur)
--  Classement du lobby (victoires en attaque de zone) et liste d'amis.
--
--  Le client (gf_lobby/hub.lua) envoie :
--    gf_stats:leaderboard               classement + rang du joueur
--    gf_stats:friends                   liste d'amis (en ligne ou non)
--    gf_stats:search      (texte)       joueurs connectés dont le pseudo contient le texte
--    gf_stats:addFriend   (UID public)  ajoute un joueur connecté
--    gf_stats:removeFriend (index, révision) retire l'ami de la liste affichée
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
--- joueurs = { { id = <UID>, nom = ..., identifiant = ... }, ... }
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

-- Le cache et les index sont propres à une visite. Seuls les UID publics
-- vont à l'interface, le compte Cfx reste côté serveur.
-- Le lobby peut rester ouvert pendant un redémarrage de gf_stats. Réserver
-- une plage d'entiers sur le serveur avant de remettre la première liste.
-- Ce compteur ne contient aucune donnée joueur et ne part pas au client.
local PLAGE = 1048576
local revision, limite
local function prochaineRevision()
    if revision == limite then
        local debut = GlobalState.gf_stats_prochaine_liste or 0
        if debut > 9007199254740991 - PLAGE then return end -- entiers exacts en JavaScript
        revision, limite = debut, debut + PLAGE
        GlobalState:set('gf_stats_prochaine_liste', limite, false)
    end
    revision = revision + 1
    return revision
end

local function demande(src, nature)
    local visite = GfVisites.lire(src)
    if not visite then return end
    local ok, pret = pcall(function() return exports.gf_db:Pret() end)
    if not ok or not pret or not visite.presente() then return end
    visite.dates = visite.dates or {}
    local maintenant = GetGameTimer()
    if visite.dates[nature] and maintenant - visite.dates[nature] < 250 then return end
    visite.dates[nature] = maintenant
    return visite
end

local function actuelle(v)
    return v.presente()
end

local function envoyer(v, nature, donnees)
    if actuelle(v) then TriggerClientEvent('gf_stats:hub', v.route, nature, donnees) end
end

local function requete(methode, sql, params, suite)
    local ok = pcall(function() exports.oxmysql[methode](exports.oxmysql, sql, params, suite) end)
    if not ok then
        print('[gf_stats] requête sociale impossible')
        suite(nil)
    end
end

local function joueursEnLigne(visiter)
    for _, id in ipairs(GetPlayers()) do
        local src = tonumber(id)
        local identifiant, _, uid = GFStats.identifierOf(src)
        if identifiant and uid then visiter(src, identifiant, uid) end
    end
end

local function listeAmis(v, nature, suite)
    local ticket = {}
    v[nature] = ticket
    requete('query', 'SELECT friend_identifier, friend_name FROM gf_friends WHERE identifier = ?', { v.compte },
        function(lignes)
            if not actuelle(v) or v[nature] ~= ticket then return end
            if type(lignes) ~= 'table' then return envoyer(v, 'error', 'Liste des amis indisponible.') end
            suite(lignes)
        end)
end

local function envoyerAmis(v)
    if not actuelle(v) then return end
    listeAmis(v, 'lecture', function(lignes)
        local enLigne = {}
        if #lignes > 0 then
            local amis = {}
            for _, ligne in ipairs(lignes) do amis[ligne.friend_identifier] = true end
            joueursEnLigne(function(joueur, id, uid)
                if amis[id] then enLigne[id] = { id = uid, nom = GFStats.nameOf(joueur) } end
            end)
        end
        local client, identifiants = GFSocial.amis(lignes, enLigne)
        local version = prochaineRevision()
        if not version then
            v.revision, v.liste = nil, nil
            return envoyer(v, 'error', 'Liste des amis indisponible.')
        end
        for _, ami in ipairs(client) do ami.revision = version end
        v.revision, v.liste = version, identifiants
        envoyer(v, 'friends', client)
    end)
end

RegisterNetEvent('gf_stats:leaderboard', function()
    local v = demande(source, 'leaderboard')
    if not v then return end
    requete('query', [[
        SELECT p.identifier, p.display_name, p.attack_wins, p.wins, p.kills, p.deaths, p.matches,
               l.slot1, l.slot2, DATE_FORMAT(p.first_seen, '%d/%m/%Y') AS member_since
        FROM gf_stats_players p LEFT JOIN gf_player_loadout l ON l.identifier = p.identifier
        WHERE p.matches > 0 ORDER BY p.attack_wins DESC, p.wins DESC, p.kills DESC, p.identifier ASC LIMIT ?
    ]], { GFSocial.TAILLE_CLASSEMENT }, function(lignes)
        if not actuelle(v) then return end
        local top = GFSocial.classement(type(lignes) == 'table' and lignes or {})
        equipment(top)
        local moi = v.compte
        local parId = {}
        for index, row in ipairs(top) do
            local id = lignes[index].identifier
            if id then parId[id] = row end
        end
        if #top > 0 then
            joueursEnLigne(function(_, id, uid)
                local row = parId[id]
                if row then row.onlineId = uid end
            end)
        end
        -- Le ORDER BY départage aussi les ex æquo par identifiant, comme le
        -- COUNT ci-dessous. Le rang est donc déjà connu dans le top.
        local maLigne = parId[moi]
        if maLigne then
            return envoyer(v, 'leaderboard', {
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
            envoyer(v, 'leaderboard', { top = top, me = me })
        end)
    end)
end)

RegisterNetEvent('gf_stats:friends', function()
    local v = demande(source, 'friends')
    if v then envoyerAmis(v) end
end)

RegisterNetEvent('gf_stats:search', function(texte)
    local v = demande(source, 'search')
    if not v then return end
    listeAmis(v, 'recherche', function(lignes)
        local amis = {}
        for _, ligne in ipairs(lignes) do amis[ligne.friend_identifier] = true end
        local joueurs = {}
        joueursEnLigne(function(joueur, id, uid)
            joueurs[#joueurs + 1] = { id = uid, nom = GFStats.nameOf(joueur), identifiant = id }
        end)
        envoyer(v, 'search', GFSocial.rechercher(joueurs, v.uid, texte, amis))
    end)
end)

local function ajouter(v, cible, ami, jeton, nom)
    local message = 'Ajout impossible. Réessaie dans un instant.'
    local valide = GFStats.transaction(function(sql)
        -- Les ajouts concurrents du même compte sont sérialisés même pendant
        -- une reconnexion. Une lecture indisponible ne vaut jamais zéro ami.
        local titulaire = sql('SELECT identifier FROM gf_comptes WHERE identifier = ? FOR UPDATE', { v.compte })
        if not titulaire or not titulaire[1] then return false end
        local lignes = sql('SELECT COUNT(*) AS total FROM gf_friends WHERE identifier = ?', { v.compte })
        local total = lignes and lignes[1] and tonumber(lignes[1].total)
        if not total then return false end
        if total >= GFSocial.MAX_AMIS then
            message = ('Tu as déjà %d amis.'):format(GFSocial.MAX_AMIS)
            return false
        end
        if not actuelle(v) or not exports.gf_db:MemeSession(cible, ami, jeton) then return false end
        local resultat = sql([[INSERT INTO gf_friends (identifier, friend_identifier, friend_name) VALUES (?, ?, ?)
            ON DUPLICATE KEY UPDATE friend_name = VALUES(friend_name)]], { v.compte, ami, nom })
        return resultat ~= nil and resultat.affectedRows ~= nil and actuelle(v)
            and exports.gf_db:MemeSession(cible, ami, jeton) == true
    end)
    return valide == true, message
end

RegisterNetEvent('gf_stats:addFriend', function(uid)
    local v = demande(source, 'addFriend')
    if not v or type(uid) ~= 'number' then return end
    local trouve, cible = pcall(function() return exports.gf_db:Route(uid) end)
    if not trouve or not cible or cible == v.route then return end
    local ami, jeton, titulaire = GFStats.identifierOf(cible)
    if not ami or ami == v.compte or titulaire ~= uid or not actuelle(v) then return end
    local ok, valide, message = pcall(ajouter, v, cible, ami, jeton, GFStats.nameOf(cible))
    if not ok or not valide then return envoyer(v, 'error', message or 'Ajout impossible.') end
    envoyerAmis(v)
end)

RegisterNetEvent('gf_stats:removeFriend', function(index, version)
    local v = demande(source, 'removeFriend')
    if not v or not v.liste or version ~= v.revision or type(index) ~= 'number' or index % 1 ~= 0 then return end
    local ami = v.liste[index]
    if not ami then return end
    v.liste, v.lecture = nil, nil
    requete('execute', 'DELETE FROM gf_friends WHERE identifier = ? AND friend_identifier = ?', { v.compte, ami },
        function(resultat)
            if type(resultat) ~= 'table' or resultat.affectedRows ~= 1 then
                envoyer(v, 'error', 'Suppression non confirmée. Vérifie la liste actualisée.')
            end
            envoyerAmis(v)
        end)
end)
