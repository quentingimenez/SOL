-- =============================================================================
--  gf_stats : exports à rappel (GetPlayerStats, OffrirTrefles, DepenserTrefles,
--  GagnerTrefles, OffrirCoins).
--  Lancement depuis la racine : lua5.4 tests/lua/stats_exports_test.lua
--
--  Une fonction passée à l'export d'une AUTRE ressource y arrive comme une
--  référence de fonction FiveM : une table avec __call, pas une fonction Lua.
--  Les vrais fichiers sont chargés ; chaque export est appelé avec les deux
--  formes. La fin vérifie la chaîne complète avec le vrai gf_menu/server.lua.
-- =============================================================================

package.path = (os.getenv('GF_ROOT') or '.') .. '/tests/lua/lib/?.lua;' .. package.path
local T = require('assert')
local F = require('fivem')

local SOL = 'server-data/resources/[sol]/'
local ALICE, SANS_IDENTIFIANT, ABSENT, UID = 3, 4, 99, 321

-- Même forme que funcref_mt (scheduler.lua de citizen) : appelable, non indexable.
local function referenceFiveM(fonction)
    return setmetatable({}, {
        __call = function(_, ...) return fonction(...) end,
        __index = function() error('Cannot index a funcref', 2) end,
        __newindex = function() error('Cannot set indexes on a funcref', 2) end,
    })
end

local function fonctionLua(fonction)
    return function(...) return fonction(...) end
end

local FORMES = {
    { nom = 'fonction Lua', creer = fonctionLua },
    { nom = 'référence FiveM', creer = referenceFiveM },
}
local NON_APPELABLES = {
    { nom = 'nil' },
    { nom = 'false', valeur = false },
    { nom = 'texte', valeur = 'cb' },
    { nom = 'table', valeur = {} },
    { nom = 'table sans __call', valeur = setmetatable({}, { __index = {} }) },
}

local LIGNE = { kills = 4, deaths = 2, matches = 7, wins = 3, member_since = '01/02/2026' }

local requetes = {}
local ligneStats = LIGNE       -- réponse de la base à la lecture des statistiques
local basePlante = false       -- oxmysql arrêté : l'appel lève une erreur
local reponseTrefles = 1       -- réponse de la base au crédit de trèfles
local reponseDebit = 1         -- réponse de la base au débit de trèfles (lignes touchées)

