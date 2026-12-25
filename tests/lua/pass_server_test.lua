-- Pass de combat. Les consultations simulent les rappels oxmysql, les
-- règlements utilisent le même modèle transactionnel que la boutique.

local RACINE = os.getenv('GF_ROOT') or '.'
package.path = RACINE .. '/tests/lua/lib/?.lua;' .. package.path

local F = require('fivem')
local T = require('assert')

local RESSOURCE = 'server-data/resources/[sol]/gf_pass/'

-- Joueur 5 : connecté (nom connu) mais sans identifiant.
local NOMS = { [1] = 'Alice', [2] = 'Bob', [3] = 'Carole', [4] = 'David', [5] = 'SansId' }

local function identifierFaux(src)
    if src == 5 or NOMS[src] == nil then return nil end
    return 'fivem:100' .. tostring(src)
end

local function participant(id, gagne)
    return { compte = identifierFaux(id), uid = 700 + id, jeton = 'visite-' .. id, nom = NOMS[id], won = gagne }
end

local function serveur()
    local requetes, verdicts = {}, {}
    local transactions = {}
    local prints = {}
    local identites = {}
    local differe = false
    local attente = {}
    local function rappeler(fn)
        if differe then attente[#attente + 1] = fn else fn() end
    end

    local oxmysql = {}
    for _, methode in ipairs({ 'insert', 'single', 'execute', 'update' }) do
        oxmysql[methode] = function(_, sql, params, suite)
            requetes[#requetes + 1] = { methode = methode, sql = sql, params = params }
            local verdict = table.remove(verdicts, 1)
            if verdict == nil then error('requête SQL imprévue : ' .. methode) end
            if verdict == 'LEVE' then error('lanceur oxmysql en panne') end
            if verdict == 'MUET' then return end
            rappeler(function()
                if verdict == 'PANNE' or verdict == false then return suite(nil) end
                suite(verdict)
            end)
        end
    end

    local sb = F.sandbox({
        resource = 'gf_pass',
        globals = {
            MySQL = { startTransaction = function() transactions[#transactions + 1] = true return false end },
            GetPlayerName = function(id) return NOMS[id] end,
            print = function(...)
                local parties = {}
                for i = 1, select('#', ...) do parties[i] = tostring((select(i, ...))) end
                prints[#prints + 1] = table.concat(parties, ' ')
            end,
        },
        exports = {
            oxmysql = oxmysql,
            gf_db = require('comptes')({ Pret = function() return true end }, function(src)
                local force = identites[src]
                if force ~= nil then return force or nil end
                return identifierFaux(src)
            end),
        },
    })
    sb:load('server-data/resources/[sol]/gf_db/participants.lua')
    sb:load('server-data/resources/[sol]/gf_db/visites.lua')
    sb:load(RESSOURCE .. 'config.lua')
    sb:load(RESSOURCE .. 'regles.lua')
    sb:load('server-data/resources/[sol]/gf_stats/transactions.lua')
    sb:load(RESSOURCE .. 'server.lua')

    sb.requetes, sb.verdicts = requetes, verdicts
    sb.transactions = transactions
    sb.env.CreateThread = function(fn) fn() end
    sb.prints = prints
    sb.identites = identites
    function sb.differer() differe = true end
    function sb.livrer(n, index)
        local faits = 0
        while #attente > 0 and (n == nil or faits < n) do
            local rappel = table.remove(attente, index or 1)
            rappel()
            faits = faits + 1
        end
    end
    return sb
end

-- Un cas s'exécute isolé : une exception devient un échec nommé, la suite continue.
local function cas(nom, fonction)
    local ok, erreur = pcall(fonction)
    if not ok then T.check(false, nom .. ' : exception : ' .. tostring(erreur)) end
end

-- Déclenche un événement serveur comme si `src` en était la source.
local function depuis(sb, src, nom, ...)
    sb.env.source = src
    local handlers = sb.events[nom]
    T.check(handlers ~= nil and handlers[1] ~= nil, 'handler enregistré : ' .. nom)
    if handlers and handlers[1] then handlers[1](...) end
end

-- La fenêtre du pass espace ses demandes de plus de 400 ms.
local function demanderPass(sb, src)
    sb:advance(500)
    depuis(sb, src, 'gf_pass:pass')
end

local function reclamer(sb, src, niveau, piste)
    sb:advance(500)
    depuis(sb, src, 'gf_pass:claim', niveau, piste)
end

local function acheterPremium(sb, src)
    sb:advance(500)
    depuis(sb, src, 'gf_pass:buyPremium')
end

-- Dernier envoi gf_pass:hub destiné à `src` (nil si aucun).
local function reponse(sb, src)
    for i = #sb.sent, 1, -1 do
        local envoi = sb.sent[i]
        if envoi.nom == 'gf_pass:hub' and envoi.cible == src then return envoi end
    end
    return nil
end

-- Dernier envoi gf_pass:hub de genre `genre` ('claim', 'premium', 'error'...).
local function reponseDe(sb, src, genre)
    for i = #sb.sent, 1, -1 do
        local envoi = sb.sent[i]
        if envoi.nom == 'gf_pass:hub' and envoi.cible == src and envoi.args[1] == genre then
            return envoi
        end
    end
    return nil
end

-- Saison courante vue par le module du lot A.
local function saisonDe(sb) return sb.env.GFPass.saison(os.time()) end

-- Aucun journal ne doit contenir d'identifiant.
-- Préfixes des identifiants de joueur : aucun ne doit apparaître dans un journal.
local PREFIXES_IDENTIFIANTS = { 'license:', 'fivem:', 'steam:', 'discord:' }

local function journauxPropres(sb)
    for _, ligne in ipairs(sb.prints) do
        for _, prefixe in ipairs(PREFIXES_IDENTIFIANTS) do
            if ligne:find(prefixe, 1, true) then return false end
        end
    end
    return true
end

-- Écritures SQL (tout ce qui n'est pas un SELECT).
local function ecritures(sb)
    local n = 0
    for _, q in ipairs(sb.requetes) do
        if not q.sql:match('^%s*SELECT') then n = n + 1 end
    end
    return n
end

local function contientSQL(sb, i, fragment, message)
    local q = sb.requetes[i]
    T.check(q ~= nil and q.sql:find(fragment, 1, true) ~= nil,
        (message or 'SQL') .. ' : attendu « ' .. fragment .. ' »')
end

-- =============================================================================
--  1. Gains d'XP : gf:modeKill (10 XP par élimination, modes redzone/attack)
-- =============================================================================
cas('modeKill : upsert attack puis redzone, paramètres exacts, modes hors pass ignorés', function()
    local sb = serveur()
    local saison = saisonDe(sb)

    -- Élimination en mode attack : un upsert, paramètres exacts.
    sb.verdicts[1] = true
    depuis(sb, 0, 'gf:modeKill', { mode = 'attack', victim = participant(3), killer = participant(2) })
    T.equal(#sb.requetes, 1, 'modeKill attack : une requête')
    contientSQL(sb, 1, 'INSERT INTO gf_pass_progress', 'modeKill : upsert progression')
    contientSQL(sb, 1, 'ON DUPLICATE KEY UPDATE xp = xp + VALUES(xp)', "modeKill : cumul d'XP")
    T.deepEqual(sb.requetes[1].params, { 'fivem:1002', saison.id, 10 }, 'modeKill : identifier, saison, gain 10')
    T.equal(#sb.prints, 0, 'modeKill : aucun journal')

    -- Mode hors pass : rien à écrire.
    depuis(sb, 0, 'gf:modeKill', { mode = 'gungame', victim = participant(1), killer = participant(2) })
    T.equal(#sb.requetes, 1, 'modeKill gungame : aucune requête')

    -- Élimination en mode redzone : un upsert aussi.
    sb.verdicts[1] = true
    depuis(sb, 0, 'gf:modeKill', { mode = 'redzone', victim = participant(2), killer = participant(1) })
    T.equal(#sb.requetes, 2, 'modeKill redzone : une requête')
    T.deepEqual(sb.requetes[2].params, { 'fivem:1001', saison.id, 10 }, 'modeKill redzone : params')
end)

cas('modeKill : killer invalide ou données corrompues, aucune écriture ni journal', function()
    local sb = serveur()
    depuis(sb, 0, 'gf:modeKill', { mode = 'attack', victim = participant(3), killer = false })
    depuis(sb, 0, 'gf:modeKill', { mode = 'attack', victim = participant(3) })
    depuis(sb, 0, 'gf:modeKill', { mode = 'attack', victim = participant(3), killer = '2' })
    depuis(sb, 0, 'gf:modeKill', nil)
    T.equal(#sb.requetes, 0, 'modeKill killer invalide : aucune requête')
    T.equal(#sb.prints, 0, 'modeKill killer invalide : aucun journal')
end)

-- =============================================================================
--  2. Gains d'XP : gf:matchEnded (victoire 100, partie jouée 25)
-- =============================================================================
cas('résultats différés : seul le compte inscrit reçoit l’XP', function()
    local sb = serveur()
    local alice, bob = participant(1, true), participant(2, false)
    sb.identites[1], sb.identites[2] = 'fivem:9991', 'fivem:9992'
    sb.verdicts[1], sb.verdicts[2], sb.verdicts[3] = true, true, true
    depuis(sb, 0, 'gf:modeKill', { mode = 'attack', victim = bob, killer = alice })
    depuis(sb, 0, 'gf:matchEnded', { mode = 'attack', participants = { alice, bob, alice } })
    T.equal(#sb.requetes, 3, 'une attribution par compte et par événement')
    for i, id in ipairs({ 1, 1, 2 }) do
        T.equal((sb.requetes[i] or {params={}}).params[1], identifierFaux(id), 'compte figé à la place ' .. i)
    end
    depuis(sb, 0, 'gf:modeKill', { mode = 'attack', victim = 2, killer = 1 })
    depuis(sb, 0, 'gf:matchEnded', { mode = 'attack', participants = { { src = 1 }, { src = 2 } } })
    depuis(sb, 0, 'gf:modeKill', { mode = 'attack', victim = alice, killer = alice })
    depuis(sb, 0, 'gf:matchEnded', { mode = 'attack', participants = { alice, alice } })
    depuis(sb, 0, 'gf:matchEnded', { mode = 'attack', participants = { alice, 'corrompu', { src = 2 } } })
    T.equal(#sb.requetes, 3, 'aucune adresse brute, aucun gain contre soi-même')
end)

cas('matchEnded : une écriture par participant, victoire 100, défaite 25, solo ignoré', function()
    local sb = serveur()
    local saison = saisonDe(sb)

    -- Trois participants : une requête chacun, dans l'ordre reçu.
    sb.verdicts[1] = true
    sb.verdicts[2] = true
    sb.verdicts[3] = true
    depuis(sb, 0, 'gf:matchEnded', {
        mode = 'attack',
        map = 'dust2',
        participants = {
            participant(1, true),
            participant(2, false),
            participant(3),
        },
    })
    T.equal(#sb.requetes, 3, 'matchEnded : une requête par participant')
    T.deepEqual(sb.requetes[1].params, { 'fivem:1001', saison.id, 100 }, 'matchEnded : victoire 100')
    T.deepEqual(sb.requetes[2].params, { 'fivem:1002', saison.id, 25 }, 'matchEnded : défaite 25')
    T.deepEqual(sb.requetes[3].params, { 'fivem:1003', saison.id, 25 }, 'matchEnded : sans résultat 25')
    for i = 1, 3 do contientSQL(sb, i, 'gf_pass_progress', 'matchEnded : upsert') end

    -- Match solo : rien à écrire.
    depuis(sb, 0, 'gf:matchEnded', { mode = 'attack', participants = { participant(1, true) } })
    T.equal(#sb.requetes, 3, 'matchEnded solo : aucune requête')

    -- Mode hors pass : rien à écrire, même avec des participants.
    depuis(sb, 0, 'gf:matchEnded', { mode = 'gungame', participants = { participant(1), participant(2) } })
    T.equal(#sb.requetes, 3, 'matchEnded gungame : aucune requête')

    -- Entrées corrompues ou joueur sans identifiant : sautées sans journal,
    -- l'ordre des participants valides est conservé.
    sb.verdicts[1] = true
    depuis(sb, 0, 'gf:matchEnded', {
        mode = 'attack',
        participants = { 'corrompu', { src = 'abc' }, participant(5), participant(2, nil) },
    })
    T.equal(#sb.requetes, 4, 'matchEnded : seuls les participants valides sont écrits')
    T.deepEqual(sb.requetes[4].params, { 'fivem:1002', saison.id, 25 }, 'matchEnded : ordre des valides conservé')
    T.check(journauxPropres(sb), 'matchEnded : aucun identifiant dans les journaux')
end)

-- =============================================================================
--  3. gf_pass:pass : état complet du pass, sans aucune notification
-- =============================================================================
cas('pass au niveau maximum : coût du calcul indépendant du nombre de récompenses', function()
    local sb = serveur()
    local config = sb.env.Config.Pass
    local paliers, lectures, parcours = config.Paliers, 0, 0
    config.Paliers = setmetatable({}, { __index = function(_, cle)
        if cle == 'base' then lectures = lectures + 1 end
        return paliers[cle]
    end })
    sb.env.ipairs = function(liste)
        if liste == config.Rewards then parcours = parcours + 1 end
        return ipairs(liste)
    end
    sb.verdicts[1] = { xp = 11100, premium = 1 }
    sb.verdicts[2] = { { level = 30, track = 'premium' } }
    demanderPass(sb, 1)
    local d = reponseDe(sb, 1, 'pass').args[2]
    T.equal(d.etat.niveau, 30, 'au dernier seuil')
    T.equal(#d.rewards, 58, 'toutes les récompenses')
    for i, r in ipairs(d.rewards) do
        T.equal(r.recuperable, i ~= 58, 'disponibilité de la récompense ' .. i)
    end
    T.check(lectures <= 6, 'au plus cinq seuils et un début de palier, obtenu ' .. lectures)
    T.equal(parcours, 0, 'aucun parcours de la configuration à chaque ouverture')
end)

cas('pass : état complet d\'Alice (95 XP, free n1 prise), 58 récompenses, ordre et photos', function()
    local sb = serveur()
    local saison = saisonDe(sb)
    sb.verdicts[1] = { xp = 95, premium = 0 }
    sb.verdicts[2] = { { level = 1, track = 'free' } }
    demanderPass(sb, 1)

    T.equal(#sb.requetes, 2, 'pass : progression puis grants')
    T.equal(sb.requetes[1].methode, 'single', 'pass : progression lue ligne par ligne')
    T.equal(sb.requetes[2].methode, 'execute', 'pass : grants lus en liste')
    T.deepEqual(sb.requetes[1].params, { 'fivem:1001', saison.id }, 'pass : params progression')
    T.deepEqual(sb.requetes[2].params, { 'fivem:1001', saison.id }, 'pass : params grants')
    contientSQL(sb, 1, 'gf_pass_progress', 'pass : table progression')
    contientSQL(sb, 2, 'gf_pass_grants', 'pass : table grants')

    local envoi = reponse(sb, 1)
    T.check(envoi ~= nil, 'pass : réponse gf_pass:hub')
    if envoi then
        T.equal(envoi.args[1], 'pass', "pass : kind 'pass'")
        local d = envoi.args[2]
        T.equal(d.season.id, saison.id, 'pass : saison courante')
        T.equal(d.season.fin, saison.fin, 'pass : fin de saison')
        T.equal(d.xp, 95, 'pass : xp remontée de la base')
        T.equal(d.premium, false, 'pass : premium non acquis (TINYINT converti)')
        T.equal(d.prix, 5000, 'pass : prix premium de la config')
        T.equal(d.etat.niveau, 1, 'pass : palier 1 atteint avec 95 xp')
        T.equal(#d.rewards, 58, 'pass : 58 récompenses')

        local ordre = true
        for index, r in ipairs(d.rewards) do
            local i = index + (index >= 15 and 1 or 0) + (index >= 25 and 1 or 0)
            if r.niveau ~= math.floor((i - 1) / 2) + 1
                or r.piste ~= ((i % 2 == 1) and 'free' or 'premium') then
                ordre = false
            end
        end
        T.check(ordre, 'pass : ordre niveau 1..30, free avant premium à chaque niveau')
        -- Photo : la réponse porte le nom GTA des armes (clé gf_thumbs), pas seulement l'id.
        T.equal(d.rewards[7].gta, 'WEAPON_SCARH', 'pass : arme palier 4 free porte son nom GTA')
        T.equal(d.rewards[1].gta, nil, 'pass : un trèfle n a pas de nom GTA')

        local n1free, n1prem, n2free = d.rewards[1], d.rewards[2], d.rewards[3]
        T.deepEqual(
            { n1free.niveau, n1free.piste, n1free.kind, n1free.id, n1free.qty, n1free.label, n1free.pris, n1free.recuperable },
            { 1, 'free', 'trefles', 'trefles', 100, '100 trèfles', true, false },
            'pass : palier 1 free déjà pris')
        T.deepEqual(
            { n1prem.niveau, n1prem.piste, n1prem.kind, n1prem.qty, n1prem.pris, n1prem.recuperable },
            { 1, 'premium', 'trefles', 200, false, false },
            'pass : palier 1 premium verrouillé sans premium')
        T.deepEqual(
            { n2free.niveau, n2free.piste, n2free.recuperable, n2free.pris },
            { 2, 'free', false, false },
            'pass : palier 2 non atteint avec 95 xp')
        local dernier = d.rewards[58]
        T.deepEqual({ dernier.niveau, dernier.piste }, { 30, 'premium' }, 'pass : dernière récompense = n30 premium')
    end
    T.equal(#sb.prints, 0, 'pass : aucune notification ni journal au succès')
end)

cas('pass 500 xp : palier 4 atteint, récupérabilité des pistes', function()
    -- Bob : 500 XP (palier 4, seuil(4) = 440 cumulés), rien de pris :
    -- palier 4 free récupérable, palier 5 non atteint, premium verrouillée.
    local sb = serveur()
    sb.verdicts[1] = { xp = 500, premium = 0 }
    sb.verdicts[2] = {}
    demanderPass(sb, 2)
    local envoi = reponse(sb, 2)
    T.check(envoi ~= nil, 'pass 500 xp : réponse')
    if envoi then
        local d = envoi.args[2]
        T.equal(d.etat.niveau, 4, 'pass 500 xp : palier 4')
        T.equal(d.rewards[1].recuperable, true, 'pass 500 xp : palier 1 free récupérable')
        T.equal(d.rewards[2].recuperable, false, 'pass 500 xp : premium verrouillé')
        T.equal(d.rewards[7].recuperable, true, 'pass 500 xp : palier 4 free récupérable (seuil cumulé 440)')
        T.equal(d.rewards[8].recuperable, false, 'pass 500 xp : palier 4 premium verrouillée sans achat')
        T.equal(d.rewards[9].recuperable, false, 'pass 500 xp : palier 5 free non atteint (seuil cumulé 600)')
    end
end)

cas('pass premium : TINYINT 1 converti, piste premium débloquée', function()
    -- Carole : premium acquise (TINYINT 1) : piste premium débloquée.
    local sb = serveur()
    sb.verdicts[1] = { xp = 95, premium = 1 }
    sb.verdicts[2] = { { level = 1, track = 'free' } }
    demanderPass(sb, 3)
    local envoi = reponse(sb, 3)
    T.check(envoi ~= nil, 'pass premium : réponse')
    if envoi then
        local d = envoi.args[2]
        T.equal(d.premium, true, 'pass premium : TINYINT 1 converti en vrai')
        T.equal(d.rewards[1].pris, true, 'pass premium : n1 free marquée prise')
        T.equal(d.rewards[1].recuperable, false, 'pass premium : n1 free déjà prise')
        T.equal(d.rewards[2].recuperable, true, 'pass premium : n1 premium récupérable')
        T.equal(d.rewards[3].recuperable, false, 'pass premium : n2 premium non atteint')
    end
end)

cas('pass : anti-spam 400 ms par joueur et par type, fenêtre écoulée', function()
    local sb = serveur()
    sb.verdicts[1] = { xp = 10, premium = 0 }
    sb.verdicts[2] = {}
    demanderPass(sb, 1)
    T.check(reponse(sb, 1) ~= nil, 'anti-spam : première demande servie')

    local envoyes, requetesAvant = #sb.sent, #sb.requetes
    depuis(sb, 1, 'gf_pass:pass')
    T.equal(#sb.sent, envoyes, 'anti-spam : aucune réponse en trop')
    T.equal(#sb.requetes, requetesAvant, 'anti-spam : aucune requête en trop')

    sb.verdicts[1] = { xp = 0, premium = 0 }
    sb.verdicts[2] = {}
    depuis(sb, 2, 'gf_pass:pass')
    T.equal(#sb.sent, envoyes + 1, 'anti-spam : par joueur, pas global')

    sb:advance(500)
    sb.verdicts[1] = { xp = 10, premium = 0 }
    sb.verdicts[2] = {}
    depuis(sb, 1, 'gf_pass:pass')
    T.equal(#sb.sent, envoyes + 2, 'anti-spam : fenêtre de 400 ms écoulée')
end)

cas('pass : une déconnexion purge l\'anti-spam, la reconnexion immédiate est servie', function()
    local sb = serveur()
    sb.verdicts[1] = { xp = 10, premium = 0 }
    sb.verdicts[2] = {}
    demanderPass(sb, 1)
    depuis(sb, 1, 'playerDropped')
    -- La file de verdicts se consomme dans l'ordre : après les deux lectures
    -- précédentes, la demande suivante reçoit les index 1 et 2.
    sb.verdicts[1] = { xp = 10, premium = 0 }
    sb.verdicts[2] = {}
    local avant = #sb.requetes
    depuis(sb, 1, 'gf_pass:pass')
    T.equal(#sb.requetes, avant + 2, 'purge : la demande suivante est servie sans attendre 400 ms')
end)

-- D6a : une consultation sans identifiant reçoit une réponse d'erreur (le test
-- encodait auparavant l'absence de réponse, qui est le défaut).
cas('pass sans identifiant : réponse error, aucune requête, refus journalisé (D6a)', function()
    local sb = serveur()
    demanderPass(sb, 5)
    T.equal(#sb.requetes, 0, 'pass sans identifiant : aucune requête')
    local envoi = reponseDe(sb, 5, 'error')
    T.check(envoi ~= nil, 'pass sans identifiant : réponse error')
    if envoi then T.equal(envoi.args[2].message, 'Pass indisponible.', 'pass sans identifiant : message') end
    T.equal(#sb.prints, 1, 'pass sans identifiant : un journal')
    T.check(sb.prints[1]:find('consultation refusée', 1, true) ~= nil, 'pass sans identifiant : motif du journal')
    T.check(journauxPropres(sb), 'pass sans identifiant : journal sans identifiant')
end)

cas('pass : joueur sans ligne en base, pass vide', function()
    local sb = serveur()
    sb.verdicts[1] = false
    sb.verdicts[2] = {}
    demanderPass(sb, 1)
    local envoi = reponse(sb, 1)
    T.check(envoi ~= nil, 'joueur sans ligne : réponse')
    if envoi then
        local d = envoi.args[2]
        T.equal(d.xp, 0, 'joueur sans ligne : xp nulle')
        T.equal(d.premium, false, 'joueur sans ligne : premium fausse')
        T.equal(d.etat.niveau, 0, 'joueur sans ligne : palier 0')
        T.equal(d.rewards[1].recuperable, false, 'joueur sans ligne : palier 1 non atteint')
        T.equal(d.rewards[1].pris, false, 'joueur sans ligne : rien de pris')
    end
end)
cas('claim : les refus de paramètres consomment la même fenêtre que les demandes valides', function()
    local sb = serveur()
    reclamer(sb, 1, nil, 'free')
    depuis(sb, 1, 'gf_pass:claim', false, {})
    sb:advance(399)
    depuis(sb, 1, 'gf_pass:claim', 1, 'free')
    T.equal(#sb.prints, 1, 'un seul refus journalisé')
    T.equal(#sb.sent, 1, 'une seule réponse')
    T.equal(#sb.transactions, 0, 'pas de transaction dans la fenêtre')
    sb:advance(1)
    depuis(sb, 1, 'gf_pass:claim', 1, 'free')
    T.equal(#sb.transactions, 1, 'transaction permise une fois la fenêtre écoulée')
end)

cas('claim : paramètres invalides refusés avant toute requête', function()
    local sb = serveur()
    reclamer(sb, 1, 'abc', 'free')
    local envoi = reponse(sb, 1)
    T.check(envoi ~= nil and envoi.args[1] == 'error', "claim 'abc' : réponse error")
    T.equal(#sb.requetes, 0, "claim 'abc' : aucune requête")
    T.equal(#sb.prints, 1, "claim 'abc' : journal de refus")
    T.check(sb.prints[1]:find('paramètres invalides', 1, true) ~= nil, "claim 'abc' : motif du journal")
    T.check(journauxPropres(sb), "claim 'abc' : journal sans identifiant")

    reclamer(sb, 1, 1, 'gold')
    envoi = reponse(sb, 1)
    T.check(envoi ~= nil and envoi.args[1] == 'error', "claim track 'gold' : réponse error")
    T.equal(#sb.requetes, 0, "claim track 'gold' : aucune requête")
end)

cas('claim : niveaux hors pass (0 et 31) refusés avant lecture', function()
    local sb = serveur()
    sb.verdicts[1] = { xp = 500, premium = 0 }
    sb.verdicts[2] = {}
    reclamer(sb, 1, 0, 'free')
    local envoi = reponse(sb, 1)
    T.check(envoi ~= nil and envoi.args[1] == 'error', 'claim niveau 0 : réponse error')
    T.equal(#sb.requetes + #sb.transactions, 0, 'claim niveau 0 : aucune lecture')
    T.equal(ecritures(sb), 0, 'claim niveau 0 : aucune écriture')

    sb.verdicts[1] = { xp = 500, premium = 0 }
    sb.verdicts[2] = {}
    reclamer(sb, 1, 31, 'free')
    envoi = reponse(sb, 1)
    T.check(envoi ~= nil and envoi.args[1] == 'error', 'claim niveau 31 : réponse error')
    T.equal(ecritures(sb) + #sb.transactions, 0, 'claim niveau 31 : aucune écriture')
end)
cas('claim sans identifiant : réponse error, aucune requête (B6)', function()
    local sb = serveur()
    reclamer(sb, 5, 1, 'free')
    T.equal(#sb.requetes, 0, 'claim sans identifiant : aucune requête')
    local envoi = reponse(sb, 5)
    T.check(envoi ~= nil and envoi.args[1] == 'error', 'claim sans identifiant : réponse error')
    if envoi then T.equal(envoi.args[2].message, 'Récompense indisponible.', 'claim sans identifiant : message') end
    T.check(journauxPropres(sb), 'claim sans identifiant : journal sans identifiant')
end)

cas('claim sans saison (horloge invalide) : réponse error, aucune requête (B6)', function()
    local sb = serveur()
    sb.env.os = setmetatable({ time = function() return 0 end }, { __index = os })
    reclamer(sb, 1, 1, 'free')
    T.equal(#sb.requetes, 0, 'claim sans saison : aucune requête')
    local envoi = reponse(sb, 1)
    T.check(envoi ~= nil and envoi.args[1] == 'error', 'claim sans saison : réponse error')
end)
cas('achat sans identifiant : réponse error, aucune requête ni débit (B6)', function()
    local sb = serveur()
    acheterPremium(sb, 5)
    T.equal(#sb.requetes, 0, 'achat sans identifiant : aucune requête')
    T.equal(#sb.transactions, 0, 'achat sans identifiant : aucun débit')
    local envoi = reponse(sb, 5)
    T.check(envoi ~= nil and envoi.args[1] == 'error', 'achat sans identifiant : réponse error')
    if envoi then T.equal(envoi.args[2].message, 'Achat indisponible.', 'achat sans identifiant : message') end
    T.check(journauxPropres(sb), 'achat sans identifiant : journal sans identifiant')
end)

cas('achat sans saison (horloge invalide) : réponse error, aucune requête (B6)', function()
    local sb = serveur()
    sb.env.os = setmetatable({ time = function() return 0 end }, { __index = os })
    acheterPremium(sb, 1)
    T.equal(#sb.requetes, 0, 'achat sans saison : aucune requête')
    local envoi = reponse(sb, 1)
    T.check(envoi ~= nil and envoi.args[1] == 'error', 'achat sans saison : réponse error')
end)
-- Nombre de réponses gf_pass:hub de genre `genre` envoyées à `src`.
local function nombreReponses(sb, src, genre)
    local n = 0
    for _, envoi in ipairs(sb.sent) do
        if envoi.nom == 'gf_pass:hub' and envoi.cible == src and envoi.args[1] == genre then
            n = n + 1
        end
    end
    return n
end
cas('D6a pass sans saison (horloge invalide) : réponse error, aucune requête', function()
    local sb = serveur()
    sb.env.os = setmetatable({ time = function() return 0 end }, { __index = os })
    demanderPass(sb, 1)
    T.equal(#sb.requetes, 0, 'pass sans saison : aucune requête')
    local envoi = reponseDe(sb, 1, 'error')
    T.check(envoi ~= nil, 'pass sans saison : réponse error')
    if envoi then T.equal(envoi.args[2].message, 'Pass indisponible.', 'pass sans saison : message') end
end)

cas('D6b pass : lecture de la progression en panne → réponse error, aucune lecture suivante', function()
    local sb = serveur()
    sb.verdicts[1] = 'LEVE'
    demanderPass(sb, 1)
    T.equal(#sb.requetes, 1, 'pass panne progression : aucune lecture des remises')
    T.equal(nombreReponses(sb, 1, 'pass'), 0, 'pass panne progression : aucune fiche à 0 XP')
    local envoi = reponseDe(sb, 1, 'error')
    T.check(envoi ~= nil, 'pass panne progression : réponse error')
    if envoi then T.equal(envoi.args[2].message, 'Pass indisponible.', 'pass panne progression : message') end
    T.equal(ecritures(sb), 0, 'pass panne progression : aucune écriture')
    T.check(journauxPropres(sb), 'pass panne progression : journal sans identifiant')
end)

cas('D6b pass : lecture des remises en panne → réponse error, pas de fiche partielle', function()
    local sb = serveur()
    sb.verdicts[1] = { xp = 95, premium = 0 }
    sb.verdicts[2] = 'LEVE'
    demanderPass(sb, 1)
    T.equal(#sb.requetes, 2, 'pass panne remises : deux lectures, aucune écriture')
    T.equal(nombreReponses(sb, 1, 'pass'), 0, 'pass panne remises : aucune fiche sans les remises')
    T.check(reponseDe(sb, 1, 'error') ~= nil, 'pass panne remises : réponse error')
    T.equal(ecritures(sb), 0, 'pass panne remises : aucune écriture')
end)

cas('consultation périmée après chaque lecture, garde et expiration', function()
    for _, step in ipairs({ 0, 1 }) do
        local sb = serveur()
        sb.differer()
        sb.verdicts[1] = { xp = 991, premium = 1 }
        sb.verdicts[2] = {}
        demanderPass(sb, 1)
        sb.livrer(step)
        sb.identites[1] = 'fivem:200'
        sb.livrer()
        T.equal(#sb.sent, 0, 'aucune fiche à la visite suivante')
        T.equal(#sb.requetes, step + 1, 'pas de lecture après réattribution')
        local muet = serveur()
        muet.verdicts[1] = step == 0 and 'MUET' or { xp = 0, premium = 0 }
        muet.verdicts[2] = 'MUET'
        demanderPass(muet, 1)
        muet:advance(10001)
        T.equal(nombreReponses(muet, 1, 'error'), 1, 'lecture muette signalée')
    end
end)

cas('la dernière consultation du pass a priorité sur une ancienne lecture', function()
    local sb = serveur()
    sb.differer()
    sb.verdicts[1] = { xp = 0, premium = 0 }
    sb.verdicts[2] = {}
    demanderPass(sb, 1)
    sb.livrer(1)
    sb.verdicts[1] = { xp = 5000, premium = 1 }
    sb.verdicts[2] = { { level = 1, track = 'free' } }
    demanderPass(sb, 1)
    sb.livrer(2, 2)
    sb.livrer()
    T.equal(nombreReponses(sb, 1, 'pass'), 1, 'une seule fiche')
    T.equal(reponse(sb, 1).args[2].xp, 5000, 'progression actuelle')
    T.check(reponse(sb, 1).args[2].rewards[1].pris, 'récompense déjà prise')
end)

cas('aucune XP en partie de test', function()
    local sb = serveur()
    for _, mode in ipairs({ 'redzone', 'attack', 'domination' }) do
        depuis(sb, 0, 'gf:modeKill', { mode = mode, killer = participant(1), victim = participant(2), forced = true })
        depuis(sb, 0, 'gf:matchEnded', { mode = mode, forced = true, participants = { participant(1), participant(2) } })
    end
    T.equal(#sb.requetes, 0, 'partie forcée hors progression')
end)

-- Les opérations réservées dans la transaction n'ont plus de DELETE de
-- compensation. On vérifie l'état effectivement validé, pour chaque palier,
-- ainsi que l'ordre de la réservation, du paiement et de la remise.
local modele = require('reglements')

local function operation(s, achat)
    if achat then s:envoyer('gf_pass:buyPremium')
    else s:envoyer('gf_pass:claim', 1, 'free') end
end

local function aucunGain(s, avant, motif)
    T.deepEqual(s.etat, avant, motif .. ' : aucun effet durable')
    T.equal(#s.casier, 0, motif .. ' : aucune remise anticipée')
    T.equal(#s.messages, 0, motif .. ' : aucun avis de gain')
    T.check(s:dernier('error') ~= nil, motif .. ' : réponse error')
    T.check(not s:dernier('premium') and not s:dernier('claim'), motif .. ' : aucune fausse confirmation')
    T.check(journauxPropres({ prints = s.journaux }), motif .. ' : journal sans identifiant')
end

cas('tous les paliers, deux pistes, réservation unique, crédit ou remise et double clic', function()
    local catalogue = modele.serveur().sb.env.Config.Pass.Rewards
    T.equal(#catalogue, 58, 'nombre de récompenses')
    for _, r in ipairs(catalogue) do
        local s = modele.serveur()
        local etat = s.etat
        etat.premium = r.piste == 'premium' and 1 or 0
        if r.kind == 'arme' then s.coloris[r.id] = { 'tinte' }
        elseif r.kind == 'vehicule' then s.autos = { { model = r.id } } end
        local function clic() s:envoyer('gf_pass:claim', r.niveau, r.piste) end
        clic()
        local charge, numero = s:dernier('claim')
        T.check(numero ~= nil and charge and charge.ok, 'remise ' .. r.label)
        T.deepEqual(charge, { ok = true, season = saisonDe(s.sb).id, level = r.niveau, track = r.piste, kind = r.kind, label = r.label },
            'réponse au palier ' .. r.niveau)
        local pos, params = s:chercher('INSERT IGNORE INTO gf_pass_grants')
        T.deepEqual(params, { modele.A, saisonDe(s.sb).id, r.niveau, r.piste, r.id }, 'réservation exacte')
        local fragment = r.kind == 'trefles' and 'INSERT INTO gf_trefles'
            or (r.kind == 'arme' and 'INSERT IGNORE INTO gf_player_weapons' or 'INSERT IGNORE INTO gf_player_vehicles')
        local apres, p = s:chercher(fragment)
        T.check(apres and pos and pos < apres, 'réservation avant remise')
        if r.kind == 'trefles' then
            T.deepEqual(p, { modele.A, r.qty, r.qty }, 'crédit affecté au titulaire')
            T.equal(s.etat.trefles, 10000 + r.qty, 'crédit exact')
        else
            T.deepEqual(p, { modele.A, r.id, 'pass' }, 'origine de la remise')
            if r.kind == 'arme' then
                T.deepEqual(s.casier, { { modele.A, 71, { r.id, 'tinte' } } }, 'casier et coloris après validation')
            else
                T.equal(s.etat.auto[r.id], 'pass', 'véhicule en garage')
            end
        end
        clic()
        T.equal(s.transactions, 1, 'anti-spam')
        s:envoyer('gf_stats:confirmerRecu', numero)
        s.sb:advance(401)
        local avant = modele.copie(s.etat)
        clic()
        T.equal(s.transactions, 2, 'nouvel essai accepté au délai')
        T.check(s:dernier('error') ~= nil, 'déjà réclamée')
        T.deepEqual(s.etat, avant, 'aucune remise en double')
        T.check(journauxPropres({ prints = s.journaux }), 'refus sans identifiant')
    end
end)

cas('palier non atteint, premium verrouillé, arme et véhicule inconnus ou déjà acquis', function()
    for _, r in ipairs({
        { 1, 'free', 'niveau' }, { 1, 'premium', 'premium' }, { 4, 'free', 'arme' },
        { 20, 'free', 'vehicule' }, { 4, 'free', 'arrêt' },
    }) do
        local s = modele.serveur()
        if r[3] == 'niveau' then s.etat.niveau = 0 end
        if r[3] == 'arme' then s.coloris = {} end
        if r[3] == 'vehicule' then s.autos = {} end
        if r[3] == 'arrêt' then s.indisponible = 'gf_inventory' end
        local avant = modele.copie(s.etat)
        s:envoyer('gf_pass:claim', r[1], r[2])
        aucunGain(s, avant, r[3])
    end
    for _, n in ipairs({ 4, 20 }) do
        local s = modele.serveur()
        s.etat.armes.scarh, s.etat.auto.keyhawk = 'don', 'don'
        s:envoyer('gf_pass:claim', n, 'free')
        T.check(s:dernier('claim').ok, 'déjà possédé vaut remise')
        T.check(s.journaux[1]:find('déjà possédée') ~= nil, 'doublon journalisé')
        T.equal(#s.etat.gains, 1, 'réservation conservée')
        T.equal(s.etat.armes.scarh, 'don', 'origine arme conservée')
        T.equal(s.etat.auto.keyhawk, 'don', 'origine véhicule conservée')
        T.check(journauxPropres({ prints = s.journaux }), 'journal propre')
    end
end)

cas('achat avec et sans progression, solde insuffisant et piste déjà achetée', function()
    for _, statut in ipairs({ 'vide', 'existant', 'deja', 'fonds' }) do
        local s = modele.serveur()
        if statut == 'vide' then s.etat.niveau = nil end
        if statut == 'deja' then s.etat.premium = 1 end
        if statut == 'fonds' then s.etat.trefles = 4999 end
        local avant = modele.copie(s.etat)
        operation(s, true)
        if statut == 'deja' or statut == 'fonds' then
            aucunGain(s, avant, statut)
            if statut == 'deja' then
                T.check(not s:chercher('balance -'), 'aucun débit si piste déjà acquise')
                T.equal(s:dernier('error').message, 'Piste premium déjà acquise.', 'motif déjà acquis')
            else
                T.equal(s:dernier('error').message, 'Pas assez de trèfles.', 'motif solde')
            end
        else
            local pos, params = s:chercher('UPDATE gf_pass_progress SET premium = 1')
            local paiement, debit = s:chercher('balance -')
            T.check(s:chercher('INSERT IGNORE INTO gf_pass_progress') < pos and pos < paiement,
                'création, réservation puis débit')
            T.deepEqual(params, { modele.A, saisonDe(s.sb).id }, 'saison courante')
            T.deepEqual(debit, { 5000, 5000, modele.A, 5000 }, 'débit conditionnel')
            T.equal(s.etat.niveau, avant.niveau or 0, 'progression conservée')
            T.equal(s.etat.trefles, 5000, 'prix du premium')
            T.equal(s.etat.premium, 1, 'réservation confirmée')
            T.check(s:dernier('premium').ok, 'confirmation premium')
            T.equal(s:dernier('premium').season, saisonDe(s.sb).id, 'saison de la piste achetée')
        end
    end
end)

cas('écriture sans effet, délai, annulation et libération du verrou', function()
    for _, achat in ipairs({ false, true }) do
        for _, periode in ipairs({ 'réservation', 'solde', 'délai', 'lancement', 'saison', 'annulation' }) do
            local s = modele.serveur()
            local avant = modele.copie(s.etat)
            if periode == 'lancement' then s.debut = function() error('lanceur en panne') end
            elseif periode == 'délai' then
                s.apres = function() s.sb:advance(10001) end
            elseif periode == 'saison' then
                local fin = saisonDe(s.sb).fin
                s.apres = function() s.sb.env.os = setmetatable({ time = function() return fin end }, { __index = os }) end
            else
                if periode == 'réservation' then
                    s.zero = achat and 'SET premium = 1' or 'INSERT IGNORE INTO gf_pass_grants'
                else
                    s.zero = achat and 'balance -' or 'INSERT INTO gf_trefles'
                end
                if periode == 'annulation' then
                    s.annuler = function()
                        s.sb:advance(500)
                        operation(s, not achat)
                        error('réponse au rollback perdue')
                    end
                end
            end
            operation(s, achat)
            aucunGain(s, avant, periode)
            T.equal(s.transactions, 1, 'aucun second achat ni claim pendant le retour arrière')
            T.equal(nombreReponses(s.sb, 7, 'error'), 1, 'une seule réponse')
            if periode == 'réservation' then
                T.check(not s:chercher('gf_trefles'), 'aucune remise si réservation refusée')
            end
            s.annuler, s.zero, s.debut, s.apres, s.sb.env.os = nil, nil, nil, nil, os
            s.sb:advance(500)
            operation(s, achat)
            T.equal(s.validations, 1, 'le refus libère la demande suivante')
        end
    end
end)

cas('règlement en vol, jeton périmé et réponse de commit perdue', function()
    for _, achat in ipairs({ true, false }) do
        local s = modele.serveur()
        s.apres = function()
            if #s.historique == 4 then
                s.sb:advance(500)
                operation(s, achat)
                operation(s, not achat)
            end
        end
        operation(s, achat)
        T.equal(s.transactions, 1, 'le traitement garde le verrou des deux actions')
        T.equal(s.validations, 1, 'une validation en vol')
        local perdu = modele.serveur()
        perdu.commit = function() error('réponse au commit perdue') end
        operation(perdu, achat)
        T.equal(nombreReponses(perdu.sb, 7, 'error'), 1, 'résultat inconnu signalé')
        local avant = modele.copie(perdu.etat)
        perdu.commit = nil
        perdu.sb:advance(500)
        operation(perdu, achat)
        T.equal(nombreReponses(perdu.sb, 7, achat and 'premium' or 'claim'), 1, 'reçu retrouvé')
        T.deepEqual(perdu.etat, avant, 'aucun second mouvement')
        local visite = modele.serveur()
        local premier = true
        visite.apres = function()
            if not premier then return end
            premier = false
            visite:envoyer('playerDropped')
            visite.visite = 'nouvelle'
            operation(visite, achat)
        end
        operation(visite, achat)
        T.equal(visite.transactions, 2, 'nouvelle visite autorisée immédiatement')
        T.equal(visite.annulations, 1, 'ancienne visite annulée')
        T.equal(visite.validations, 1, 'nouvelle visite servie')
        T.equal(nombreReponses(visite.sb, 7, achat and 'premium' or 'claim'), 1, 'une réponse à la nouvelle visite')
    end
end)

T.finish('pass_server_test')
