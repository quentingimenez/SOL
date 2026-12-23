-- =============================================================================
--  gf_stats - SERVEUR
--  Écrit les statistiques à vie des joueurs dans MariaDB (via oxmysql).
--
--  Alimenté par deux événements émis par les modes :
--    gf:modeKill   { mode, victim, killer }  killer vaut false si le kill
--                  n'est pas crédité (suicide, coéquipier, hors zone)
--    gf:matchEnded { mode, map, participants } chaque fiche donne le compte
--                  confirmé, le pseudo à l'inscription et la victoire éventuelle.
--
--  Table : gf_stats_players (voir gf_db/migrations/0001_gf_stats_players.sql)
-- =============================================================================

-- Attend que gf_db ait appliqué les migrations avant la première requête.
-- L'export peut manquer (ressource absente ou erreur) : on ne plante jamais.
local function attendreSchema()
    local limite = GetGameTimer() + 60000
    while true do
        local ok, pret = pcall(function()
            return exports.gf_db:Pret()
        end)
        if ok and pret then return true end
        if GetGameTimer() >= limite then
            print('[gf_stats] schéma gf_db non prêt après 60 s, écritures en attente')
            return false
        end
        Wait(500)
    end
end

-- Un lot est immuable dès sa première tentative. Si la réponse au COMMIT
-- se perd, la même clé permet de vérifier le résultat sans compter deux fois.
local enAttente, debut, fin = {}, 1, 0
local tentative, planifie
local traiter

local function programmer(delai)
    if planifie or tentative or debut > fin then return end
    planifie = true
    SetTimeout(delai, function()
        planifie = false
        traiter()
    end)
end

-- Les exceptions du rappel peuvent contenir les paramètres SQL. Renvoyer
-- un refus explicite au pilote avant qu'il journalise l'exception.
local function transaction(operation)
    return MySQL.startTransaction(function(sql)
        local ok, accord = pcall(operation, sql)
        return ok and accord == true
    end)
end

local function ecrire(lot, ticket)
    if not exports.gf_db:Pret() then return false end
    local cle = lot.cle or MySQL.scalar.await('SELECT UUID()')
    if not cle or tentative ~= ticket then return false end
    lot.cle = cle
    return transaction(function(sql)
        local reserve = sql('INSERT IGNORE INTO gf_stats_lots (cle) VALUES (?)', { cle })
        if not reserve then return false end
        if reserve.affectedRows == 0 then
            local existant = sql('SELECT cle FROM gf_stats_lots WHERE cle = ?', { cle })
            return existant and existant[1] and existant[1].cle == cle or false
        end
        if reserve.affectedRows ~= 1 then return false end
        for _, valeur in ipairs(lot) do
            local resultat = sql(valeur.sql, valeur.params)
            if not resultat or not resultat.affectedRows or resultat.affectedRows < 1 then return false end
        end
        return tentative == ticket
    end)
end

traiter = function()
    local lot = enAttente[debut]
    if not lot or tentative then return end
    local ticket = {}
    tentative, lot.ferme = ticket, true
    SetTimeout(35000, function()
        if tentative ~= ticket then return end
        tentative = nil
        programmer(1000)
    end)
    local ok, resultat = pcall(ecrire, lot, ticket)
    if tentative ~= ticket then return end
    tentative = nil
    if not ok or resultat ~= true then
        if not lot.signale then
            lot.signale = true
            print('[gf_stats] lot de statistiques non confirmé, nouvel essai prévu')
        end
        return programmer(2000)
    end
    if lot.participants then print(('[gf_stats] %d joueur(s) enregistré(s)'):format(lot.participants)) end
    enAttente[debut] = nil
    debut = debut + 1
    if debut > fin then debut, fin = 1, 0 end
    programmer(0)
end

