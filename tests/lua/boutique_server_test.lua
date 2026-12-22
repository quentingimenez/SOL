-- =============================================================================
--  gf_stats - BOUTIQUE (serveur) : catalogue, achat, débit atomique, remise au
--  casier ou au garage, remboursement, journal, anti-spam, verrou d'achat, don
--  admin (OffrirCoins) et commande coins.
--  Les vrais economie.lua et boutique.lua sont exécutés dans le bac à sable
--  tests/lua/lib/fivem.lua. oxmysql, gf_inventory et gf_core sont des
--  bouchons fidèles à oxmysql 2.14.3 (dist/build.js) :
--    - en mode rappel, une requête qui échoue n'appelle JAMAIS son rappel
--      (db.silence) : c'est le délai de garde de boutique.lua qui répond ;
--    - `execute` rend l'en-tête d'un UPDATE ou d'un INSERT (une table) ; seul
--      `update` rend le nombre de lignes, `insert` l'id inséré, `scalar` la valeur ;
--    - db.exception : l'export lève une erreur à l'appel, rien n'est envoyé.
--  La base lit le texte SQL de chaque requête (un débit ne garde « AND balance
--  >= ? » que si le SQL le contient, comme la vraie base).
--  Lancement (racine du dépôt) : lua5.4 tests/lua/boutique_server_test.lua
-- =============================================================================

local RACINE = os.getenv('GF_ROOT') or '.'
package.path = RACINE .. '/tests/lua/lib/?.lua;' .. package.path

local F = require('fivem')
local T = require('assert')

local RESSOURCE = 'server-data/resources/[sol]/gf_stats/'
local ALICE = 'license:alice'
local DELAI_GARDE = 10000 -- ms : délai de garde d'une requête SQL sans réponse (boutique.lua)

