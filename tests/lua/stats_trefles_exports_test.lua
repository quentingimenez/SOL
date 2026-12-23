-- =============================================================================
--  gf_stats - trèfles : exports DepenserTrefles et GagnerTrefles (pass de
--  combat, consommé par gf_pass). Le vrai trefles.lua est exécuté dans le bac
--  à sable tests/lua/lib/fivem.lua : oxmysql et gf_core sont des faux qui
--  capturent les requêtes et notifications, GFEconomie et GFStats des factices
--  (montantOffret reflète le contrat [1, DON_MAX] de economie.lua ; la borne
--  vit ici pour le sabotage V3). Aucune autre règle du fichier n'est recopiée.
--  Lancement (racine du dépôt) : lua5.4 tests/lua/stats_trefles_exports_test.lua
-- =============================================================================

local RACINE = os.getenv('GF_ROOT') or '.'
package.path = RACINE .. '/tests/lua/lib/?.lua;' .. package.path

local F = require('fivem')
local T = require('assert')

local RESSOURCE = 'server-data/resources/[sol]/gf_stats/'

-- Borne de GFEconomie.montantOffert (economie.lua : DON_MAX = 1000000).
-- Sabotage V3 : relâcher cette borne à 10 000 000 doit rougir les cas
-- « montant > 1 000 000 » ci-dessous.
local DON_MAX = 1000000

-- Joueur 5 : connecté (nom connu) mais sans identifiant ; 99 : jamais connecté.
local NOMS = { [1] = 'Alice', [2] = 'Bob', [3] = 'Carole', [4] = 'David', [5] = 'SansId' }

local function identifierFaux(src)
    if src == 5 or NOMS[src] == nil then return nil end
    return 'fivem:710' .. tostring(src), 'visite-' .. src, 60 + src
end

-- Bac à sable : base factice (verdicts un par requête, 'PANNE' = échec oxmysql),
-- notifications et prints captés, événements réseau dans sb.sent.
local function participant(id, gagne)
    local compte, jeton, uid = identifierFaux(id)
    return { compte = compte, jeton = jeton, uid = uid, nom = NOMS[id], won = gagne }
end

