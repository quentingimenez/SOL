-- Catalogue, dons administratifs et règlements de la boutique.
-- Les adresses de transport, les UID publics et les comptes Cfx sont distincts.

local RACINE = os.getenv('GF_ROOT') or '.'
package.path = RACINE .. '/tests/lua/lib/?.lua;' .. package.path

local F = require('fivem')
local T = require('assert')

local RESSOURCE = 'server-data/resources/[sol]/gf_stats/'
local ALICE = 'fivem:101'
local DELAI_GARDE = 10000 -- ms : délai de garde d'une requête SQL sans réponse (boutique.lua)

-- Lectures et dons avec réponse différée, absente ou erreur au lancement.
local function baseSimulee()
    local db = {
        soldes = {}, compte = {}, file = {}, differe = false,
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
    db.oxmysql = oxmysql

    function db.vider()
        local attente = db.file
        db.file = {}
        for _, action in ipairs(attente) do action() end
    end

    return db
end

local TOUS = {} -- serveurs créés par le test, pour le contrôle final des requêtes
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
    local notifications, sorties, commandes = {}, {}, {}
    local ids = { Alice = ALICE, Bob = 'fivem:202', Admin = 'fivem:404', Carol = 'fivem:303' }
    local base = require('comptes')({ Pret = function() return true end }, function(src)
        if sansIdentifiant[src] or not joueurs[src] then return end
        return ids[joueurs[src]], 'visite-' .. joueurs[src], 70 + src
    end)
    for src in pairs(joueurs) do base:Session(src) end
    local opts = {
        resource = 'gf_stats',
        source = 1,
        exports = {
            oxmysql = db.oxmysql,
            gf_db = base,
            gf_inventory = {
                GetObtained = function(_, src) lectures.armes = lectures.armes + 1 return obtenus[src] or {} end,
                GetOwnedVehicles = function(_, src) lectures.garage = lectures.garage + 1 return vehicules[src] or {} end,
            },
            gf_core = {
                Peut = function(_, src, droit) return droit == 'don.coins' and fondateurs[src] == true end,
                Notify = function(_, src, texte) notifications[#notifications + 1] = { src = src, texte = texte } end,
            },
            gf_admin = {
                LogAction = function(_, ...) journal[#journal + 1] = table.pack(...) end,
                PreparerAction = function(_, src, nom, cible)
                    local compte = joueurs[cible]
                    return function(details) journal[#journal + 1] = { src, nom, cible, details, compte } end
                end,
            },
        },
        globals = {
            GFStats = {
                estAppelable = function(v) return type(v) == 'function' end,
            },
            GetPlayerName = function(src) return joueurs[src] end,
            GetResourceState = function() return options.gfAdmin or 'started' end,
            RegisterCommand = function(nom, fn) commandes[nom] = fn end,
            print = function(...) sorties[#sorties + 1] = table.concat({ ... }, ' ') end,
        },
    }

    local sb = F.sandbox(opts)
    sb:load('server-data/resources/[sol]/gf_db/visites.lua')
    sb:load(RESSOURCE .. 'economie.lua')
    sb:load(RESSOURCE .. 'transactions.lua')
    sb:load(RESSOURCE .. 'boutique.lua')

    local s = {
        sb = sb, opts = opts, db = db, notifications = notifications,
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

-- --------------------------------------------------------------- dons admin
do
    local s = serveur()
    local credites
    s.sb.provided.OffrirCoins({ 71, 72, 79, 71 }, 500, function(n) credites = n end)
    T.equal(credites, 2, 'joueurs crédités (79 absent et 71 en double)')
    T.equal(s.db.soldes[ALICE], 500, 'crédit d\'Alice')
    T.equal(s.db.soldes['fivem:202'], 500, 'crédit de Bob')
    T.equal(dernier(s, 1, 'boutique').balance, 500, 'solde renvoyé à Alice après le don')
    local bas, haut
    s.sb.provided.OffrirCoins({ 71 }, 0, function(n) bas = n end)
    s.sb.provided.OffrirCoins({ 71 }, 1000001, function(n) haut = n end)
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
        coins(0, { '71', '250' })
        T.equal(s.db.soldes[ALICE], 250, 'crédit par la console')
        T.equal(s.sorties[#s.sorties], '[gf_stats] 250 coins ajoutés à Alice.', 'compte rendu console')
        coins(2, { '71', '250' })
        T.equal(s.db.soldes[ALICE], 250, 'crédit par un joueur non fondateur')
        T.equal(#s.journal, 1, 'un refus ne laisse aucune ligne de journal')
        T.equal(s.notifications[#s.notifications].texte, 'Réservé aux administrateurs.', 'refus non admin')
        coins(4, { 'x', '10' })
        T.equal(s.notifications[#s.notifications].texte,
            'Usage : coins <UID joueur> <montant> (1 à 1 000 000).', 'usage sans cible valide')
        coins(4, { '71', '0' })
        T.equal(s.db.soldes[ALICE], 250, 'montant nul crédité')
        coins(4, { '71', '100' })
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

do
    local s = serveur()
    s.db.differe = true
    s.commandes.coins(0, { '71', '100' })
    s.joueurs[1] = 'Carol'
    s.db.vider()
    T.equal(#s.journal, 1, 'don confirmé après le départ de la cible')
    T.equal((s.journal[1] or {})[5], 'Alice', 'don attribué au compte initial')
end

do
    local s = serveur()
    local ex = s.sb.env.exports
    local session = ex.gf_db.Session
    ex.gf_core.Peut = function()
        ex.gf_db.Session = function(self, id)
            local compte, jeton, uid = session(self, id)
            if id == 1 then jeton = 'retour' end
            return compte, jeton, uid
        end
        return true
    end
    s.commandes.coins(4, { '71', '100' })
    T.equal(s.db.soldes[ALICE] or 0, 0, 'aucun don à un joueur revenu pendant les droits')
end
for _, moment in ipairs({ 'droits', 'journal' }) do
    local s = serveur()
    local ex = s.sb.env.exports
    local function reloger() s.joueurs[4] = 'Carol' return true end
    if moment == 'droits' then ex.gf_core.Peut = reloger else ex.gf_admin.PreparerAction = reloger end
    s.commandes.coins(4, { '71', '100' })
    T.equal(s.db.soldes[ALICE] or 0, 0, 'aucun don de coins après changement pendant ' .. moment)
end

do -- gf_admin arrêté : le don passe, sans appel au journal
    local s = serveur({ gfAdmin = 'stopped' })
    s.commandes.coins(4, { '71', '100' })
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

-- La visite qui vient d'être confirmée ne doit perdre ni la lecture
-- du solde ni sa cadence à cause d'un signal concernant l'ancienne.
do
    local s = serveur()
    jouer(s, 1, 'gf_stats:boutique')
    s.joueurs[1] = 'Carol'
    s.db.soldes['fivem:303'] = 831
    s.db.differe = true
    jouer(s, 1, 'gf_stats:boutique')
    jouer(s, 1, 'playerDropped')
    s.sb:advance(1)
    s.db.vider()
    T.equal((dernier(s, 1, 'boutique') or {}).balance, 831, 'lecture de la nouvelle visite préservée')
    jouer(s, 1, 'gf_stats:boutique')
    T.equal(#s.db.file, 0, 'le départ antérieur ne réinitialise pas le délai de la boutique')
end

-- Un don à la même personne peut finir après sa reconnexion.
-- Le menu déjà en lecture doit alors afficher le solde confirmé.
do
    local s = serveur()
    local ancien = s.opts.exports.gf_db.Session
    s.db.soldes[ALICE], s.db.differe = 500, true
    s.sb.provided.OffrirCoins({ 71 }, 100, function() end)
    s.opts.exports.gf_db.Session = function(self, route)
        local id, _, uid = ancien(self, route)
        return id, 'autre-visite', uid
    end
    jouer(s, 1, 'gf_stats:boutique')
    s.db.vider()
    s.db.vider()
    T.equal((dernier(s, 1, 'boutique') or {}).balance, 600, 'solde actualisé pour la consultation après reconnexion')
    T.equal(#s.notifications, 0, 'le don terminé ne notifie pas la nouvelle visite')
    T.equal(#recus(s, 1, 'boutique'), 1, 'une seule réponse de boutique après actualisation')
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
    s.sb.provided.OffrirCoins({ 71 }, 500, function(n) credites = n end)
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
    s.commandes.coins(4, { '71', '250' })
    attendre(s, DELAI_GARDE)
    local derniere = s.notifications[#s.notifications]
    T.equal(derniere and derniere.texte, 'Base indisponible.', 'commande coins pendant une panne')
    s.db.silence = nil
end

do
    local s = serveur()
    local credites
    s.sb.provided.OffrirCoins({ 1, 2 }, 100, function(n) credites = n end)
    T.equal(credites, 0, 'adresses réutilisables refusées')
    s.db.differe = true
    s.sb.provided.OffrirCoins({ 71 }, 100, function(n) credites = n end)
    s.joueurs[1] = 'Carol'
    s.db.vider()
    T.equal(s.db.soldes[ALICE], 100, 'don attribué au compte demandé')
    T.equal(s.db.soldes['fivem:303'], nil, 'aucun don au nouvel occupant')
    T.equal(#s.notifications, 0, 'aucun avis à un tiers')
    T.equal(#s.sb.sent, 0, 'aucun solde à un tiers')
    T.equal(credites, 1, 'don confirmé')
end

do
    local s = serveur()
    s.db.soldes[ALICE] = 100
    s.db.differe = true
    jouer(s, 1, 'gf_stats:boutique')
    s.db.soldes[ALICE] = 200
    s.sb:advance(500)
    jouer(s, 1, 'gf_stats:boutique')
    table.remove(s.db.file, 2)()
    s.db.vider()
    T.equal(dernier(s, 1, 'boutique').balance, 200, 'solde récent')
    T.equal(#recus(s, 1, 'boutique'), 1, 'lecture dépassée ignorée')
end

-- Achats. Le règlement écrit le débit, l'article, le journal et le reçu
-- sur la même connexion SQL. On compare donc les données durables après
-- chaque refus ou exception, y compris au moment du commit.
local modele = require('reglements')

local function acheter(s, cle) s:envoyer('gf_stats:buyPack', cle) end

-- La transaction lit la possession sous verrou. Elle ne charge ni l’autre
-- inventaire ni l’intégralité d’un casier pour décider d’un achat.
for _, cas in ipairs({{'scarh',1,0},{'keyhawk',0,1},{'inconnu',0,0},{'astronmans',0,0}}) do
    local s, lectures = modele.serveur(), { armes=0, garage=0 }
    s.etat.coins = 5000
    s.avant = function(q)
        if q:match('^SELECT .*FROM gf_player_weapons ') then lectures.armes = lectures.armes + 1 end
        if q:match('^SELECT .*FROM gf_player_vehicles ') then lectures.garage = lectures.garage + 1 end
    end
    acheter(s, cas[1])
    T.deepEqual(lectures, { armes=cas[2], garage=cas[3] }, 'inventaire ciblé pour '..cas[1])
    T.equal(s.lecturesInventaire, 0, 'pas de lecture globale pour '..cas[1])
end

for _, p in ipairs(modele.serveur().sb.env.GFEconomie.BOUTIQUE.packs) do
    local s = modele.serveur()
    s.etat.coins = p.price
    local arme = p.kind == 'arme'
    local cle = arme and p.id or p.content.model
    if arme then s.coloris[cle] = { 'variante' } else s.autos[1].model = cle end
    acheter(s, p.id)
    local reponse, numero = s:dernier('boutiqueResult')
    if p.soon then
        T.deepEqual(reponse, { ok = false, id = p.id, reason = 'soon', balance = p.price }, 'pack à venir')
        T.equal(s.etat.coins, p.price, 'aucun débit')
        T.check(not s:chercher('UPDATE gf_coins'), 'aucune tentative de débit')
    else
        T.deepEqual(reponse, { ok = true, id = p.id, balance = 0 }, 'achat au prix exact')
        T.check(numero ~= nil, 'numéro du reçu confirmé')
        T.equal(s.etat.coins, 0, 'prix entièrement débité')
        local pos, params = s:chercher('UPDATE gf_coins')
        T.deepEqual(params, { p.price, p.price, modele.A, p.price }, 'solde et dépenses')
        T.check(s.historique[pos]:find('spent = spent +', 1, true) ~= nil, 'dépenses cumulées')
        T.deepEqual(s.etat.achats, { { modele.A, p.id, p.price } }, 'journal de vente')
        T.equal(#s.messages, 1, 'acheteur prévenu une seule fois')
        T.equal(s.messages[1][1], 7, 'avis adressé au bon client')
        if arme then
            T.equal(s.etat.armes[cle], 'boutique', 'origine au casier')
            T.equal(s.etat.armes.variante, 'coloris', 'remise des variantes')
            T.deepEqual(s.casier, { { modele.A, 71, { cle, 'variante' } } }, 'rafraîchissement du bon compte')
        else
            T.equal(s.etat.auto[cle], 'boutique', 'origine au garage')
        end
        acheter(s, p.id)
        T.equal(s.transactions, 1, 'aucun second achat dans les 400 ms')
        s:envoyer('gf_stats:confirmerRecu', numero)
        s.sb:advance(400)
        s.etat.coins = p.price
        acheter(s, p.id)
        T.equal(s:dernier('boutiqueResult').reason, 'owned', 'déjà possédé après achat')
        T.equal(s.etat.coins, p.price, 'refus du double débit')
        T.equal(#s.etat.achats, 1, 'aucune ligne superflue')
    end
end

for _, cas in ipairs({
    { 42, 'unknown' }, { { 'scarh' }, 'unknown' }, { string.rep('x', 60), 'unknown', string.rep('x', 32) },
    { 'inconnu', 'unknown', 'inconnu' }, { 'scarh', 'funds', 'scarh', 100 },
    { 'scarh', 'owned', 'scarh' }, { 'keyhawk', 'owned', 'keyhawk', 3000 },
}) do
    local s = modele.serveur()
    if cas[4] then s.etat.coins = cas[4] end
    if cas[2] == 'owned' then s.etat.armes.scarh, s.etat.auto.keyhawk = 'don', 'don' end
    local avant = modele.copie(s.etat)
    acheter(s, cas[1])
    T.deepEqual(s:dernier('boutiqueResult'), { ok = false, reason = cas[2], id = cas[3], balance = avant.coins },
        'refus ' .. cas[2])
    T.check(not s:chercher('UPDATE gf_coins'), 'refus avant débit')
    T.deepEqual(s.etat, avant, 'aucune écriture durable')
    T.equal(#s.casier, 0, 'aucune remise')
end

do
    local s = modele.serveur()
    s:envoyer('gf_stats:boutique')
    T.equal(s:dernier('boutique').balance, 2000, 'solde mis en cache')
    s.etat.coins = 100
    acheter(s, 'scarh')
    T.deepEqual(s:dernier('boutiqueResult'), { ok = false, id = 'scarh', reason = 'funds', balance = 100 },
        'relecture sous verrou malgré le cache')
    T.equal(s.etat.coins, 100, 'aucun débit en cas de course')
    s.sb:advance(500)
    s:envoyer('gf_stats:boutique')
    T.equal(s:dernier('boutique').balance, 100, 'cache renouvelé')
end

do
    local s = modele.serveur()
    s.id = nil
    acheter(s, 'scarh')
    T.equal(s.transactions, 0, 'aucun achat sans compte')
    T.equal(#s.casier, 0, 'aucun octroi sans compte')
    T.equal(s.etat.coins, 2000, 'aucun débit sans compte')
end

for _, cas in ipairs({
    { 'arme', 'grant' }, { 'vehicule', 'grant' }, { 'départ', 'owned' },
    { 'lanceur', 'error' }, { 'écriture', 'error' }, { 'journal', 'error' },
    { 'délai', 'error' }, { 'transaction', 'error' }, { 'concurrence', 'funds' },
}) do
    local s, panne = modele.serveur(), cas[1]
    s.etat.coins = 3000
    local avant = modele.copie(s.etat)
    if panne == 'arme' then s.coloris = {}
    elseif panne == 'vehicule' then s.indisponible = 'gf_inventory'
    elseif panne == 'départ' then s.armesDeDepart = { 'scarh' }
    elseif panne == 'lanceur' then s.debut = function() error('lancement impossible') end
    elseif panne == 'écriture' then s.zero = 'UPDATE gf_reglements'
    elseif panne == 'journal' then s.zero = 'INSERT INTO gf_shop_purchases'
    elseif panne == 'délai' then
        s.apres = function(q)
            if q:find('UPDATE gf_coins', 1, true) then s.sb:advance(DELAI_GARDE + 1) end
        end
    elseif panne == 'transaction' then s.coupure = 1
    elseif panne == 'concurrence' then s.zero = 'UPDATE gf_coins' end
    acheter(s, panne == 'vehicule' and 'keyhawk' or 'scarh')
    T.deepEqual(s.etat, avant, panne .. ' : annulation du débit, de la livraison et du journal')
    T.equal(#s.casier, 0, 'casier intact')
    T.equal(#s.messages, 0, 'aucune notification de livraison')
    local refus = s:dernier('boutiqueResult')
    T.equal(refus.ok, false, 'vente refusée')
    T.equal(refus.reason, cas[2], 'motif du refus ' .. panne)
    T.equal(#recus(s, 7, 'boutiqueResult'), 1, 'une seule réponse')
    T.equal(#alertes({ sorties = s.journaux }), cas[2] == 'error' and 1 or 0, 'alerte réservée aux pannes')
    T.check(not fuiteIdentifiant({ sorties = s.journaux }), 'aucun identifiant dans les alertes')
    s.sb:advance(500)
    s.coloris.scarh, s.armesDeDepart, s.indisponible, s.debut, s.zero, s.coupure, s.apres = {}, {}, nil, nil, nil, nil, nil
    acheter(s, 'scarh')
    T.equal(s.validations, 1, 'verrou libéré après ' .. panne)
end

-- Le rappel SQL d'une demande périmée ne libère jamais le verrou de la
-- suivante. Les deux reprises sont suspendues puis relancées dans le désordre.
for _, depart in ipairs({ false, true }) do
    local s = modele.serveur()
    local etapes = 0
    s.apres = function(q)
        if q:find('UPDATE gf_coins', 1, true) then
            etapes = etapes + 1
            coroutine.yield()
        end
    end
    local function lancer()
        local co = coroutine.create(function() acheter(s, 'scarh') end)
        assert(coroutine.resume(co))
        return co
    end
    local ancien = lancer()
    if depart then
        s:envoyer('playerDropped')
        s.visite = 'reconnexion'
    else
        s.sb:advance(DELAI_GARDE + 1)
    end
    local suivant = lancer()
    assert(coroutine.resume(ancien))
    s.sb:advance(500)
    acheter(s, 'scarh')
    T.equal(s.transactions, 2, 'le traitement suivant reste verrouillé')
    T.equal(etapes, 2, 'deux attentes seulement')
    assert(coroutine.resume(suivant))
    T.equal(s.annulations, 1, 'première vente annulée')
    T.equal(s.validations, 1, 'deuxième vente validée')
    T.equal(s.etat.coins, 500, 'un seul débit')
    T.equal(#recus(s, 7, 'boutiqueResult'), depart and 1 or 2, 'aucun rappel périmé')
end

do
    local s = modele.serveur()
    s.commit = function() error('réponse du serveur perdue') end
    acheter(s, 'scarh')
    T.equal(s:dernier('boutiqueResult').reason, 'error', 'ack perdu')
    T.equal(s.etat.coins, 500, 'débit réel')
    T.equal(#s.etat.achats, 1, 'journal validé malgré la réponse perdue')
    T.equal(s.etat.armes.scarh, 'boutique', 'arme livrée malgré la réponse perdue')
    s.commit = nil
    s.sb:advance(500)
    s.etat.coins = 800 -- don distinct après la vente
    acheter(s, 'keyhawk')
    local reprise, recu = s:dernier('boutiqueResult')
    T.equal(recu, s.etat.recus.boutique.id, 'reprise du reçu initial')
    T.equal(reprise.id, 'scarh', 'aucune confusion entre les deux articles')
    T.equal(reprise.balance, 800, 'solde actuel après le don')
    T.check(s:dernier('error') ~= nil, 'nouvel achat à réessayer explicitement')
    T.equal(#s.etat.achats, 1, 'aucune nouvelle vente implicite')
    T.equal(s.etat.coins, 800, 'aucun double débit')
    T.equal(#s.casier, 1, 'casier actualisé à la reprise')
    T.equal(#s.messages, 0, 'pas de deuxième notification de succès')
end

for _, s in ipairs(TOUS) do
    T.equal(#s.db.inattendus, 0, 'requête SQL non prévue par le bouchon : ' .. table.concat(s.db.inattendus, ' | '))
end

T.finish('boutique serveur')