local oxmysql = {
    single = function(_, _, _, suite)
        requetes[#requetes + 1] = 'single'
        if basePlante then error('oxmysql arrêté') end
        suite(ligneStats)
    end,
    execute = function(_, _, _, suite)
        requetes[#requetes + 1] = 'execute'
        suite(reponseTrefles)
    end,
    update = function(_, _, _, suite)
        requetes[#requetes + 1] = 'update'
        suite(reponseDebit)
    end,
    scalar = function(_, _, _, suite) suite(0) end,
}

local joueurs = { [ALICE] = 'Alice', [SANS_IDENTIFIANT] = 'Bob' }

local function nomDuJoueur(src) return joueurs[src] end

local base = require('comptes')({ Pret = function() return true end }, function(src)
    if src == ALICE then return 'fivem:87654', 'partie', 321 end
end)

local function bacStats()
    local sb = F.sandbox({
        resource = 'gf_stats',
        exports = { gf_db = base, oxmysql = oxmysql, gf_core = {
            Notify = function() end,
            GetStarterWeapons = function() return { 'special', 'appistol' } end,
            GetWeaponCatalog = function()
                return {
                    { id = 'special', name = 'WEAPON_SPECIALCARBINE', label = 'Carabine' },
                    { id = 'appistol', name = 'WEAPON_APPISTOL', label = 'Perfo' },
                    { id = 'scar', name = 'WEAPON_SCARH', label = 'SCAR-H' },
                }
            end,
        } },
        globals = {
            print = function() end,
            GetResourceState = function() return 'started' end,
            GetPlayerName = nomDuJoueur,
            GetPlayers = function() return {} end,
            GetPlayerIdentifiers = function(src)
                if src == ALICE then return { 'license:alice' } end
                return { 'ip:127.0.0.1' }
            end,
            RegisterCommand = function() end,
        },
    })
    sb:load('server-data/resources/[sol]/gf_db/visites.lua')
    for _, fichier in ipairs({ 'server.lua', 'social.lua', 'economie.lua', 'transactions.lua', 'trefles.lua', 'boutique.lua' }) do
        sb:load(SOL .. 'gf_stats/' .. fichier)
    end
    return sb
end

local gfStats = bacStats()
T.equal(gfStats.provided.IdentifierOf(ALICE), 'fivem:87654', 'compte Cfx sélectionné côté serveur')
local GetPlayerStats = gfStats.provided.GetPlayerStats
local OffrirTrefles = gfStats.provided.OffrirTrefles

-- --------------------------------------------------------- GetPlayerStats

local function lire(forme, src)
    local appels = {}
    GetPlayerStats(src, forme.creer(function(stats) appels[#appels + 1] = { stats = stats } end))
    return appels
end

-- Le lobby demande explicitement la classe. Le menu Échap conserve son contrat initial.
ligneStats = { slot1 = 'scar', slot2 = 'appistol' }
GetPlayerStats(ALICE, function(data)
    T.equal(data.weapons[1].label, 'SCAR-H', 'premier emplacement du casier')
    T.equal(data.weapons[2].name, 'WEAPON_APPISTOL', 'deuxième emplacement du casier')
    T.equal(data.slot1, nil, 'les ids du casier restent internes')
end, true)
ligneStats = {}
GetPlayerStats(ALICE, function(data)
    T.equal(data.weapons[1].name, 'WEAPON_SPECIALCARBINE', 'première arme par défaut')
    T.equal(data.weapons[2].label, 'Perfo', 'deuxième arme par défaut')
end, true)
ligneStats = LIGNE

for _, forme in ipairs(FORMES) do
    local titre = 'GetPlayerStats, ' .. forme.nom

    local appels = lire(forme, ALICE)
    T.equal(#appels, 1, titre .. ' : un seul appel pour un joueur connu')
    T.deepEqual(appels[1] and appels[1].stats,
        { kills = 4, deaths = 2, matches = 7, wins = 3, memberSince = '01/02/2026' },
        titre .. ' : statistiques lues')

    for nom, src in pairs({ ['joueur absent'] = ABSENT, ['id invalide'] = 'x', ['sans identifiant'] = SANS_IDENTIFIANT }) do
        appels = lire(forme, src)
        T.equal(#appels, 1, ('%s : un seul appel (%s)'):format(titre, nom))
        T.equal(appels[1] and appels[1].stats, nil, ('%s : rien à lire (%s)'):format(titre, nom))
    end

    ligneStats = nil
    appels = lire(forme, ALICE)
    ligneStats = LIGNE
    T.equal(#appels, 1, titre .. ' : un seul appel sans ligne en base')
    T.equal(appels[1] and appels[1].stats, nil, titre .. ' : rien sans ligne en base')

    basePlante = true
    appels = lire(forme, ALICE)
    basePlante = false
    T.equal(#appels, 1, titre .. ' : un seul appel si la base est arrêtée')
    T.equal(appels[1] and appels[1].stats, nil, titre .. ' : rien si la base est arrêtée')
end

for _, cas in ipairs(NON_APPELABLES) do
    local avant = #requetes
    local ok, erreur = pcall(GetPlayerStats, ALICE, cas.valeur)
    T.check(ok, ('GetPlayerStats ignore un rappel non appelable (%s) : %s'):format(cas.nom, tostring(erreur)))
    T.equal(#requetes, avant, ('GetPlayerStats ne lit pas la base sans rappel (%s)'):format(cas.nom))
end

-- ---------------------------------------------------------- OffrirTrefles

local function offrir(forme, cibles, montant)
    local credites = {}
    OffrirTrefles(cibles, montant, forme.creer(function(nombre) credites[#credites + 1] = nombre end))
    return credites
end

for _, forme in ipairs(FORMES) do
    local titre = 'OffrirTrefles, ' .. forme.nom
    T.deepEqual(offrir(forme, { UID }, 50), { 1 }, titre .. ' : un joueur crédité')
    T.deepEqual(offrir(forme, { UID, ABSENT }, 50), { 1 }, titre .. ' : le joueur absent ne compte pas')
    T.deepEqual(offrir(forme, {}, 50), { 0 }, titre .. ' : liste vide')
    T.deepEqual(offrir(forme, 'x', 50), { 0 }, titre .. ' : liste invalide')
    T.deepEqual(offrir(forme, { UID }, 0), { 0 }, titre .. ' : montant refusé')
    reponseTrefles = nil
    T.deepEqual(offrir(forme, { UID }, 50), { 0 }, titre .. ' : base indisponible')
    reponseTrefles = 1
end

for _, cas in ipairs(NON_APPELABLES) do
    local avant = #requetes
    local ok, erreur = pcall(OffrirTrefles, { UID }, 50, cas.valeur)
    T.check(ok, ('OffrirTrefles accepte l\'absence de rappel (%s) : %s'):format(cas.nom, tostring(erreur)))
    T.equal(#requetes, avant + 1, ('OffrirTrefles crédite quand même (%s)'):format(cas.nom))
    -- Liste vide : le rappel est appelé hors de tout pcall.
    ok, erreur = pcall(OffrirTrefles, {}, 50, cas.valeur)
    T.check(ok, ('OffrirTrefles, liste vide sans rappel (%s) : %s'):format(cas.nom, tostring(erreur)))
end

-- --------------------------- DepenserTrefles et GagnerTrefles (pass de combat)
-- Le pass dispose de sa propre transaction, ces exports utilisent aussi l’UID.

local function appeler(nom, forme, ...)
    local reponses, args = {}, table.pack(...)
    args[args.n + 1] = forme.creer(function(...) reponses[#reponses + 1] = { ... } end)
    gfStats.provided[nom](table.unpack(args, 1, args.n + 1))
    return reponses
end

for _, forme in ipairs(FORMES) do
    local titre = 'DepenserTrefles, ' .. forme.nom
    T.deepEqual(appeler('DepenserTrefles', forme, ALICE, 50, 'essai'), { { false } }, titre .. ' : adresse de transport refusée')
    T.deepEqual(appeler('GagnerTrefles', forme, ALICE, 50, 'essai'), { { false } }, titre .. ' : adresse de transport refusée')
    T.deepEqual(appeler('DepenserTrefles', forme, UID, 50, 'essai'), { { true, 0 } }, titre .. ' : débit confirmé')
    reponseDebit = 0
    T.deepEqual(appeler('DepenserTrefles', forme, UID, 50, 'essai'), { { false } }, titre .. ' : solde insuffisant annoncé')
    reponseDebit = nil
    T.deepEqual(appeler('DepenserTrefles', forme, UID, 50, 'essai'), { { false } }, titre .. ' : panne annoncée')
    reponseDebit = 1
    T.deepEqual(appeler('DepenserTrefles', forme, ABSENT, 50, 'essai'), { { false } }, titre .. ' : joueur absent annoncé')

    titre = 'GagnerTrefles, ' .. forme.nom
    T.deepEqual(appeler('GagnerTrefles', forme, UID, 50, 'essai'), { { true } }, titre .. ' : crédit confirmé')
    reponseTrefles = nil
    T.deepEqual(appeler('GagnerTrefles', forme, UID, 50, 'essai'), { { false } }, titre .. ' : panne annoncée')
    reponseTrefles = 1

    titre = 'OffrirCoins, ' .. forme.nom
    T.deepEqual(appeler('OffrirCoins', forme, { UID, ABSENT }, 50), { { 1 } }, titre .. ' : un joueur crédité')
    T.deepEqual(appeler('OffrirCoins', forme, {}, 50), { { 0 } }, titre .. ' : liste vide')
end

for _, cas in ipairs(NON_APPELABLES) do
    for nom, args in pairs({
        DepenserTrefles = { UID, 50, 'essai' }, GagnerTrefles = { UID, 50, 'essai' },
    }) do
        local ok, erreur = pcall(gfStats.provided[nom], args[1], args[2], args[3], cas.valeur)
        T.check(ok, ('%s marche sans rappel (%s) : %s'):format(nom, cas.nom, tostring(erreur)))
    end
    local ok, erreur = pcall(gfStats.provided.OffrirCoins, {}, 50, cas.valeur)
    T.check(ok, ('OffrirCoins marche sans rappel (%s) : %s'):format(cas.nom, tostring(erreur)))
end

-- Le rappel est unique même si le pilote se tait, se réveille en retard
-- ou répond au moment où le propriétaire du casier change.
do
    local sb = bacStats()
    local lireStats = sb.provided.GetPlayerStats
    local session, single = base.Session, oxmysql.single
    local rappels, attente, traces = {}, nil, {}
    sb.env.print = function(ligne) traces[#traces + 1] = ligne end
    local function recevoir(data) rappels[#rappels+1] = data or false end
    oxmysql.single = function(_, _, _, suite) attente = suite end
    lireStats(ALICE, recevoir)
    sb:advance(5100)
    T.equal(rappels[1], false, 'réponse de secours sur pilote muet')
    attente(LIGNE)
    T.equal(#rappels, 1, 'unique réponse malgré une lecture tardive')
    T.equal(rappels[1], false, 'lecture tardive écartée')
    lireStats(ALICE, recevoir)
    base.Session = function() error('session interrompue') end
    local retour = pcall(attente, LIGNE)
    T.check(retour and rappels[2] == false, 'arrêt de gf_db pendant la lecture')
    base.Session, oxmysql.single = session, single
    sb.env.GFStats.equipment = function()
        base.Session = function() return 'fivem:999', 'autre', 777 end
    end
    lireStats(ALICE, recevoir, true)
    T.equal(rappels[3], false, 'propriétaire différent après la lecture du casier')
    base.Session = session
    oxmysql.single = function() error('identifiant du joueur fivem:123') end
    lireStats(ALICE, recevoir)
    T.check(not table.concat(traces):find('fivem:'), 'détail SQL privé')
    T.equal(#rappels, 4, 'une réponse à chaque lecture')
    oxmysql.single = single
end

-- ------------------------------------ menu Échap : gf_menu appelle gf_stats
-- L'export est appelé à travers une référence FiveM, comme en jeu.

local menu = F.sandbox({
    resource = 'gf_menu',
    source = ALICE,
    exports = {
        gf_db = base,
        gf_stats = { GetPlayerStats = function(_, src, rappel) GetPlayerStats(src, referenceFiveM(rappel)) end },
        gf_core = { GetMode = function() return 'lobby' end, Peut = function() return false end },
    },
    globals = {
        print = function() end,
        GetPlayerName = nomDuJoueur,
        GetPlayers = function() return { ALICE } end,
        GetConvar = function(_, defaut) return defaut end,
        GetConvarInt = function(_, defaut) return defaut end,
        GetResourceState = function(nom)
            return (nom == 'gf_stats' or nom == 'gf_db') and 'started' or 'stopped'
        end,
    },
})
menu:load(SOL .. 'gf_db/visites.lua')
for _, fichier in ipairs({ 'config_serveur.lua', 'menu_state.lua', 'server.lua' }) do
    menu:load(SOL .. 'gf_menu/' .. fichier)
end

menu.now = 10000
menu:emit('gf_menu:requestState')
T.equal(#menu.sent, 1, 'menu Échap : état envoyé tout de suite, sans attendre le délai de secours')
local etat = menu.sent[1] and menu.sent[1].args[1] or { stats = {}, me = {} }
T.equal(etat.me.id, 321, 'UID stable et non adresse réseau')
T.equal(etat.statsAvailable, true, 'menu Échap : statistiques disponibles')
T.equal(etat.stats.wins, 3, 'menu Échap : victoires')
T.equal(etat.stats.kd, '2.00', 'menu Échap : ratio')
T.equal(etat.me.memberSince, '01/02/2026', 'menu Échap : membre depuis')

menu:advance(5000)
T.equal(#menu.sent, 1, 'menu Échap : le délai de secours n\'envoie pas un second état')

T.finish('stats_exports')