-- Base simulée. db.differe : les réponses attendent db.vider() ; les effets
-- (débit, crédit, journal) sont appliqués à l'appel, comme une écriture.
-- db.silence : texte SQL dont la requête ne répond jamais (aucun rappel).
-- db.exception : texte SQL dont l'appel lève une erreur avant tout envoi.
local function baseSimulee()
    local db = {
        soldes = {}, depenses = {}, journal = {}, compte = {}, file = {}, differe = false,
        inattendus = {}, console = {},
    }

    local function repondre(cb, valeur)
        if db.differe then
            db.file[#db.file + 1] = function() cb(valeur) end
        else
            cb(valeur)
        end
    end

    local function touche(motif, sql)
        return motif ~= nil and sql:find(motif, 1, true) ~= nil
    end

    local function inattendu(methode, sql)
        db.inattendus[#db.inattendus + 1] = methode .. ' : ' .. sql
    end

    -- Débit : 0 ligne si « AND balance >= ? » figure dans le SQL et que le solde ne suffit pas.
    local function debiter(sql, params)
        local id, prix = params[3], params[1]
        local solde = db.soldes[id] or 0
        if sql:find('AND balance >= ?', 1, true) and solde < params[4] then return 0 end
        db.soldes[id] = solde - prix
        db.depenses[id] = (db.depenses[id] or 0) + params[2]
        return 1
    end

    local function rembourser(params)
        local id = params[3]
        db.soldes[id] = (db.soldes[id] or 0) + params[1]
        db.depenses[id] = (db.depenses[id] or 0) - params[2]
        return 1
    end

    -- Passage commun à toutes les méthodes SQL : compte l'appel, applique les
    -- pannes, puis répond avec la valeur rendue par `traiter`.
    local function requete(methode, sql, cb, traiter)
        db.compte[methode] = (db.compte[methode] or 0) + 1
        if touche(db.exception, sql) then
            error('export oxmysql indisponible (' .. methode .. ')', 0)
        end
        if touche(db.silence, sql) then
            db.console[#db.console + 1] = 'SQL error: ' .. sql
            return -- oxmysql n'appelle pas le rappel quand la requête échoue
        end
        repondre(cb, traiter())
    end

    local oxmysql = {}

    function oxmysql.scalar(_, sql, params, cb)
        requete('scalar', sql, cb, function()
            if not sql:find('SELECT balance FROM gf_coins', 1, true) then
                inattendu('scalar', sql)
                return nil
            end
            return db.soldes[params[1]]
        end)
    end

    function oxmysql.update(_, sql, params, cb)
        requete('update', sql, cb, function()
            if sql:find('balance = balance - ?', 1, true) then return debiter(sql, params) end
            if sql:find('balance = balance + ?', 1, true) then return rembourser(params) end
            inattendu('update', sql)
            return 0
        end)
    end

    function oxmysql.execute(_, sql, params, cb)
        requete('execute', sql, cb, function()
            if sql:find('INSERT INTO gf_coins', 1, true) then -- don admin (offrir)
                db.soldes[params[1]] = (db.soldes[params[1]] or 0) + params[2]
                return { affectedRows = 1, changedRows = 1, insertId = 0 }
            end
            inattendu('execute', sql)
            return { affectedRows = 0, changedRows = 0, insertId = 0 }
        end)
    end

    function oxmysql.insert(_, sql, params, cb)
        requete('insert', sql, cb, function()
            if not sql:find('INSERT INTO gf_shop_purchases', 1, true) then
                inattendu('insert', sql)
                return 0
            end
            db.journal[#db.journal + 1] = { identifiant = params[1], pack = params[2], prix = params[3] }
            return 1
        end)
    end

    db.oxmysql = oxmysql

    function db.vider()
        local attente = db.file
        db.file = {}
        for _, action in ipairs(attente) do action() end
    end

    return db
end

local TOUS = {} -- serveurs créés par le test, pour le contrôle final des requêtes

-- Serveur de test : gf_stats réel. Joueurs par défaut : 1 Alice, 2 Bob, 4 Admin
-- (admin), 9 absent. Options : joueurs, fondateurs, sansIdentifiant, obtenus
-- ([src] = ids d'armes), vehicules ([src] = { { model } }), octroiArme,
-- octroiVehicule (remplacent les octrois réussis).
local function serveur(options)
    options = options or {}
    local db = baseSimulee()
    local joueurs = options.joueurs or { [1] = 'Alice', [2] = 'Bob', [4] = 'Admin' }
    local fondateurs = options.fondateurs or { [4] = true }
    local journal = {}
    local obtenus = options.obtenus or {}
    local vehicules = options.vehicules or {}
    local lectures = { armes = 0, garage = 0 }
    local sansIdentifiant = options.sansIdentifiant or {}
    local appels, notifications, sorties, commandes = {}, {}, {}, {}

    local opts = {
        resource = 'gf_stats',
        source = 1,
        exports = {
            oxmysql = db.oxmysql,
            gf_inventory = {
                GetObtained = function(_, src) lectures.armes = lectures.armes + 1 return obtenus[src] or {} end,
                GetOwnedVehicles = function(_, src) lectures.garage = lectures.garage + 1 return vehicules[src] or {} end,
                GiveWeaponToLocker = function(_, src, id, origine)
                    appels[#appels + 1] = { genre = 'arme', src = src, id = id, origine = origine }
                    if options.octroiArme then return options.octroiArme(src, id, origine) end
                    return true, 'granted'
                end,
                GiveVehicleToLocker = function(_, src, modele, origine)
                    appels[#appels + 1] = { genre = 'vehicule', src = src, id = modele, origine = origine }
                    if options.octroiVehicule then return options.octroiVehicule(src, modele, origine) end
                    return true, 'granted'
                end,
            },
            gf_core = {
                Peut = function(_, src, droit) return droit == 'don.coins' and fondateurs[src] == true end,
                Notify = function(_, src, texte) notifications[#notifications + 1] = { src = src, texte = texte } end,
            },
            gf_admin = {
                LogAction = function(_, ...) journal[#journal + 1] = table.pack(...) end,
            },
        },
        globals = {
            GFStats = {
                estAppelable = function(v) return type(v) == 'function' end,
                identifierOf = function(src)
                    if sansIdentifiant[src] or not joueurs[src] then return nil end
                    return 'license:' .. joueurs[src]:lower()
                end,
            },
            GetPlayerName = function(src) return joueurs[src] end,
            GetResourceState = function() return options.gfAdmin or 'started' end,
            RegisterCommand = function(nom, fn) commandes[nom] = fn end,
            print = function(...) sorties[#sorties + 1] = table.concat({ ... }, ' ') end,
        },
    }

    local sb = F.sandbox(opts)
    sb:load(RESSOURCE .. 'economie.lua')
    sb:load(RESSOURCE .. 'boutique.lua')

    local s = {
        sb = sb, opts = opts, db = db, appels = appels, notifications = notifications,
        sorties = sorties, commandes = commandes, joueurs = joueurs, journal = journal, lectures = lectures,
    }
    TOUS[#TOUS + 1] = s
    return s
end

-- Événement émis par un joueur (source) ; le bac à sable lit opts.source à chaque émission.
local function jouer(s, src, nom, ...)
    s.opts.source = src
    s.sb:emit(nom, ...)
end

-- Exécute les threads créés (CreateThread) et pas encore lancés, dans l'ordre.
local function threads(s)
    s.lances = s.lances or 0
    while s.lances < #s.sb.threads do
        s.lances = s.lances + 1
        s.sb:runThread(s.lances)
    end
end

-- Va jusqu'au bout d'une chaîne d'achat : réponses de base et threads d'octroi.
local function achever(s)
    for _ = 1, 20 do
        threads(s)
        if #s.db.file == 0 then return end
        s.db.vider()
    end
    T.check(false, 'chaîne d achat : réponses sans fin')
end

-- Laisse passer `ms` millisecondes simulées (délais de garde), puis va au bout.
local function attendre(s, ms)
    s.sb:advance(ms)
    achever(s)
end

local function acheter(s, src, id)
    jouer(s, src, 'gf_stats:buyPack', id)
    achever(s)
end

-- Messages gf_stats:hub de genre donné reçus par un joueur, dans l'ordre.
local function recus(s, cible, genre)
    local liste = {}
    for _, envoi in ipairs(s.sb.sent) do
        if envoi.nom == 'gf_stats:hub' and envoi.cible == cible and envoi.args[1] == genre then
            liste[#liste + 1] = envoi.args[2]
        end
    end
    return liste
end

local function dernier(s, cible, genre)
    local liste = recus(s, cible, genre)
    return liste[#liste]
end

-- Lignes d'alerte (« [gf_stats] ALERTE ... ») écrites par le serveur.
local function alertes(s)
    local liste = {}
    for _, ligne in ipairs(s.sorties) do
        if ligne:find('^%[gf_stats%] ALERTE') then liste[#liste + 1] = ligne end
    end
    return liste
end

-- Vrai si une trace du serveur contient un identifiant de licence ou de plateforme.
local function fuiteIdentifiant(s)
    for _, ligne in ipairs(s.sorties) do
        for _, prefixe in ipairs({ 'license:', 'fivem:', 'steam:', 'discord:' }) do
            if ligne:find(prefixe, 1, true) then return true end
        end
    end
    return false
end

-- ---------------------------------------------------------------- catalogue
do
    local s = serveur({ obtenus = { [1] = { 'scarh' } }, vehicules = { [1] = { { model = 'keyhawk' } } } })
    s.db.soldes[ALICE] = 2000
    jouer(s, 1, 'gf_stats:boutique')
    T.deepEqual(s.lectures, { armes = 1, garage = 1 }, 'catalogue complet, une lecture de chaque inventaire')
    local c = dernier(s, 1, 'boutique')
    T.check(c ~= nil, 'catalogue non envoyé au joueur')
    if c then
        local parId = {}
        for _, p in ipairs(c.packs) do parId[p.id] = p end
        T.equal(c.balance, 2000, 'solde du catalogue')
        T.equal(#c.packs, 6, 'nombre de packs du catalogue')
        T.equal(parId.scarh.price, 1500, 'prix du SCAR-H')
        T.equal(parId.scarh.owned, true, 'SCAR-H possédé non marqué')
        T.equal(parId.rrc3_achromic.owned, false, 'RRC3 marqué possédé sans l\'être')
        T.equal(parId.keyhawk.owned, true, 'Trackhawk au garage non marqué')
        T.equal(parId.astronmans.soon, true, 'astronmans non marqué à venir')
        T.equal(parId.scarh.content.name, 'WEAPON_SCARH', 'contenu du pack absent du catalogue serveur')
    end
end

-- ------------------------------------------------------------------- achats
do
    local s = serveur()
    s.db.soldes[ALICE] = 2000
    acheter(s, 1, 'scarh')
    T.deepEqual(s.lectures, { armes = 1, garage = 0 }, 'achat d’arme sans requête sur le garage')
    T.equal(s.db.soldes[ALICE], 500, 'solde après achat du SCAR-H (2000 - 1500)')
    T.equal(s.db.depenses[ALICE], 1500, 'dépenses après achat du SCAR-H')
    T.deepEqual(s.appels, { { genre = 'arme', src = 1, id = 'scarh', origine = 'boutique' } }, 'octroi au casier')
    T.deepEqual(s.db.journal, { { identifiant = ALICE, pack = 'scarh', prix = 1500 } }, 'journal gf_shop_purchases')
    T.deepEqual(dernier(s, 1, 'boutiqueResult'), { ok = true, id = 'scarh', balance = 500 }, 'réponse d\'achat')
    T.equal(#s.notifications, 1, 'joueur prévenu une fois')
end

do
    local s = serveur()
    s.db.soldes[ALICE] = 3000
    acheter(s, 1, 'keyhawk')
    T.deepEqual(s.lectures, { armes = 0, garage = 1 }, 'achat de voiture sans charger les armes')
    T.equal(s.db.soldes[ALICE], 0, 'solde après achat du Trackhawk (3000 - 3000)')
    T.deepEqual(s.appels, { { genre = 'vehicule', src = 1, id = 'keyhawk', origine = 'boutique' } }, 'octroi au garage')
    T.deepEqual(dernier(s, 1, 'boutiqueResult'), { ok = true, id = 'keyhawk', balance = 0 }, 'réponse d\'achat du véhicule')
    T.equal(s.db.journal[1].pack, 'keyhawk', 'journal du véhicule')
end

-- Solde insuffisant : refus sans aucun débit ni octroi.
do
    local s = serveur()
    s.db.soldes[ALICE] = 1000
    acheter(s, 1, 'scarh')
    T.equal(s.db.soldes[ALICE], 1000, 'solde débité malgré un refus funds')
    T.equal(s.db.compte.update or 0, 0, 'UPDATE émis sans solde suffisant')
    T.equal(#s.appels, 0, 'octroi malgré un refus funds')
    T.deepEqual(dernier(s, 1, 'boutiqueResult'), { ok = false, id = 'scarh', reason = 'funds', balance = 1000 }, 'refus funds')
end

-- Course : le cache annonce 2000, la base n'a plus que 100. Le débit atomique
-- (WHERE ... balance >= prix) doit refuser sans débiter.
do
    local s = serveur()
    s.db.soldes[ALICE] = 2000
    jouer(s, 1, 'gf_stats:boutique') -- le solde 2000 entre dans le cache
    s.db.soldes[ALICE] = 100         -- un autre débit survient avant l'achat
    acheter(s, 1, 'scarh')           -- la re-validation lit 2000 dans le cache
    T.equal(s.db.soldes[ALICE], 100, 'débit sans garde atomique')
    T.equal(#s.appels, 0, 'octroi après un débit refusé par la base')
    T.deepEqual(dernier(s, 1, 'boutiqueResult'), { ok = false, id = 'scarh', reason = 'funds', balance = 100 }, 'refus funds après course')
end

do
    local s = serveur({ obtenus = { [1] = { 'scarh' } } })
    s.db.soldes[ALICE] = 2000
    acheter(s, 1, 'scarh')
    T.equal(s.db.soldes[ALICE], 2000, 'débit d\'un pack déjà possédé')
    T.equal(s.db.compte.update or 0, 0, 'UPDATE émis pour un pack déjà possédé')
    T.equal(#s.appels, 0, 'octroi d\'un pack déjà possédé')
    T.deepEqual(dernier(s, 1, 'boutiqueResult'), { ok = false, id = 'scarh', reason = 'owned', balance = 2000 }, 'refus owned')
end

do
    local s = serveur({ vehicules = { [1] = { { model = 'keyhawk' } } } })
    s.db.soldes[ALICE] = 5000
    acheter(s, 1, 'keyhawk')
    T.equal(s.db.compte.update or 0, 0, 'aucun débit si la voiture est déjà dans le garage')
    T.deepEqual(dernier(s, 1, 'boutiqueResult'), { ok = false, id = 'keyhawk', reason = 'owned', balance = 5000 },
        'refus du véhicule possédé')
end

do
    local s = serveur()
    s.db.soldes[ALICE] = 5000
    acheter(s, 1, 'astronmans')
    T.deepEqual(dernier(s, 1, 'boutiqueResult'), { ok = false, id = 'astronmans', reason = 'soon', balance = 5000 }, 'refus soon')
    s.sb:advance(500) -- anti-spam des achats : 400 ms entre deux demandes
    acheter(s, 1, 'inconnu')
    T.deepEqual(s.lectures, { armes = 0, garage = 0 }, 'aucun inventaire pour les packs indisponibles ou inconnus')
    T.deepEqual(dernier(s, 1, 'boutiqueResult'), { ok = false, id = 'inconnu', reason = 'unknown', balance = 5000 }, 'refus unknown')
    T.equal(s.db.soldes[ALICE], 5000, 'débit malgré soon ou unknown')
    T.equal(s.db.compte.update or 0, 0, 'UPDATE émis pour soon ou unknown')
end

-- ------------------------------------------------------------- remboursement
-- Octroi refusé : le remboursement réussit en base (execute rend une table,
-- update rend le nombre de lignes) et le joueur reçoit la raison « grant ».
do
    local s = serveur({ octroiArme = function() return false, 'unavailable' end })
    s.db.soldes[ALICE] = 2000
    acheter(s, 1, 'scarh')
    T.equal(s.db.soldes[ALICE], 2000, 'remboursement après un octroi refusé')
    T.equal(s.db.depenses[ALICE], 0, 'dépense annulée après un octroi refusé')
    T.equal(#s.db.journal, 0, 'achat non livré journalisé')
    T.deepEqual(dernier(s, 1, 'boutiqueResult'), { ok = false, id = 'scarh', reason = 'grant', balance = 2000 }, 'refus grant')
end

do
    local s = serveur({ octroiVehicule = function() error('gf_inventory arrêté') end })
    s.db.soldes[ALICE] = 3000
    acheter(s, 1, 'keyhawk')
    T.equal(s.db.soldes[ALICE], 3000, 'remboursement après une erreur d\'octroi')
    T.equal(#s.db.journal, 0, 'achat en erreur journalisé')
    T.deepEqual(dernier(s, 1, 'boutiqueResult'), { ok = false, id = 'keyhawk', reason = 'grant', balance = 3000 }, 'refus grant sur erreur')
end

-- Doublon détecté à l'octroi (course) : remboursement et refus « owned ».
do
    local s = serveur({ octroiArme = function() return true, 'already' end })
    s.db.soldes[ALICE] = 2000
    acheter(s, 1, 'scarh')
    T.equal(s.db.soldes[ALICE], 2000, 'pack déjà possédé remboursé')
    T.equal(#s.db.journal, 0, 'pack déjà possédé journalisé à tort')
    T.deepEqual(dernier(s, 1, 'boutiqueResult'), { ok = false, id = 'scarh', reason = 'owned', balance = 2000 }, 'refus owned à l\'octroi')
end

-- ----------------------------------------------------------------- anti-spam
do
    local s = serveur()
    jouer(s, 1, 'gf_stats:boutique')
    jouer(s, 1, 'gf_stats:boutique')
    T.equal(#recus(s, 1, 'boutique'), 1, 'deuxième demande au même instant non ignorée')
    s.sb:advance(500)
    jouer(s, 1, 'gf_stats:boutique')
    T.equal(#recus(s, 1, 'boutique'), 2, 'demande après 400 ms ignorée')
end

-- Anti-spam des achats : une demande dans les 400 ms qui suit la fin de la
-- précédente est ignorée (ni lecture du solde, ni débit, ni réponse).
do
    local s = serveur()
    s.db.soldes[ALICE] = 5000
    acheter(s, 1, 'scarh')
    local avant = s.db.compte.scalar or 0
    jouer(s, 1, 'gf_stats:buyPack', 'keyhawk')
    achever(s)
    T.equal(s.db.compte.scalar or 0, avant, 'lecture du solde pour un achat dans les 400 ms')
    T.equal(s.db.soldes[ALICE], 3500, 'débit d\'un achat dans les 400 ms')
    T.equal(#recus(s, 1, 'boutiqueResult'), 1, 'réponse à un achat dans les 400 ms')
end

-- Verrou d'achat : le second achat arrive pendant que le premier attend la base.
-- L'anti-spam (400 ms) ne le bloquerait pas ici : seul achatEnCours protège.
do
    local s = serveur()
    s.db.soldes[ALICE] = 5000
    s.db.differe = true
    jouer(s, 1, 'gf_stats:buyPack', 'scarh')
    s.sb:advance(500)
    local avant = #s.db.file
    jouer(s, 1, 'gf_stats:buyPack', 'keyhawk')
    T.equal(#s.db.file, avant, 'second achat pendant le premier : base sollicitée')
    achever(s)
    T.equal(s.db.soldes[ALICE], 3500, 'débit unique du SCAR-H (5000 - 1500)')
    T.equal(#s.appels, 1, 'octroi unique pendant le verrou')
    T.equal(s.appels[1].id, 'scarh', 'seul le premier pack est livré')
end

-- ------------------------------------------------------------- identifiant
do
    local s = serveur({ sansIdentifiant = { [1] = true } })
    s.db.soldes[ALICE] = 5000
    acheter(s, 1, 'scarh')
    T.equal(s.db.soldes[ALICE], 5000, 'achat sans identifiant débité')
    T.equal(next(s.db.compte), nil, 'base sollicitée sans identifiant')
    T.equal(#s.appels, 0, 'octroi sans identifiant')
end

-- Identifiant de pack trop long : l'écho est tronqué à 32 caractères.
do
    local s = serveur()
    s.db.soldes[ALICE] = 2000
    acheter(s, 1, string.rep('x', 60))
    T.deepEqual(dernier(s, 1, 'boutiqueResult'),
        { ok = false, id = string.rep('x', 32), reason = 'unknown', balance = 2000 },
        'identifiant de pack trop long non tronqué')
    T.equal(s.db.compte.update or 0, 0, 'débit pour un identifiant inconnu')
end

-- Identifiant de pack non textuel (nombre, table) : refus « unknown », sans écho ni débit.
do
    local s = serveur()
    s.db.soldes[ALICE] = 2000
    acheter(s, 1, 42)
    T.deepEqual(dernier(s, 1, 'boutiqueResult'), { ok = false, reason = 'unknown', balance = 2000 },
        'identifiant numérique accepté')
    s.sb:advance(500) -- anti-spam : 400 ms entre deux demandes
    acheter(s, 1, { 'scarh' })
    T.deepEqual(dernier(s, 1, 'boutiqueResult'), { ok = false, reason = 'unknown', balance = 2000 },
        'identifiant en table accepté')
    T.equal(s.db.compte.update or 0, 0, 'débit pour un identifiant non textuel')
    T.equal(#s.appels, 0, 'octroi pour un identifiant non textuel')
end

-- --------------------------------------------------------------- dons admin
do
    local s = serveur()
    local credites
    s.sb.provided.OffrirCoins({ 1, 2, 9 }, 500, function(n) credites = n end)
    T.equal(credites, 2, 'joueurs crédités (le 9 est absent)')
    T.equal(s.db.soldes[ALICE], 500, 'crédit d\'Alice')
    T.equal(s.db.soldes['license:bob'], 500, 'crédit de Bob')
    T.equal(dernier(s, 1, 'boutique').balance, 500, 'solde renvoyé à Alice après le don')
    local bas, haut
    s.sb.provided.OffrirCoins({ 1 }, 0, function(n) bas = n end)
    s.sb.provided.OffrirCoins({ 1 }, 1000001, function(n) haut = n end)
    T.equal(bas, 0, 'don de 0 coin accepté')
    T.equal(haut, 0, 'don au-delà du plafond accepté')
    T.equal(s.db.soldes[ALICE], 500, 'dons invalides crédités')
end

-- ------------------------------------------------------------ commande coins
do
    local s = serveur()
    local coins = s.commandes.coins
    T.check(coins ~= nil, 'commande coins non enregistrée')
    if coins then
        coins(0, { '1', '250' })
        T.equal(s.db.soldes[ALICE], 250, 'crédit par la console')
        T.equal(s.sorties[#s.sorties], '[gf_stats] 250 coins ajoutés à Alice.', 'compte rendu console')
        coins(2, { '1', '250' })
        T.equal(s.db.soldes[ALICE], 250, 'crédit par un joueur non fondateur')
        T.equal(#s.journal, 1, 'un refus ne laisse aucune ligne de journal')
        T.equal(s.notifications[#s.notifications].texte, 'Réservé aux administrateurs.', 'refus non admin')
        coins(4, { 'x', '10' })
        T.equal(s.notifications[#s.notifications].texte,
            'Usage : coins <id joueur> <montant> (1 à 1 000 000).', 'usage sans cible valide')
        coins(4, { '1', '0' })
        T.equal(s.db.soldes[ALICE], 250, 'montant nul crédité')
        coins(4, { '1', '100' })
        T.equal(s.db.soldes[ALICE], 350, 'crédit par le fondateur')
        T.equal(s.notifications[#s.notifications].texte, '100 coins ajoutés à Alice.', 'compte rendu fondateur')
        T.equal(#s.journal, 2, 'chaque don réussi est journalisé, et seulement lui')
        for i, attendu in ipairs({ { 0, 250 }, { 4, 100 } }) do
            T.equal(s.journal[i][1], attendu[1], 'journal : auteur du don')
            T.equal(s.journal[i][2], 'coins', 'journal : action')
            T.equal(s.journal[i][3], 1, 'journal : cible')
            T.equal(s.journal[i][4], 'montant=' .. attendu[2], 'journal : montant')
        end
    end
end

do -- gf_admin arrêté : le don passe, sans appel au journal
    local s = serveur({ gfAdmin = 'stopped' })
    s.commandes.coins(4, { '1', '100' })
    T.equal(s.db.soldes[ALICE], 100, 'don sans gf_admin')
    T.equal(#s.journal, 0, 'gf_admin arrêté : aucun appel au journal')
end

-- ------------------------------------------------------------- déconnexion
do
    local s = serveur()
    s.db.soldes[ALICE] = 2000
    jouer(s, 1, 'gf_stats:boutique')
    s.db.soldes[ALICE] = 100
    jouer(s, 1, 'playerDropped')
    jouer(s, 1, 'gf_stats:boutique')
    T.equal(dernier(s, 1, 'boutique').balance, 100, 'solde gardé en cache après déconnexion')
end

-- Source réattribuée pendant la lecture du solde : ni le catalogue ni le solde de
-- l'ancien occupant ne partent vers le nouveau.
do
    local s = serveur()
    s.db.soldes[ALICE] = 2000
    s.db.differe = true
    jouer(s, 1, 'gf_stats:boutique')
    s.joueurs[1] = 'Carol'
    s.db.vider()
    T.equal(#recus(s, 1, 'boutique'), 0, 'catalogue d\'Alice envoyé à la source réattribuée')
    T.equal(#s.notifications, 0, 'notification envoyée à la source réattribuée')
end

-- Déconnexion pendant un achat : le verrou de la source est purgé ; le nouvel
-- occupant du numéro peut acheter aussitôt, et son achat aboutit.
do
    local s = serveur()
    s.db.soldes[ALICE] = 5000
    s.db.soldes['license:carol'] = 5000
    s.db.differe = true
    jouer(s, 1, 'gf_stats:buyPack', 'scarh')     -- Alice : lecture du solde en attente
    jouer(s, 1, 'playerDropped')                 -- Alice quitte : verrou purgé
    s.joueurs[1] = 'Carol'                       -- Carol prend le numéro 1
    s.sb:advance(500)
    local avant = s.db.compte.scalar or 0
    jouer(s, 1, 'gf_stats:buyPack', 'keyhawk')   -- Carol achète
    T.equal(s.db.compte.scalar or 0, avant + 1, 'achat du nouvel occupant bloqué par le verrou de l\'ancien')
    s.db.differe = false
    achever(s)
    T.equal(s.db.soldes['license:carol'], 2000, 'achat du nouvel occupant non débité')
    T.equal(#s.appels, 1, 'octroi du nouvel occupant absent')
    T.equal(s.appels[1] and s.appels[1].id, 'keyhawk', 'octroi du nouvel occupant : mauvais pack')
end

-- ------------------------------------------------------------- pannes SQL
-- Une requête qui échoue n'appelle jamais son rappel : boutique.lua répond
-- « error » après DELAI_GARDE, sans rien écrire pour une lecture du solde. Un
-- débit sans réponse a une issue inconnue : ligne ALERTE à vérifier à la main.
do
    local s = serveur()
    s.db.soldes[ALICE] = 2000
    s.db.silence = 'SELECT balance FROM gf_coins'
    jouer(s, 1, 'gf_stats:buyPack', 'scarh')
    achever(s)
    s.sb:advance(DELAI_GARDE - 1)
    achever(s)
    T.equal(#recus(s, 1, 'boutiqueResult'), 0, 'réponse avant le délai de garde de 10 s')
    s.sb:advance(1)
    achever(s)
    T.deepEqual(dernier(s, 1, 'boutiqueResult'), { ok = false, id = 'scarh', reason = 'error' },
        'lecture du solde sans réponse : raison error, sans solde')
    T.equal(s.db.compte.update or 0, 0, 'débit tenté sans solde lu')
    T.equal(#s.appels, 0, 'octroi sans solde lu')
    s.db.silence = nil
    s.sb:advance(500) -- anti-spam : 400 ms entre deux demandes
    acheter(s, 1, 'scarh')
    T.deepEqual(dernier(s, 1, 'boutiqueResult'), { ok = true, id = 'scarh', balance = 500 },
        'achat suivant après une lecture sans réponse (verrou libéré)')
end

do
    local s = serveur()
    s.db.soldes[ALICE] = 2000
    s.db.silence = 'balance = balance - ?'
    acheter(s, 1, 'scarh')
    attendre(s, DELAI_GARDE)
    T.deepEqual(dernier(s, 1, 'boutiqueResult'), { ok = false, id = 'scarh', reason = 'error' },
        'débit sans réponse : raison error')
    T.equal(#s.appels, 0, 'octroi après un débit sans réponse')
    T.equal(#s.db.journal, 0, 'journal après un débit sans réponse')
    local lignes = alertes(s)
    T.equal(#lignes, 1, 'débit à vérifier : une seule ligne ALERTE attendue')
    T.check(lignes[1] ~= nil and lignes[1]:find('1500', 1, true) ~= nil, 'ALERTE sans le montant à vérifier')
    T.check(lignes[1] ~= nil and lignes[1]:find('Alice', 1, true) ~= nil, 'ALERTE sans le nom du joueur')
    T.check(lignes[1] ~= nil and lignes[1]:find('(id 1)', 1, true) ~= nil, 'ALERTE sans le numéro de source')
    T.equal(fuiteIdentifiant(s), false, 'identifiant de licence dans une trace')
    s.db.silence = nil
    s.sb:advance(500)
    acheter(s, 1, 'scarh')
    T.deepEqual(dernier(s, 1, 'boutiqueResult'), { ok = true, id = 'scarh', balance = 500 },
        'achat suivant après un débit sans réponse (verrou libéré)')
end

-- Remboursement sans réponse après un octroi refusé : le prix reste débité, le
-- joueur reçoit « refund », et une seule ligne ALERTE « à régulariser » paraît,
-- sans identifiant de licence (ni le pack ni le prix : contrat de ce test).
do
    local s = serveur({ octroiArme = function() return false, 'unavailable' end })
    s.db.soldes[ALICE] = 2000
    s.db.silence = 'balance = balance + ?'
    acheter(s, 1, 'scarh')
    attendre(s, DELAI_GARDE)
    T.deepEqual(dernier(s, 1, 'boutiqueResult'), { ok = false, id = 'scarh', reason = 'refund', balance = 500 },
        'remboursement sans réponse : raison refund')
    T.equal(#s.db.journal, 0, 'achat non livré journalisé')
    local lignes = alertes(s)
    T.equal(#lignes, 1, 'remboursement en échec : une seule ligne ALERTE')
    T.check(lignes[1] ~= nil and lignes[1]:find('à régulariser', 1, true) ~= nil, 'ALERTE sans « à régulariser »')
    T.check(lignes[1] ~= nil and lignes[1]:find('Alice', 1, true) ~= nil, 'ALERTE sans le nom du joueur')
    T.check(lignes[1] ~= nil and lignes[1]:find('(id 1)', 1, true) ~= nil, 'ALERTE sans le numéro de source')
    T.equal(fuiteIdentifiant(s), false, 'identifiant de licence dans une trace')
    s.db.silence = nil
    s.sb:advance(500)
    acheter(s, 1, 'keyhawk')
    T.deepEqual(dernier(s, 1, 'boutiqueResult'), { ok = false, id = 'keyhawk', reason = 'funds', balance = 500 },
        'achat suivant après un remboursement sans réponse (verrou libéré)')
end

-- Export en erreur à l'appel : réponse immédiate « error », verrou libéré.
do
    local s = serveur()
    s.db.soldes[ALICE] = 2000
    s.db.exception = 'balance = balance - ?'
    acheter(s, 1, 'scarh')
    T.deepEqual(dernier(s, 1, 'boutiqueResult'), { ok = false, id = 'scarh', reason = 'error' },
        'export en erreur : raison error sans attendre')
    T.equal(s.db.soldes[ALICE], 2000, 'débit compté malgré l\'erreur de l\'export')
    T.equal(#s.appels, 0, 'octroi malgré l\'erreur de l\'export')
    s.db.exception = nil
    s.sb:advance(500)
    acheter(s, 1, 'scarh')
    T.deepEqual(dernier(s, 1, 'boutiqueResult'), { ok = true, id = 'scarh', balance = 500 },
        'achat suivant après une erreur de l\'export (verrou libéré)')
end

-- Verrou par demande : une première demande reçoit sa réponse « error » après le
-- délai ; son rappel SQL tardif arrive ensuite et doit être ignoré ; la demande
-- suivante garde son verrou (la troisième, au bout de 400 ms, n'interroge pas la base).
do
    local s = serveur()
    s.db.soldes[ALICE] = 5000
    s.db.differe = true
    jouer(s, 1, 'gf_stats:buyPack', 'dbcarrot')
    s.sb:advance(DELAI_GARDE) -- la garde répond ; le rappel SQL reste en file, non livré
    T.deepEqual(dernier(s, 1, 'boutiqueResult'), { ok = false, id = 'dbcarrot', reason = 'error' },
        'première demande sans réponse : error')
    s.sb:advance(500)
    jouer(s, 1, 'gf_stats:buyPack', 'scarh')
    local lectures = s.db.compte.scalar or 0
    local tardif = table.remove(s.db.file, 1) -- rappel tardif de la première demande, en tête de file
    if tardif then tardif() end
    s.sb:advance(500)
    jouer(s, 1, 'gf_stats:buyPack', 'keyhawk')
    T.equal(s.db.compte.scalar or 0, lectures, 'rappel tardif : verrou de la demande suivante effacé')
    s.db.vider()
    achever(s)
    T.deepEqual(dernier(s, 1, 'boutiqueResult'), { ok = true, id = 'scarh', balance = 3500 },
        'demande suivante livrée après le rappel tardif')
    T.equal(#recus(s, 1, 'boutiqueResult'), 2, 'réponse en double à la première demande')
end

-- Demande purgée par une déconnexion : son rappel SQL tardif ne libère pas le verrou
-- de la demande suivante du même numéro, même s'il arrive après.
do
    local s = serveur()
    s.db.soldes[ALICE] = 1000
    s.db.soldes['license:carol'] = 5000
    s.db.differe = true
    jouer(s, 1, 'gf_stats:buyPack', 'scarh')     -- Alice : lecture du solde en attente (solde insuffisant)
    jouer(s, 1, 'playerDropped')                 -- Alice quitte : verrou purgé
    s.joueurs[1] = 'Carol'                       -- Carol prend le numéro 1
    s.sb:advance(500)
    jouer(s, 1, 'gf_stats:buyPack', 'keyhawk')   -- Carol : deuxième demande, verrou tenu
    local lectures = s.db.compte.scalar or 0
    local reponseAlice = table.remove(s.db.file, 1) -- réponse de la lecture d'Alice, en tête de file
    if reponseAlice then reponseAlice() end
    s.sb:advance(500)
    jouer(s, 1, 'gf_stats:buyPack', 'scarh')     -- Carol : troisième demande, pendant le verrou de la deuxième
    T.equal(s.db.compte.scalar or 0, lectures, 'troisième demande admise pendant le verrou de la deuxième')
    s.db.differe = false
    achever(s)
end

-- Source réattribuée pendant le débit : le pack n'est remis à personne d'autre,
-- le prix est rendu à l'acheteur (Alice), aucune réponse ni notification ne part
-- vers la source, et aucune trace ne contient d'identifiant.
do
    local s = serveur()
    s.db.soldes[ALICE] = 2000
    s.db.differe = true
    jouer(s, 1, 'gf_stats:buyPack', 'scarh')
    s.db.vider()                  -- lecture faite, débit en attente
    jouer(s, 1, 'playerDropped')  -- Alice quitte
    s.joueurs[1] = 'Carol'        -- Carol prend le numéro 1
    achever(s)
    T.equal(s.db.soldes[ALICE], 2000, 'prix d\'Alice non rendu après une source réattribuée')
    T.equal(s.db.soldes['license:carol'], nil, 'Carol débitée')
    T.equal(#s.appels, 0, 'pack remis à la source réattribuée')
    T.equal(#recus(s, 1, 'boutiqueResult'), 0, 'réponse envoyée à la source réattribuée')
    T.equal(#s.notifications, 0, 'notification envoyée à la source réattribuée')
    T.equal(#s.db.journal, 0, 'achat non livré journalisé')
    T.equal(fuiteIdentifiant(s), false, 'identifiant de licence dans une trace')
end

-- Source réattribuée pendant la remise : la confirmation d'achat ne part pas vers le
-- nouvel occupant ; le pack reste livré et débité à Alice.
do
    local options = {}
    local s = serveur(options)
    options.octroiArme = function()
        s.joueurs[1] = 'Carol'
        return true, 'granted'
    end
    s.db.soldes[ALICE] = 2000
    acheter(s, 1, 'scarh')
    T.equal(#recus(s, 1, 'boutiqueResult'), 0, 'réponse d\'achat envoyée à la source réattribuée')
    T.equal(#s.notifications, 0, 'notification envoyée à la source réattribuée pendant la remise')
    T.equal(s.db.soldes[ALICE], 500, 'débit du pack remis à Alice')
end

-- Journal d'achat en échec : le pack est livré, la réponse reste ok, et une
-- ligne ALERTE (nom, source, pack, prix ; sans identifiant) est écrite.
do
    local s = serveur()
    s.db.soldes[ALICE] = 2000
    s.db.silence = 'INSERT INTO gf_shop_purchases'
    acheter(s, 1, 'scarh')
    T.equal(#s.appels, 1, 'octroi du SCAR-H malgré le journal en échec')
    T.deepEqual(dernier(s, 1, 'boutiqueResult'), { ok = true, id = 'scarh', balance = 500 },
        'achat livré : réponse ok malgré le journal en échec')
    attendre(s, DELAI_GARDE)
    local lignes = alertes(s)
    T.equal(#lignes, 1, 'journal en échec : une seule ligne ALERTE')
    T.check(lignes[1] ~= nil and lignes[1]:find('scarh', 1, true) ~= nil, 'ALERTE sans le pack')
    T.check(lignes[1] ~= nil and lignes[1]:find('1500', 1, true) ~= nil, 'ALERTE sans le prix')
    T.check(lignes[1] ~= nil and lignes[1]:find('Alice', 1, true) ~= nil, 'ALERTE sans le nom du joueur')
    T.check(lignes[1] ~= nil and lignes[1]:find('(id 1)', 1, true) ~= nil, 'ALERTE sans le numéro de source')
    T.equal(fuiteIdentifiant(s), false, 'identifiant de licence dans une trace')
    s.db.silence = nil
end

-- Réponse de base perdue après un achat livré : la réponse part avec le solde
-- calculé ; l'achat suivant, dont la lecture du solde reste sans réponse, reçoit
-- lui aussi une réponse « error » après le délai (le verrou est libéré).
do
    local s = serveur()
    s.db.soldes[ALICE] = 2000
    jouer(s, 1, 'gf_stats:boutique') -- le solde 2000 entre dans le cache
    s.db.silence = 'SELECT balance FROM gf_coins' -- plus aucune lecture ne répond
    acheter(s, 1, 'scarh')
    T.equal(s.db.soldes[ALICE], 500, 'débit du SCAR-H')
    T.equal(#s.appels, 1, 'octroi du SCAR-H')
    T.deepEqual(dernier(s, 1, 'boutiqueResult'), { ok = true, id = 'scarh', balance = 500 },
        'achat livré avec le solde calculé')
    s.sb:advance(500) -- anti-spam : 400 ms entre deux demandes
    jouer(s, 1, 'gf_stats:buyPack', 'keyhawk')
    attendre(s, DELAI_GARDE)
    T.deepEqual(dernier(s, 1, 'boutiqueResult'), { ok = false, id = 'keyhawk', reason = 'error' },
        'lecture perdue : le joueur reçoit une réponse (verrou libéré)')
    T.equal(s.db.compte.update or 0, 1, 'un seul débit (celui du SCAR-H), aucun pour la lecture perdue')
    s.db.silence = nil
end

-- Catalogue sans solde (lecture en panne) : pas de solde à 0 mis en cache, le
-- catalogue part avec une erreur et sans solde ; après le retour de la base, le
-- solde réel est relu.
do
    local s = serveur()
    s.db.soldes[ALICE] = 2000
    s.db.silence = 'SELECT balance FROM gf_coins'
    jouer(s, 1, 'gf_stats:boutique')
    attendre(s, DELAI_GARDE)
    local c = dernier(s, 1, 'boutique')
    T.check(c ~= nil, 'catalogue absent quand la lecture du solde échoue')
    T.equal(c and c.balance, nil, 'solde affiché alors que la lecture a échoué')
    T.equal(c and c.error, 'error', 'catalogue sans erreur signalée')
    s.db.silence = nil
    s.sb:advance(500)
    jouer(s, 1, 'gf_stats:boutique')
    T.equal(dernier(s, 1, 'boutique').balance, 2000, 'solde réel après le retour de la base (pas de 0 en cache)')
    T.equal(dernier(s, 1, 'boutique').error, nil, 'erreur signalée après le retour de la base')
end

-- Don admin sur erreur SQL : le rappel de OffrirCoins arrive après le délai
-- avec 0, et la commande coins répond « Base indisponible. ». Le don à issue
-- inconnue est signalé par une ligne ALERTE.
do
    local s = serveur()
    s.db.silence = 'INSERT INTO gf_coins'
    local credites
    s.sb.provided.OffrirCoins({ 1 }, 500, function(n) credites = n end)
    s.sb:advance(DELAI_GARDE - 1)
    achever(s)
    T.equal(credites, nil, 'rappel de OffrirCoins avant le délai de garde')
    attendre(s, 1)
    T.equal(credites, 0, 'OffrirCoins ne rappelle jamais après une panne')
    T.equal(#alertes(s), 1, 'don à issue inconnue : une ligne ALERTE attendue')
    s.db.silence = nil
end

do
    local s = serveur()
    s.db.silence = 'INSERT INTO gf_coins'
    s.commandes.coins(4, { '1', '250' })
    attendre(s, DELAI_GARDE)
    local derniere = s.notifications[#s.notifications]
    T.equal(derniere and derniere.texte, 'Base indisponible.', 'commande coins pendant une panne')
    s.db.silence = nil
end

for _, s in ipairs(TOUS) do
    T.equal(#s.db.inattendus, 0, 'requête SQL non prévue par le bouchon : ' .. table.concat(s.db.inattendus, ' | '))
end

T.finish('boutique serveur')