local function execute(query, params, participant)
    local lot = enAttente[fin]
    if not lot or lot.ferme or #lot >= 100 then
        lot = {}
        fin = fin + 1
        enAttente[fin] = lot
    end
    lot[#lot + 1] = { sql = query, params = params }
    if participant then lot.participants = (lot.participants or 0) + 1 end
    programmer(100)
end

-- L'identité ne vient jamais d'un événement client.
local function identifierOf(src)
    local ok, id, jeton, uid = pcall(function() return exports.gf_db:Session(src) end)
    if ok then return id, jeton, uid end
end

local function nameOf(src)
    local nom = GetPlayerName(src) or '?'
    local taille = utf8.len(nom)
    if not taille then return '?' end
    return taille > 64 and nom:sub(1, utf8.offset(nom, 65) - 1) or nom
end

-- Une fonction passée à un export par une autre ressource arrive comme une
-- référence de fonction FiveM : une table avec __call, pas une fonction Lua.
-- Tester seulement type(rappel) laissait l'appelant sans réponse.
local function estAppelable(valeur)
    if type(valeur) == 'function' then return true end
    local meta = getmetatable(valeur)
    return type(meta) == 'table' and rawget(meta, '__call') ~= nil
end

-- Partagés avec social.lua (classement et amis) et trefles.lua.
GFStats = {
    identifierOf = identifierOf, nameOf = nameOf, attendreSchema = attendreSchema,
    estAppelable = estAppelable, transaction = transaction,
}

-- Contrat historique conservé pour les autres ressources serveur.
exports('IdentifierOf', function(src) return (identifierOf(src)) end)

local SQL_DEATH = [[
INSERT INTO gf_stats_players (identifier, display_name, deaths)
VALUES (?, ?, 1)
ON DUPLICATE KEY UPDATE display_name = VALUES(display_name), deaths = deaths + 1
]]

local SQL_KILL = [[
INSERT INTO gf_stats_players (identifier, display_name, kills)
VALUES (?, ?, 1)
ON DUPLICATE KEY UPDATE display_name = VALUES(display_name), kills = kills + 1
]]

local SQL_MATCH = [[
INSERT INTO gf_stats_players (identifier, display_name, matches, wins, attack_wins)
VALUES (?, ?, 1, ?, ?)
ON DUPLICATE KEY UPDATE display_name = VALUES(display_name), matches = matches + 1,
    wins = wins + VALUES(wins), attack_wins = attack_wins + VALUES(attack_wins)
]]

AddEventHandler('gf:modeKill', function(data)
    if type(data) ~= 'table' or data.forced or not GfParticipants.valide(data.victim) then return end
    execute(SQL_DEATH, { data.victim.compte, data.victim.nom })
    local tueur = GfParticipants.tueur(data)
    if tueur then execute(SQL_KILL, { tueur.compte, tueur.nom }) end
end)

AddEventHandler('gf:matchEnded', function(data)
    if type(data) ~= 'table' or data.forced then return end
    local participants = GfParticipants.liste(data.participants)
    for _, p in ipairs(participants) do
        local gagne = p.won == true and 1 or 0
        -- Classement du lobby, victoires en attaque de zone seulement.
        execute(SQL_MATCH, { p.compte, p.nom, gagne, data.mode == 'attack' and gagne or 0 }, true)
    end
end)

-- Vérifie la connexion une fois au démarrage (visible dans les logs).
CreateThread(function()
    if not attendreSchema() then return end
    Wait(2000)
    -- Une clé de la ressource précédente n'est plus rejouée. Conserver une
    -- semaine de traces pour permettre le diagnostic, sans aucun identifiant.
    pcall(function() MySQL.update.await('DELETE FROM gf_stats_lots WHERE applique_le < NOW() - INTERVAL 7 DAY') end)
    local ok = pcall(function()
        exports.oxmysql:execute('SELECT 1 AS ok', {}, function(result)
            if result then print('[gf_stats] MariaDB connectée, statistiques persistantes actives')
            else print('[gf_stats] MariaDB sans réponse : vérifie mysql_connection_string') end
        end)
    end)
    if not ok then print('[gf_stats] oxmysql indisponible') end
end)

--- Lit les statistiques d'un joueur (lecture seule, hors chemin chaud).
--- callback(stats) est TOUJOURS appelé exactement une fois.
--- stats = { kills, deaths, matches, wins, memberSince } ou nil si inconnu.
--- L'identifiant complet ne sort jamais de cette ressource ni des logs.
exports('GetPlayerStats', function(src, callback, includeLoadout)
    if not estAppelable(callback) then return end

    local function livrer(stats)
        callback(stats)
    end

    if type(src) ~= 'number' or not GetPlayerName(src) then
        livrer(nil)
        return
    end

    local identifiant, jeton = identifierOf(src)
    if not identifiant then
        livrer(nil)
        return
    end

    local repondu = false
    local function present()
        local actuel, cle = identifierOf(src)
        return actuel == identifiant and cle == jeton
    end
    local function repondre(stats)
        if repondu then return end
        if stats and includeLoadout and GFStats.equipment and present() then
            if not pcall(GFStats.equipment, { stats }) then stats = nil end
            if repondu then return end
        end
        repondu = true
        livrer(stats and present() and stats or nil)
    end
    SetTimeout(5000, function() repondre(nil) end)

    local requete = includeLoadout and [[
        SELECT p.kills, p.deaths, p.matches, p.wins, l.slot1, l.slot2,
               DATE_FORMAT(p.first_seen, '%d/%m/%Y') AS member_since
        FROM (SELECT 1) u
        LEFT JOIN gf_stats_players p ON p.identifier = ?
        LEFT JOIN gf_player_loadout l ON l.identifier = ?
    ]] or [[
        SELECT kills, deaths, matches, wins,
               DATE_FORMAT(first_seen, '%d/%m/%Y') AS member_since
        FROM gf_stats_players WHERE identifier = ?
    ]]

    local ok = pcall(function()
        exports.oxmysql:single(requete, includeLoadout and { identifiant, identifiant } or { identifiant }, function(ligne)
            if type(ligne) ~= 'table' then
                repondre(nil)
                return
            end
            repondre({
                kills = tonumber(ligne.kills) or 0,
                deaths = tonumber(ligne.deaths) or 0,
                matches = tonumber(ligne.matches) or 0,
                wins = tonumber(ligne.wins) or 0,
                memberSince = ligne.member_since or nil,
                slot1 = ligne.slot1, slot2 = ligne.slot2,
            })
        end)
    end)
    if not ok then
        print('[gf_stats] lecture des statistiques impossible')
        repondre(nil)
    end
end)