local function serveur()
    local requetes = {}
    local verdicts = {}
    local notifications = {}
    local prints = {}
    local commandes = {}

    local oxmysql = {}
    for _, methode in ipairs({ 'scalar', 'update', 'execute', 'insert' }) do
        oxmysql[methode] = function(_, sql, params, suite)
            requetes[#requetes + 1] = { methode = methode, sql = sql, params = params }
            local verdict = table.remove(verdicts, 1)
            if verdict == nil then error('requête SQL imprévue : ' .. methode) end
            if verdict == 'PANNE' then
                return suite(nil)
            end
            suite(verdict)
        end
    end

    local GFEconomie = {
        REPRISE_MAX = 300,
        GAINS = { redzone_kill = 10, redzone_win = 30 }, MIN_JOUEURS_VICTOIRE = 2,
        etat = function(secondes) return { mult = 1, secondes = secondes } end,
        reprise = function() return 0 end,
        gain = function(base) return base end,
    }
    function GFEconomie.montantOffert(valeur)
        local montant = tonumber(valeur)
        if not montant or montant ~= montant then return nil end
        montant = math.floor(montant)
        if montant < 1 or montant > DON_MAX then return nil end
        return montant
    end

    local base = require('comptes')(nil, identifierFaux)
    for i = 1, 4 do base:Session(i) end
    local sb = F.sandbox({
        resource = 'gf_stats',
        globals = {
            GFStats = { identifierOf = identifierFaux, estAppelable = function(v) return type(v) == 'function' end },
            GFEconomie = GFEconomie,
            GetPlayerName = function(id) return NOMS[id] end,
            GetPlayers = function() return { '1', '2', '3', '4', '5' } end,
            GetResourceState = function(nom) return nom == 'gf_db' and 'started' or 'missing' end,
            RegisterCommand = function(nom, fn) commandes[nom] = fn end,
            print = function(...)
                local parties = {}
                for i = 1, select('#', ...) do parties[i] = tostring((select(i, ...))) end
                prints[#prints + 1] = table.concat(parties, ' ')
            end,
        },
        exports = {
            gf_db = base, oxmysql = oxmysql,
            gf_core = {
                Notify = function(_, src, texte, options)
                    notifications[#notifications + 1] = { src = src, texte = texte, options = options }
                end,
                IsAdmin = function() return false end,
                GetWeaponCatalog = function() return {} end,
                GetStarterWeapons = function() return {} end,
            },
        },
    })
    sb:load('server-data/resources/[sol]/gf_db/participants.lua')
    sb:load('server-data/resources/[sol]/gf_db/visites.lua')
    sb:load(RESSOURCE .. 'transactions.lua')
    sb:load(RESSOURCE .. 'trefles.lua')

    sb.requetes = requetes
    sb.verdicts = verdicts
    sb.notifications = notifications
    sb.prints = prints
    sb.commandes = commandes
    return sb
end

-- Événements réseau envoyés sous ce nom (TriggerClientEvent).
local function evenements(sb, nom)
    local liste = {}
    for _, envoi in ipairs(sb.sent) do
        if envoi.nom == nom then liste[#liste + 1] = envoi end
    end
    return liste
end

-- Lance un handler serveur comme si `src` en était la source.
local function depuis(sb, src, nom, ...)
    sb.env.source = src
    local handlers = sb.events[nom]
    assert(handlers and handlers[1], 'handler absent : ' .. nom)
    handlers[1](...)
end

-- Demande d'état économie du joueur `src` (anti-spam : 400 ms).
local function demanderEtat(sb, src)
    sb:advance(500)
    depuis(sb, src, 'gf_stats:economy')
end

-- Invoque l'export avec une suite qui capture la réponse. La suite est
-- ajoutée à la fin des arguments via table.unpack : `fn(..., suite)` ne
-- convient pas car un `...` hors dernière position est ajusté à une seule
-- valeur par Lua.
local function invoquer(fn, ...)
    local reponse = { appelle = false, n = 0, args = {} }
    local n = select('#', ...)
    local args = { ... }
    args[n + 1] = function(...)
        reponse.appelle = true
        reponse.n = select('#', ...)
        for i = 1, reponse.n do reponse.args[i] = select(i, ...) end
    end
    fn(table.unpack(args, 1, n + 1))
    return reponse
end

-- Vrai si l'export existe ; sinon compte un échec (passage rouge attendu
-- avant l'implémentation) et le cas est sauté.
local function exportPresent(sb, nom)
    if type(sb.provided[nom]) == 'function' then return true end
    T.check(false, "export " .. nom .. " enregistré")
    return false
end

-- Un fragment exact (find sans motifs) doit apparaître dans le SQL.
local function contientSQL(sb, i, fragment, message)
    local requete = sb.requetes[i]
    T.check(requete ~= nil and requete.sql:find(fragment, 1, true) ~= nil, message)
end

-- ---------------------------------------------------------------- enregistrements
do
    local sb = serveur()
    for _, nom in ipairs({ 'playerJoining', 'playerDropped', 'gf:modeKill', 'gf:matchEnded',
        'gf_stats:economy', 'gf_stats:crates', 'gf_stats:openCrate' }) do
        T.check(sb.events[nom] ~= nil and sb.events[nom][1] ~= nil, 'handler présent : ' .. nom)
    end
    T.check(type(sb.commandes.trefles) == 'function', "commande trefles enregistrée")
    T.check(type(sb.provided.OffrirTrefles) == 'function', 'export OffrirTrefles conservé')
end

-- ---------------------------------------------------------------- comportements existants
do
    local sb = serveur()
    for _, mode in ipairs({ 'domination', 'attack', 'redzone' }) do
        depuis(sb, 0, 'gf:modeKill', { mode = mode, forced = true, killer = participant(1), victim = participant(2) })
        depuis(sb, 0, 'gf:matchEnded', { mode = mode, forced = true, participants = { participant(1, true), participant(2) } })
    end
    T.equal(#sb.requetes, 0, 'aucun trèfle en partie forcée')
    T.equal(#sb.notifications, 0, 'aucune notification de gain en partie forcée')
end

-- L'adresse et même l'UID public ne suffisent pas à remettre une notification.
for _, changement in ipairs({ 'compte', 'jeton' }) do
    local sb = serveur()
    local alice, bob = participant(1, true), participant(2)
    sb.env.exports.gf_db.Session = function()
        local id = changement == 'compte' and 'fivem:975' or alice.compte
        return id, 'nouvelle-visite', alice.uid
    end
    sb.verdicts[1], sb.verdicts[2] = 1, 1
    depuis(sb, 0, 'gf:modeKill', { mode = 'redzone', victim = bob, killer = alice })
    depuis(sb, 0, 'gf:matchEnded', { mode = 'redzone', participants = { alice, bob, alice } })
    T.equal(#sb.requetes, 2, 'seuls les deux crédits sont écrits, changement de ' .. changement)
    for i, gain in ipairs({ 10, 30 }) do
        T.deepEqual((sb.requetes[i] or {}).params, { 'fivem:7101', gain, gain }, 'crédit au compte confirmé')
    end
    T.equal(#sb.notifications, 0, 'aucune notification à une autre visite')
    T.equal(#evenements(sb, 'gf_stats:hub'), 0, 'aucun solde à une autre visite')
    depuis(sb, 0, 'gf:modeKill', { mode = 'redzone', victim = 2, killer = 1 })
    depuis(sb, 0, 'gf:matchEnded', { mode = 'redzone', participants = { alice, alice } })
    T.equal(#sb.requetes, 2, 'aucun gain en solo ou par adresse de connexion')
end

-- crediter (gf:modeKill) : crédit upsert avec earned, notification avec mult.
do
    local sb = serveur()
    sb.verdicts[1] = 1   -- upsert
    sb.verdicts[2] = 42  -- solde relu
    depuis(sb, 1, 'gf:modeKill', { killer = participant(1), victim = participant(2), mode = 'redzone' })
    T.equal(#sb.requetes, 2, 'crediter : upsert puis relecture du solde')
    T.equal(sb.requetes[1].methode, 'execute', 'crediter : upsert en execute')
    contientSQL(sb, 1, 'INSERT INTO gf_trefles (identifier, balance, earned) VALUES (?, ?, ?)',
        'crediter : insertion upsert exacte')
    contientSQL(sb, 1, 'ON DUPLICATE KEY UPDATE balance = balance + VALUES(balance), earned = earned + VALUES(earned)',
        'crediter : earned suivi à la hausse')
    T.deepEqual(sb.requetes[1].params, { 'fivem:7101', 10, 10 }, 'crediter : base × mult')
    T.equal(#sb.notifications, 1, 'crediter : une notification')
    T.equal(sb.notifications[1].texte, '+10 trèfles · élimination', 'crediter : texte exact')
    T.deepEqual(sb.notifications[1].options, {
        title = 'Trèfles', level = 'success', clovers = 10, mult = 1, reason = 'élimination',
    }, 'crediter : options complètes')
    local etat = evenements(sb, 'gf_stats:hub')
    T.equal(#etat, 1, 'crediter : état envoyé une fois')
    T.equal(etat[1] and etat[1].args[2] and etat[1].args[2].balance, 42, 'crediter : solde relayé')
end

-- OffrirTrefles : même requête et même notification qu'avant le lot.
do
    local sb = serveur()
    sb.verdicts[1] = 1
    sb.verdicts[2] = 25
    local credites
    sb.provided.OffrirTrefles({ 62 }, 25, function(n) credites = n end)
    T.equal(credites, 1, 'offrir : un joueur crédité')
    T.equal(#sb.requetes, 2, 'offrir : upsert puis relecture')
    contientSQL(sb, 1, 'INSERT INTO gf_trefles (identifier, balance) VALUES (?, ?)', 'offrir : insertion exacte')
    T.deepEqual(sb.requetes[1].params, { 'fivem:7102', 25 }, 'offrir : paramètres exacts')
    T.equal(#sb.notifications, 1, 'offrir : joueur prévenu')
    T.equal(sb.notifications[1].texte, '+25 trèfles offerts par un administrateur.', 'offrir : texte exact')
end

-- Le compte de la cible est conservé dans la trace, même si sa visite est terminée.
do
    local sb = serveur()
    local trace
    sb.env.GetResourceState = function() return 'started' end
    sb.env.exports.gf_admin = { PreparerAction = function(_, _, action, src)
        local compte = sb.env.exports.gf_db:Session(src)
        return function(details) trace = { action, compte, details } end
    end }
    local cible = sb.env.exports.gf_db:Session(3)
    sb.env.exports.oxmysql.execute = function(_, _, _, suite)
        sb.env.exports.gf_db.Session = function() end
        suite(1)
    end
    sb.commandes.trefles(0, { '63', '7' })
    T.check(trace and trace[1] == 'trefles' and trace[2] == cible and trace[3] == 'montant=7',
        'don de trèfles confirmé journalisé après le départ')
    T.equal(#sb.notifications, 0, 'aucune notification tardive')
end

-- Commande console « trefles <uid> <montant> » : compte rendu inchangé.
do
    local sb = serveur()
    sb.verdicts[1] = 1
    sb.verdicts[2] = 7
    sb.commandes.trefles(0, { '63', '7' })
    T.equal(#sb.requetes, 2, 'commande trefles : écriture puis relecture')
    T.equal(#sb.prints, 1, 'commande trefles : une ligne en console')
    T.equal(sb.prints[1], '[gf_stats] 7 trèfles ajoutés à Carole.', 'commande trefles : compte rendu exact')
    T.equal(#sb.notifications, 1, 'commande trefles : cible prévenue')
end

-- ---------------------------------------------------------------- DepenserTrefles
do
    local s = serveur()
    local ex = s.env.exports
    local session = ex.gf_db.Session
    ex.gf_core.Peut = function()
        ex.gf_db.Session = function(self, id)
            local compte, jeton, uid = session(self, id)
            if id == 3 then jeton = 'retour' end
            return compte, jeton, uid
        end
        return true
    end
    s.commandes.trefles(1, { '63', '100' })
    T.equal(#s.requetes, 0, 'aucun don à un joueur revenu pendant les droits')
end
for _, moment in ipairs({ 'droits', 'journal' }) do
    local sb = serveur()
    sb.env.GetResourceState = function() return 'started' end
    local ex, session = sb.env.exports, sb.env.exports.gf_db.Session
    local function reloger()
        ex.gf_db.Session = function(self, src)
            if src == 1 then return 'fivem:2001', 'remplaçant', 81 end
            return session(self, src)
        end
        return true
    end
    ex.gf_core.Peut = moment == 'droits' and reloger or function() return true end
    ex.gf_admin = { PreparerAction = moment == 'journal' and reloger or function() end }
    sb.commandes.trefles(1, { '63', '7' })
    T.equal(#sb.requetes, 0, 'aucun don de trèfles après changement pendant ' .. moment)
end

-- Débit réussi : le cache du solde est invalidé puis relu à la nouvelle valeur.
do
    local sb = serveur()
    if exportPresent(sb, 'DepenserTrefles') then
        sb.verdicts[1] = 1000 -- préchauffe du cache de solde
        demanderEtat(sb, 1)
        sb.verdicts[1] = 1    -- UPDATE touche une ligne
        sb.verdicts[2] = 900  -- nouveau solde relu
        local r = invoquer(sb.provided.DepenserTrefles, 61, 100, 'pass de combat : palier 3')
        T.check(r.appelle, 'dépense : suite appelée')
        T.equal(r.n, 2, 'dépense : suite(true, solde) à deux arguments')
        T.equal(r.args[1], true, 'dépense : succès')
        T.equal(r.args[2], 900, 'dépense : nouveau solde rendu')
        T.equal(#sb.requetes, 3, 'dépense : lecture initiale, UPDATE, relecture')
        local maj = sb.requetes[2]
        T.equal(maj.methode, 'update', 'dépense : débit en update')
        contientSQL(sb, 2, 'UPDATE gf_trefles SET balance = balance - ?, spent = spent + ?',
            'dépense : débit du solde et du compteur spent')
        contientSQL(sb, 2, 'WHERE identifier = ? AND balance >= ?',
            'dépense : garde atomique balance >= ?')
        T.deepEqual(maj.params, { 100, 100, 'fivem:7101', 100 }, 'dépense : paramètres exacts')
        T.equal(sb.requetes[3].methode, 'scalar', 'dépense : relecture du solde après débit')
        T.equal(#sb.notifications, 1, 'dépense : une notification')
        T.equal(sb.notifications[1].texte, '-100 trèfles · pass de combat : palier 3', 'dépense : texte exact')
        T.deepEqual(sb.notifications[1].options, {
            title = 'Trèfles', level = 'success', reason = 'pass de combat : palier 3',
        }, 'dépense : sans champ clovers')
        local etats = evenements(sb, 'gf_stats:hub')
        T.equal(#etats, 2, 'dépense : état avant et après')
        T.equal(etats[2] and etats[2].args[2] and etats[2].args[2].balance, 900,
            'dépense : cache de solde invalidé puis relu à 900')
        T.equal(#sb.prints, 0, 'dépense : aucun journal au succès')
    end
end

-- Débit refusé : le solde n'a pas bougé, mais l'état est quand même renvoyé.
do
    local sb = serveur()
    if exportPresent(sb, 'DepenserTrefles') then
        sb.verdicts[1] = 0  -- UPDATE touche zéro ligne
        sb.verdicts[2] = 50 -- solde relu pour l'état
        local r = invoquer(sb.provided.DepenserTrefles, 61, 100, 'caisse')
        T.check(r.appelle, 'dépense refusée : suite appelée')
        T.equal(r.n, 2, 'dépense refusée : suite(false, nil)')
        T.equal(r.args[1], false, 'dépense refusée : échec rendu')
        T.equal(r.args[2], nil, 'dépense refusée : aucun solde rendu')
        T.equal(#sb.requetes, 2, 'dépense refusée : UPDATE puis relecture de l état')
        contientSQL(sb, 1, 'WHERE identifier = ? AND balance >= ?', 'dépense refusée : garde atomique présente')
        T.equal(#sb.notifications, 0, 'dépense refusée : aucune notification')
        T.equal(#sb.prints, 1, 'dépense refusée : un journal')
        T.equal(sb.prints[1], '[gf_stats] dépense refusée : solde insuffisant (Alice)',
            'dépense refusée : journal exact, sans identifiant')
        local etat = evenements(sb, 'gf_stats:hub')[1]
        T.equal(etat and etat.args[2] and etat.args[2].balance, 50, 'dépense refusée : solde relu dans l état')
    end
end

-- Montants invalides : refus avant toute requête SQL.
do
    local sb = serveur()
    if exportPresent(sb, 'DepenserTrefles') then
        for _, mauvais in ipairs({ 0, -5, 'abc', true, 1000001, 2000000 }) do
            local r = invoquer(sb.provided.DepenserTrefles, 61, mauvais, 'raison')
            T.check(r.appelle and r.args[1] == false and r.args[2] == nil and r.n == 2,
                ('dépense montant invalide (%s) : suite(false, nil)'):format(tostring(mauvais)))
            T.equal(#sb.requetes, 0, ('dépense montant invalide (%s) : aucune requête'):format(tostring(mauvais)))
            T.equal(#sb.notifications, 0, ('dépense montant invalide (%s) : aucune notification'):format(tostring(mauvais)))
            T.equal(sb.prints[#sb.prints], '[gf_stats] dépense refusée : montant invalide (Alice)',
                ('dépense montant invalide (%s) : journal exact'):format(tostring(mauvais)))
        end
    end
end

-- Cible absente ou sans identifiant : refus avant toute requête, journal sans license.
do
    local sb = serveur()
    if exportPresent(sb, 'DepenserTrefles') then
        for _, cible in ipairs({ 99, 'abc', 1.5 }) do
            local r = invoquer(sb.provided.DepenserTrefles, cible, 100, 'raison')
            T.check(r.appelle and r.args[1] == false and r.args[2] == nil,
                ('dépense cible %s : suite(false, nil)'):format(tostring(cible)))
            T.equal(#sb.requetes, 0, ('dépense cible %s : aucune requête'):format(tostring(cible)))
        end
        T.equal(sb.prints[1], '[gf_stats] dépense refusée : joueur absent', 'dépense cible 99 : journal exact')
        T.equal(sb.prints[2], '[gf_stats] dépense refusée : joueur absent', 'dépense cible abc : journal exact')
        T.equal(sb.prints[3], '[gf_stats] dépense refusée : joueur absent', 'dépense cible 1.5 : journal exact')
        local r = invoquer(sb.provided.DepenserTrefles, 5, 100, 'raison')
        T.check(r.appelle and r.args[1] == false, 'dépense sans identifiant : suite(false, nil)')
        T.equal(#sb.requetes, 0, 'dépense sans identifiant : aucune requête')
        T.equal(sb.prints[4], '[gf_stats] dépense refusée : joueur absent',
            'dépense sans identifiant : journal exact')
    end
end

-- Panne oxmysql : suite(false, nil), pas de notification ni de journal de refus.
do
    local sb = serveur()
    if exportPresent(sb, 'DepenserTrefles') then
        sb.verdicts[1] = 'PANNE'
        local r = invoquer(sb.provided.DepenserTrefles, 61, 100, 'raison')
        T.check(r.appelle and r.args[1] == false and r.args[2] == nil, 'dépense panne SQL : suite(false, nil)')
        T.equal(#sb.requetes, 1, 'dépense panne SQL : la seule tentative de débit')
        T.equal(#sb.notifications, 0, 'dépense panne SQL : aucune notification')
        T.equal(#sb.prints, 0, 'dépense panne SQL : aucun journal de refus')
        T.equal(#evenements(sb, 'gf_stats:hub'), 0, 'dépense panne SQL : aucun état renvoyé')
    end
end

-- Raison : défaut « dépense », puis tronquée à 64 caractères.
do
    local sb = serveur()
    if exportPresent(sb, 'DepenserTrefles') then
        sb.verdicts[1] = 1
        sb.verdicts[2] = 400
        local r = invoquer(sb.provided.DepenserTrefles, 61, 50, nil)
        T.check(r.appelle and r.args[1] == true, 'dépense sans raison : succès')
        T.equal(sb.notifications[1].texte, '-50 trèfles · dépense', 'dépense sans raison : défaut « dépense »')
        T.equal(sb.notifications[1].options.reason, 'dépense', 'dépense sans raison : reason par défaut')
        sb.verdicts[1] = 1
        sb.verdicts[2] = 350
        r = invoquer(sb.provided.DepenserTrefles, 61, 50, string.rep('r', 100))
        T.check(r.appelle and r.args[1] == true, 'dépense raison longue : succès')
        T.equal(sb.notifications[2].texte, '-50 trèfles · ' .. string.rep('r', 64),
            'dépense raison longue : tronquée à 64')
    end
end

-- Suite absente : la dépense fonctionne quand même, sans erreur.
do
    local sb = serveur()
    if exportPresent(sb, 'DepenserTrefles') then
        sb.verdicts[1] = 1
        sb.verdicts[2] = 400
        local ok, err = pcall(function() sb.provided.DepenserTrefles(61, 50, 'test') end)
        T.check(ok, ('dépense sans suite : aucune erreur (%s)'):format(tostring(err)))
        T.equal(#sb.requetes, 2, 'dépense sans suite : débit et relecture effectués')
        T.equal(#sb.notifications, 1, 'dépense sans suite : joueur prévenu')
    end
end

-- ---------------------------------------------------------------- GagnerTrefles
-- Gain réussi : upsert avec earned, notification avec clovers, cache invalidé.
do
    local sb = serveur()
    if exportPresent(sb, 'GagnerTrefles') then
        sb.verdicts[1] = 50  -- préchauffe du cache de solde
        demanderEtat(sb, 2)
        sb.verdicts[1] = 1   -- upsert
        sb.verdicts[2] = 150 -- solde relu
        local r = invoquer(sb.provided.GagnerTrefles, 62, 100, 'palier 1 atteint')
        T.check(r.appelle, 'gain : suite appelée')
        T.equal(r.n, 1, 'gain : suite(true) à un argument')
        T.equal(r.args[1], true, 'gain : succès')
        T.equal(#sb.requetes, 3, 'gain : lecture initiale, upsert, relecture')
        local upsert = sb.requetes[2]
        T.equal(upsert.methode, 'execute', 'gain : crédit en execute')
        contientSQL(sb, 2, 'INSERT INTO gf_trefles (identifier, balance, earned) VALUES (?, ?, ?)',
            'gain : insertion upsert exacte')
        contientSQL(sb, 2, 'ON DUPLICATE KEY UPDATE balance = balance + VALUES(balance), earned = earned + VALUES(earned)',
            'gain : le crédit compte dans earned')
        T.deepEqual(upsert.params, { 'fivem:7102', 100, 100 }, 'gain : paramètres exacts')
        T.equal(#sb.notifications, 1, 'gain : une notification')
        T.equal(sb.notifications[1].texte, '+100 trèfles · palier 1 atteint', 'gain : texte exact')
        T.deepEqual(sb.notifications[1].options, {
            title = 'Trèfles', level = 'success', clovers = 100, reason = 'palier 1 atteint',
        }, 'gain : options complètes avec clovers')
        local etats = evenements(sb, 'gf_stats:hub')
        T.equal(#etats, 2, 'gain : état avant et après')
        T.equal(etats[2] and etats[2].args[2] and etats[2].args[2].balance, 150,
            'gain : cache de solde invalidé puis relu à 150')
        T.equal(#sb.prints, 0, 'gain : aucun journal au succès')
    end
end

-- Montants invalides : refus avant toute requête SQL.
do
    local sb = serveur()
    if exportPresent(sb, 'GagnerTrefles') then
        for _, mauvais in ipairs({ 0, -1, 'abc', true, 1000001 }) do
            local r = invoquer(sb.provided.GagnerTrefles, 62, mauvais, 'raison')
            T.check(r.appelle and r.args[1] == false and r.n == 1,
                ('gain montant invalide (%s) : suite(false)'):format(tostring(mauvais)))
            T.equal(#sb.requetes, 0, ('gain montant invalide (%s) : aucune requête'):format(tostring(mauvais)))
            T.equal(#sb.notifications, 0, ('gain montant invalide (%s) : aucune notification'):format(tostring(mauvais)))
            T.equal(sb.prints[#sb.prints], '[gf_stats] gain refusé : montant invalide (Bob)',
                ('gain montant invalide (%s) : journal exact'):format(tostring(mauvais)))
        end
    end
end

-- Joueur absent ou sans identifiant : refus avant toute requête, journal sans license.
do
    local sb = serveur()
    if exportPresent(sb, 'GagnerTrefles') then
        local r = invoquer(sb.provided.GagnerTrefles, 99, 100, 'raison')
        T.check(r.appelle and r.args[1] == false and r.n == 1, 'gain joueur absent : suite(false)')
        T.equal(#sb.requetes, 0, 'gain joueur absent : aucune requête')
        T.equal(#sb.prints, 1, 'gain joueur absent : un journal')
        T.equal(sb.prints[1], '[gf_stats] gain refusé : joueur absent', 'gain joueur absent : journal exact')
        r = invoquer(sb.provided.GagnerTrefles, 5, 100, 'raison')
        T.check(r.appelle and r.args[1] == false, 'gain sans identifiant : suite(false)')
        T.equal(#sb.requetes, 0, 'gain sans identifiant : aucune requête')
        T.equal(sb.prints[2], '[gf_stats] gain refusé : joueur absent',
            'gain sans identifiant : journal exact')
    end
end

-- Panne oxmysql : suite(false), pas de notification ni de journal de refus.
do
    local sb = serveur()
    if exportPresent(sb, 'GagnerTrefles') then
        sb.verdicts[1] = 'PANNE'
        local r = invoquer(sb.provided.GagnerTrefles, 62, 100, 'raison')
        T.check(r.appelle and r.args[1] == false and r.n == 1, 'gain panne SQL : suite(false)')
        T.equal(#sb.requetes, 1, 'gain panne SQL : la seule tentative de crédit')
        T.equal(#sb.notifications, 0, 'gain panne SQL : aucune notification')
        T.equal(#sb.prints, 0, 'gain panne SQL : aucun journal de refus')
        T.equal(#evenements(sb, 'gf_stats:hub'), 0, 'gain panne SQL : aucun état renvoyé')
    end
end

-- Raison : défaut « gain », puis tronquée à 64 caractères.
do
    local sb = serveur()
    if exportPresent(sb, 'GagnerTrefles') then
        sb.verdicts[1] = 1
        sb.verdicts[2] = 80
        local r = invoquer(sb.provided.GagnerTrefles, 62, 30, nil)
        T.check(r.appelle and r.args[1] == true, 'gain sans raison : succès')
        T.equal(sb.notifications[1].texte, '+30 trèfles · gain', 'gain sans raison : défaut « gain »')
        T.equal(sb.notifications[1].options.reason, 'gain', 'gain sans raison : reason par défaut')
        sb.verdicts[1] = 1
        sb.verdicts[2] = 80
        r = invoquer(sb.provided.GagnerTrefles, 62, 30, string.rep('g', 100))
        T.check(r.appelle and r.args[1] == true, 'gain raison longue : succès')
        T.equal(sb.notifications[2].texte, '+30 trèfles · ' .. string.rep('g', 64),
            'gain raison longue : tronquée à 64')
    end
end

-- Un export ou la suite d'un appelant peut laisser le temps à la route
-- d'être réattribuée. Le crédit et le débit restent ceux du compte initial.
for _, nom in ipairs({ 'GagnerTrefles', 'DepenserTrefles', 'refus' }) do
    local sb = serveur()
    local function remplacer()
        sb.env.exports.gf_db.Session = function() return 'fivem:999', 'autre', 81 end
    end
    sb.verdicts[1], sb.verdicts[2], sb.verdicts[3] = 1, 900, 12
    if nom == 'refus' then
        sb.verdicts[1] = 0
        local refuse
        sb.provided.DepenserTrefles(61, 100, 'essai', function(ok)
            refuse = ok == false
            remplacer()
        end)
        T.check(refuse, 'refus retourné une fois')
    else
        sb.env.exports.gf_core.Notify = remplacer
        local r = invoquer(sb.provided[nom], 61, 100, 'essai')
        T.check(r.appelle and r.args[1] == true, nom .. ' confirmé au demandeur')
        if nom == 'DepenserTrefles' then T.equal(r.args[2], 900, 'solde du compte débité') end
    end
    T.equal(#sb.sent, 0, nom .. ' sans mise à jour chez le remplaçant')
    for _, q in ipairs(sb.requetes) do
        T.equal(q.params[1] == 'fivem:999' or q.params[2] == 'fivem:999', false, nom .. ' sans lecture étrangère')
    end
end

-- Le débit et le menu sollicitent le même solde. Une demande de menu
-- plus récente ne doit pas faire perdre le résultat destiné à l'appelant.
for _, ordre in ipairs({ 'débit', 'menu', 'lecture muette' }) do
    local sb, retours, total, solde = serveur(), {}, 0
    sb.verdicts[1] = 1
    sb.env.exports.oxmysql.scalar = function(_, _, params, suite)
        assert(params[1] == 'fivem:7101')
        retours[#retours + 1] = suite
    end
    sb.provided.DepenserTrefles(61, 100, 'essai', function(ok, montant)
        total, solde = total + 1, ok and montant
    end)
    T.equal(#retours, 1, 'lecture du débit groupée avec sa notification')
    demanderEtat(sb, 1)
    T.equal(#retours, 2, 'nouvel instantané pour le menu')
    if ordre == 'débit' then retours[1](800) end
    retours[2](900)
    if ordre == 'menu' then retours[1](800) end
    sb:advance(10001)
    T.equal(total, 1, 'une réponse à l’appelant du débit')
    T.equal(solde, 900, 'le solde courant est rendu après la lecture ' .. ordre)
    T.equal(#sb.sent, 1, 'seul le dernier état est présenté')
    T.equal(sb.sent[1].args[2].balance, 900, 'solde récent à l’écran')
    T.equal(#retours, 2, 'pas de requête redondante')
end

for _, silence in ipairs({ false, true }) do
    local sb, retours, debit, total, solde = serveur(), {}, nil, 0
    local ex = sb.env.exports
    ex.oxmysql.update = function(_, _, params, suite)
        assert(params[3] == 'fivem:7101')
        debit = suite
    end
    ex.oxmysql.scalar = function(_, _, params, suite)
        assert(params[1] == 'fivem:7101')
        retours[#retours + 1] = suite
    end
    sb.provided.DepenserTrefles(61, 100, 'essai', function(ok, montant)
        total, solde = total + 1, ok and montant
    end)
    ex.gf_db.Session = function() return 'fivem:7101', 'retour', 61 end
    debit(1)
    T.equal(#sb.notifications, 0, 'pas de notification de débit de la visite précédente')
    demanderEtat(sb, 1)
    if not silence then retours[1](800) end
    retours[2](900)
    sb:advance(10001)
    T.equal(total, 1, 'une réponse à l’appelant du débit après reconnexion')
    T.equal(solde, 900, 'le solde courant est rendu après reconnexion')
    T.equal(#sb.sent, 1, 'une seule réponse après reconnexion')
    T.equal(sb.sent[1].args[2].balance, 900, 'solde récent à l’écran après reconnexion')
end

-- Une succession de rafraîchissements ne repousse pas le délai du débit.
do
    local sb, retours, total, solde = serveur(), {}, 0
    sb.verdicts[1] = 1
    sb.env.exports.oxmysql.scalar = function(_, _, _, suite) retours[#retours + 1] = suite end
    sb.provided.DepenserTrefles(61, 100, 'essai', function(ok, montant)
        assert(ok)
        total, solde = total + 1, montant
    end)
    sb:advance(6000)
    demanderEtat(sb, 1)
    retours[1](800)
    T.equal(total, 0, 'le solde demandé par le menu est encore attendu')
    sb:advance(3501)
    T.equal(total, 1, 'le débit confirmé garde son délai initial')
    T.equal(solde, nil, 'aucun solde inventé à expiration')
    retours[2](900)
    sb:advance(10000)
    T.equal(total, 1, 'aucun second rappel après expiration')
    T.equal(sb.sent[1].args[2].balance, 900, 'le menu conserve son propre délai')
end

T.finish('trèfles exports pass de combat')
