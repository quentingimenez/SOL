-- =============================================================================
--  gf_pass - SERVEUR : XP du pass de combat, consultation, réclamation des
--  récompenses et achat de la piste premium (ADR 0014, lot C).
--
--  Le vrai server.lua est exécuté dans le bac à sable tests/lua/lib/fivem.lua
--  après config.lua et regles.lua : oxmysql, gf_db, gf_stats et gf_inventory
--  sont des faux qui capturent requêtes, débits, crédits et remises. gf_core
--  n'est PAS fourni : le pass de combat n'envoie jamais de notification, toute
--  tentative ferait échouer le test.
--
--  Mode différé (lot B5) : sb.differer() retient les rappels d'oxmysql et de
--  gf_stats ; sb.livrer(n) les rend dans l'ordre d'arrivée (n au plus, tous
--  sinon). Sert à tester deux demandes en vol avant toute réponse de la base.
--  Les remises d'arme et de véhicule suivent le contrat réel de gf_inventory :
--  (true, 'granted' | 'already') ou (false, raison).
--
--  Chaque cas s'exécute sous cas() : une exception devient un échec nommé et la
--  suite continue.
--
--  Lancement (racine du dépôt) : lua5.4 tests/lua/pass_server_test.lua
-- =============================================================================

local RACINE = os.getenv('GF_ROOT') or '.'
package.path = RACINE .. '/tests/lua/lib/?.lua;' .. package.path

local F = require('fivem')
local T = require('assert')

local RESSOURCE = 'server-data/resources/[sol]/gf_pass/'

-- Joueur 5 : connecté (nom connu) mais sans identifiant.
local NOMS = { [1] = 'Alice', [2] = 'Bob', [3] = 'Carole', [4] = 'David', [5] = 'SansId' }

local function identifierFaux(src)
    if src == 5 or NOMS[src] == nil then return nil end
    return 'license:faux' .. tostring(src)
end

-- Bac à sable : verdicts SQL un par requête (false ou 'PANNE' = panne, nombre
-- = lignes touchées pour une écriture), débits, crédits et remises pilotés,
-- réponses réseau dans sb.sent, journaux dans sb.prints. sb.avant.* note le
-- nombre de requêtes déjà émises au moment de chaque débit, crédit ou remise :
-- l'ordre « réservation puis effet » est ainsi vérifiable.
-- Verdicts supplémentaires (lot de correction) : 'LEVE' = le lanceur ou l'export
-- lève à l'appel ; 'MUET' = le rappel n'arrive jamais ; 'RAPPELLE_PUIS_LEVE' =
-- l'export rappelle puis lève. sb.identites[src] remplace l'identifiant du
-- numéro src (false = aucun identifiant) : réattribution d'un numéro.
local function serveur()
    local requetes, verdicts = {}, {}
    local debits, verdictsDebit = {}, {}
    local gains, verdictsGain = {}, {}
    local armes, statutsArmes = {}, {}
    local garages, statutsVoitures = {}, {}
    local prints = {}
    local identites = {}
    local avant = { gain = {}, debit = {}, arme = {}, voiture = {} }

    -- Mode différé : les rappels attendent sb.livrer().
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
            GetPlayerName = function(id) return NOMS[id] end,
            print = function(...)
                local parties = {}
                for i = 1, select('#', ...) do parties[i] = tostring((select(i, ...))) end
                prints[#prints + 1] = table.concat(parties, ' ')
            end,
        },
        exports = {
            oxmysql = oxmysql,
            gf_db = { Pret = function() return true end },
            gf_stats = {
                IdentifierOf = function(_, src)
                    local force = identites[src]
                    if force ~= nil then return force or nil end
                    return identifierFaux(src)
                end,
                DepenserTrefles = function(_, cible, montant, raison, suite)
                    debits[#debits + 1] = { cible = cible, montant = montant, raison = raison }
                    avant.debit[#avant.debit + 1] = #requetes
                    local verdict = table.remove(verdictsDebit, 1)
                    if verdict == nil then error('débit de trèfles imprévu') end
                    if verdict == 'LEVE' then error('export DepenserTrefles en erreur') end
                    if verdict == 'MUET' then return end
                    if verdict == 'RAPPELLE_PUIS_LEVE' then
                        suite(true, 0)
                        error('export DepenserTrefles en erreur après rappel')
                    end
                    rappeler(function()
                        if verdict == false then return suite(false, nil) end
                        suite(true, 0)
                    end)
                end,
                GagnerTrefles = function(_, cible, montant, raison, suite)
                    gains[#gains + 1] = { cible = cible, montant = montant, raison = raison }
                    avant.gain[#avant.gain + 1] = #requetes
                    local verdict = table.remove(verdictsGain, 1)
                    if verdict == nil then error('gain de trèfles imprévu') end
                    if verdict == 'LEVE' then error('export GagnerTrefles en erreur') end
                    if verdict == 'MUET' then return end
                    if verdict == 'RAPPELLE_PUIS_LEVE' then
                        suite(true)
                        error('export GagnerTrefles en erreur après rappel')
                    end
                    rappeler(function() suite(verdict) end)
                end,
            },
            gf_inventory = {
                -- Contrat réel : deux valeurs, (true, 'granted'|'already') ou (false, raison).
                GiveWeaponToLocker = function(_, src, id, contexte)
                    armes[#armes + 1] = { src = src, id = id, contexte = contexte }
                    avant.arme[#avant.arme + 1] = #requetes
                    local statut = table.remove(statutsArmes, 1)
                    if statut == nil then error("remise d'arme imprévue") end
                    return statut == 'granted' or statut == 'already', statut
                end,
                GiveVehicleToLocker = function(_, src, id, contexte)
                    garages[#garages + 1] = { src = src, id = id, contexte = contexte }
                    avant.voiture[#avant.voiture + 1] = #requetes
                    local statut = table.remove(statutsVoitures, 1)
                    if statut == nil then error('remise de véhicule imprévue') end
                    return statut == 'granted' or statut == 'already', statut
                end,
            },
        },
    })
    sb:load(RESSOURCE .. 'config.lua')
    sb:load(RESSOURCE .. 'regles.lua')
    sb:load(RESSOURCE .. 'server.lua')

    sb.requetes, sb.verdicts = requetes, verdicts
    sb.debits, sb.verdictsDebit = debits, verdictsDebit
    sb.gains, sb.verdictsGain = gains, verdictsGain
    sb.armes, sb.statutsArmes = armes, statutsArmes
    sb.garages, sb.statutsVoitures = garages, statutsVoitures
    sb.prints = prints
    sb.identites = identites
    sb.avant = avant
    function sb.differer() differe = true end
    function sb.livrer(n)
        local faits = 0
        while #attente > 0 and (n == nil or faits < n) do
            local rappel = table.remove(attente, 1)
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

-- Aucun journal ne doit contenir d'identifiant license.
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

-- Écritures visant gf_pass_grants (réservations et annulations).
local function ecrituresGrants(sb)
    local n = 0
    for _, q in ipairs(sb.requetes) do
        if q.sql:find('gf_pass_grants', 1, true) and not q.sql:match('^%s*SELECT') then n = n + 1 end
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
    depuis(sb, 0, 'gf:modeKill', { mode = 'attack', victim = 3, killer = 2 })
    T.equal(#sb.requetes, 1, 'modeKill attack : une requête')
    contientSQL(sb, 1, 'INSERT INTO gf_pass_progress', 'modeKill : upsert progression')
    contientSQL(sb, 1, 'ON DUPLICATE KEY UPDATE xp = xp + VALUES(xp)', "modeKill : cumul d'XP")
    T.deepEqual(sb.requetes[1].params, { 'license:faux2', saison.id, 10 }, 'modeKill : identifier, saison, gain 10')
    T.equal(#sb.prints, 0, 'modeKill : aucun journal')

    -- Mode hors pass : rien à écrire.
    depuis(sb, 0, 'gf:modeKill', { mode = 'gungame', victim = 1, killer = 2 })
    T.equal(#sb.requetes, 1, 'modeKill gungame : aucune requête')

    -- Élimination en mode redzone : un upsert aussi.
    sb.verdicts[1] = true
    depuis(sb, 0, 'gf:modeKill', { mode = 'redzone', victim = 2, killer = 1 })
    T.equal(#sb.requetes, 2, 'modeKill redzone : une requête')
    T.deepEqual(sb.requetes[2].params, { 'license:faux1', saison.id, 10 }, 'modeKill redzone : params')
end)

cas('modeKill : killer invalide ou données corrompues, aucune écriture ni journal', function()
    local sb = serveur()
    depuis(sb, 0, 'gf:modeKill', { mode = 'attack', victim = 3, killer = false })
    depuis(sb, 0, 'gf:modeKill', { mode = 'attack', victim = 3 })
    depuis(sb, 0, 'gf:modeKill', { mode = 'attack', victim = 3, killer = '2' })
    depuis(sb, 0, 'gf:modeKill', nil)
    T.equal(#sb.requetes, 0, 'modeKill killer invalide : aucune requête')
    T.equal(#sb.prints, 0, 'modeKill killer invalide : aucun journal')
end)

-- =============================================================================
--  2. Gains d'XP : gf:matchEnded (victoire 100, partie jouée 25)
-- =============================================================================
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
            { src = 1, won = true },
            { src = 2, won = false },
            { src = 3 },
        },
    })
    T.equal(#sb.requetes, 3, 'matchEnded : une requête par participant')
    T.deepEqual(sb.requetes[1].params, { 'license:faux1', saison.id, 100 }, 'matchEnded : victoire 100')
    T.deepEqual(sb.requetes[2].params, { 'license:faux2', saison.id, 25 }, 'matchEnded : défaite 25')
    T.deepEqual(sb.requetes[3].params, { 'license:faux3', saison.id, 25 }, 'matchEnded : sans résultat 25')
    for i = 1, 3 do contientSQL(sb, i, 'gf_pass_progress', 'matchEnded : upsert') end

    -- Match solo : rien à écrire.
    depuis(sb, 0, 'gf:matchEnded', { mode = 'attack', participants = { { src = 1, won = true } } })
    T.equal(#sb.requetes, 3, 'matchEnded solo : aucune requête')

    -- Mode hors pass : rien à écrire, même avec des participants.
    depuis(sb, 0, 'gf:matchEnded', { mode = 'gungame', participants = { { src = 1 }, { src = 2 } } })
    T.equal(#sb.requetes, 3, 'matchEnded gungame : aucune requête')

    -- Entrées corrompues ou joueur sans identifiant : sautées sans journal,
    -- l'ordre des participants valides est conservé.
    sb.verdicts[1] = true
    depuis(sb, 0, 'gf:matchEnded', {
        mode = 'attack',
        participants = { 'corrompu', { src = 'abc' }, { src = 5 }, { src = 2, won = nil } },
    })
    T.equal(#sb.requetes, 4, 'matchEnded : seuls les participants valides sont écrits')
    T.deepEqual(sb.requetes[4].params, { 'license:faux2', saison.id, 25 }, 'matchEnded : ordre des valides conservé')
    T.check(journauxPropres(sb), 'matchEnded : aucun identifiant license dans les journaux')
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
    T.deepEqual(sb.requetes[1].params, { 'license:faux1', saison.id }, 'pass : params progression')
    T.deepEqual(sb.requetes[2].params, { 'license:faux1', saison.id }, 'pass : params grants')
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

-- =============================================================================
--  4. gf_pass:claim : validations, réservation, remise, annulation, verrou
--  Ordre serveur : lecture de la progression, lecture des remises, réservation
--  (INSERT IGNORE, affectedRows 1 = réservée, 0 = déjà prise), puis remise,
--  puis réponse. Une remise échouée supprime la réservation.
-- =============================================================================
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

cas('claim : niveaux hors pass (0 et 31) lus mais jamais remis', function()
    local sb = serveur()
    sb.verdicts[1] = { xp = 500, premium = 0 }
    sb.verdicts[2] = {}
    reclamer(sb, 1, 0, 'free')
    local envoi = reponse(sb, 1)
    T.check(envoi ~= nil and envoi.args[1] == 'error', 'claim niveau 0 : réponse error')
    T.equal(#sb.requetes, 2, 'claim niveau 0 : progression et grants lus')
    T.equal(ecritures(sb), 0, 'claim niveau 0 : aucune écriture')

    sb.verdicts[1] = { xp = 500, premium = 0 }
    sb.verdicts[2] = {}
    reclamer(sb, 1, 31, 'free')
    envoi = reponse(sb, 1)
    T.check(envoi ~= nil and envoi.args[1] == 'error', 'claim niveau 31 : réponse error')
    T.equal(ecritures(sb), 0, 'claim niveau 31 : aucune écriture')
end)

cas('claim : palier non atteint, refus journalisé sans identifiant', function()
    local sb = serveur()
    sb.verdicts[1] = { xp = 10, premium = 0 }
    sb.verdicts[2] = {}
    reclamer(sb, 1, 1, 'free')
    local envoi = reponse(sb, 1)
    T.check(envoi ~= nil and envoi.args[1] == 'error', 'claim palier non atteint : réponse error')
    if envoi then T.equal(envoi.args[2].message, 'Récompense indisponible.', 'claim palier non atteint : message') end
    T.equal(ecritures(sb), 0, 'claim palier non atteint : aucune écriture')
    T.check(sb.prints[#sb.prints]:find('palier non atteint', 1, true) ~= nil, 'claim palier non atteint : motif du journal')
    T.check(journauxPropres(sb), 'claim palier non atteint : journal sans identifiant')
end)

cas('claim : déjà prise et piste verrouillée, aucune écriture ni remise', function()
    local sb = serveur()
    sb.verdicts[1] = { xp = 95, premium = 0 }
    sb.verdicts[2] = { { level = 1, track = 'free' } }
    reclamer(sb, 1, 1, 'free')
    local envoi = reponse(sb, 1)
    T.check(envoi ~= nil and envoi.args[1] == 'error', 'claim déjà prise : réponse error')
    T.equal(ecritures(sb), 0, 'claim déjà prise : aucune écriture')

    sb.verdicts[1] = { xp = 95, premium = 0 }
    sb.verdicts[2] = { { level = 1, track = 'free' } }
    reclamer(sb, 1, 1, 'premium')
    envoi = reponse(sb, 1)
    T.check(envoi ~= nil and envoi.args[1] == 'error', 'claim piste verrouillée : réponse error')
    T.equal(ecritures(sb), 0, 'claim piste verrouillée : aucune écriture')
    T.equal(#sb.armes + #sb.garages + #sb.gains, 0, 'claim piste verrouillée : aucune remise')
end)

cas('claim trèfles : réservation puis crédit (100), réponse claim', function()
    local sb = serveur()
    local saison = saisonDe(sb)
    sb.verdicts[1] = { xp = 95, premium = 0 }
    sb.verdicts[2] = {}
    sb.verdicts[3] = 1
    sb.verdictsGain[1] = true
    reclamer(sb, 1, 1, 'free')

    T.equal(#sb.gains, 1, 'claim trefles : un crédit de trèfles')
    T.deepEqual(sb.gains[1], { cible = 1, montant = 100, raison = 'pass de combat' }, 'claim trefles : crédit exact')
    T.equal(#sb.requetes, 3, 'claim trefles : deux lectures puis une réservation')
    T.equal(sb.requetes[3].methode, 'update', 'claim trefles : réservation par update (affectedRows)')
    contientSQL(sb, 3, 'INSERT IGNORE INTO gf_pass_grants', 'claim trefles : réservation idempotente')
    T.deepEqual(sb.requetes[3].params, { 'license:faux1', saison.id, 1, 'free', 'trefles' },
        'claim trefles : params exacts de la réservation')
    T.deepEqual(sb.avant.gain, { 3 }, 'claim trefles : réservation AVANT le crédit')

    local envoi = reponse(sb, 1)
    T.check(envoi ~= nil and envoi.args[1] == 'claim', "claim trefles : réponse 'claim'")
    if envoi then
        T.deepEqual(envoi.args[2], { ok = true, level = 1, track = 'free', kind = 'trefles', label = '100 trèfles' },
            'claim trefles : charge exacte')
    end
    T.equal(#sb.prints, 0, 'claim trefles : aucun journal au succès')
end)

cas('claim trèfles : crédit refusé, réservation annulée (DELETE), réponse error', function()
    local sb = serveur()
    sb.verdicts[1] = { xp = 95, premium = 0 }
    sb.verdicts[2] = {}
    sb.verdicts[3] = 1
    sb.verdicts[4] = 1
    sb.verdictsGain[1] = false
    reclamer(sb, 1, 1, 'free')
    local envoi = reponse(sb, 1)
    T.check(envoi ~= nil and envoi.args[1] == 'error', 'claim gain refusé : réponse error')
    if envoi then T.equal(envoi.args[2].message, 'Remise impossible.', 'claim gain refusé : message') end
    T.equal(#sb.requetes, 4, 'claim gain refusé : annulation après la réservation')
    T.equal(sb.requetes[4].methode, 'execute', 'claim gain refusé : annulation par execute')
    contientSQL(sb, 4, 'DELETE FROM gf_pass_grants', 'claim gain refusé : réservation supprimée')
    T.check(reponseDe(sb, 1, 'claim') == nil, 'claim gain refusé : aucune réponse claim')
end)

cas('claim arme : granted (true, granted) remis au casier après réservation', function()
    -- Palier 4 free (seuil cumulé 440) avec 500 XP : arme SCAR-H.
    local sb = serveur()
    local saison = saisonDe(sb)
    sb.verdicts[1] = { xp = 500, premium = 0 }
    sb.verdicts[2] = {}
    sb.verdicts[3] = 1
    sb.statutsArmes[1] = 'granted'
    reclamer(sb, 1, 4, 'free')
    T.deepEqual(sb.armes, { { src = 1, id = 'scarh', contexte = 'pass' } }, 'claim arme : remise au casier')
    T.deepEqual(sb.avant.arme, { 3 }, 'claim arme : réservation AVANT la remise')
    T.deepEqual(sb.requetes[3].params, { 'license:faux1', saison.id, 4, 'free', 'scarh' }, 'claim arme : params de la réservation')
    T.equal(#sb.requetes, 3, 'claim arme : aucune annulation')
    local envoi = reponse(sb, 1)
    T.check(envoi ~= nil and envoi.args[1] == 'claim', 'claim arme : réponse claim')
    if envoi then
        T.deepEqual(envoi.args[2], { ok = true, level = 4, track = 'free', kind = 'arme', label = 'SCAR-H' },
            'claim arme : charge exacte')
    end
end)

cas('claim arme : already (true, already) compte comme remise, journal dédié sans identifiant', function()
    local sb = serveur()
    sb.verdicts[1] = { xp = 500, premium = 0 }
    sb.verdicts[2] = {}
    sb.verdicts[3] = 1
    sb.statutsArmes[1] = 'already'
    reclamer(sb, 1, 4, 'free')
    T.equal(ecrituresGrants(sb), 1, 'claim arme déjà possédée : réservation conservée')
    T.check(reponseDe(sb, 1, 'claim') ~= nil, 'claim arme déjà possédée : réponse claim')
    T.check(sb.prints[#sb.prints]:find('récompense déjà possédée', 1, true) ~= nil, 'claim arme déjà possédée : journal dédié')
    T.check(sb.prints[#sb.prints]:find('SCAR-H', 1, true) ~= nil, 'claim arme déjà possédée : journal nomme la récompense')
    T.check(journauxPropres(sb), 'claim arme déjà possédée : journal sans identifiant')
end)

cas('claim arme : refus de gf_inventory (false, unknown), réservation annulée', function()
    local sb = serveur()
    sb.verdicts[1] = { xp = 500, premium = 0 }
    sb.verdicts[2] = {}
    sb.verdicts[3] = 1
    sb.verdicts[4] = 1
    sb.statutsArmes[1] = 'unknown'
    reclamer(sb, 1, 4, 'free')
    local envoi = reponse(sb, 1)
    T.check(envoi ~= nil and envoi.args[1] == 'error', 'claim arme refusée : réponse error')
    T.equal(#sb.requetes, 4, 'claim arme refusée : annulation après la réservation')
    contientSQL(sb, 4, 'DELETE FROM gf_pass_grants', 'claim arme refusée : réservation supprimée')
    T.check(reponseDe(sb, 1, 'claim') == nil, 'claim arme refusée : aucune réponse claim')
end)

cas('claim véhicule : granted remis au garage après réservation', function()
    -- Palier 20 free (seuil cumulé 5400) avec 5400 XP : véhicule keyhawk.
    local sb = serveur()
    local saison = saisonDe(sb)
    sb.verdicts[1] = { xp = 5400, premium = 0 }
    sb.verdicts[2] = {}
    sb.verdicts[3] = 1
    sb.statutsVoitures[1] = 'granted'
    reclamer(sb, 1, 20, 'free')
    T.deepEqual(sb.garages, { { src = 1, id = 'keyhawk', contexte = 'pass' } }, 'claim vehicule : remise au garage')
    T.deepEqual(sb.avant.voiture, { 3 }, 'claim vehicule : réservation AVANT la remise')
    T.deepEqual(sb.requetes[3].params, { 'license:faux1', saison.id, 20, 'free', 'keyhawk' }, 'claim vehicule : params de la réservation')
    local envoi = reponse(sb, 1)
    T.check(envoi ~= nil and envoi.args[1] == 'claim', 'claim vehicule : réponse claim')
    if envoi then
        T.deepEqual(envoi.args[2], { ok = true, level = 20, track = 'free', kind = 'vehicule', label = 'Jeep Trackhawk' },
            'claim vehicule : charge exacte')
    end
end)

cas('claim véhicule : refus de gf_inventory (false, unavailable), réservation annulée', function()
    local sb = serveur()
    sb.verdicts[1] = { xp = 5400, premium = 0 }
    sb.verdicts[2] = {}
    sb.verdicts[3] = 1
    sb.verdicts[4] = 1
    sb.statutsVoitures[1] = 'unavailable'
    reclamer(sb, 1, 20, 'free')
    local envoi = reponse(sb, 1)
    T.check(envoi ~= nil and envoi.args[1] == 'error', 'claim vehicule failed : réponse error')
    contientSQL(sb, 4, 'DELETE FROM gf_pass_grants', 'claim vehicule refusé : réservation supprimée')
end)

cas('claim premium : piste débloquée, 200 trèfles crédités', function()
    local sb = serveur()
    sb.verdicts[1] = { xp = 95, premium = 1 }
    sb.verdicts[2] = {}
    sb.verdicts[3] = 1
    sb.verdictsGain[1] = true
    reclamer(sb, 1, 1, 'premium')
    T.equal(sb.gains[1].montant, 200, 'claim premium : crédit de 200 trèfles')
    T.deepEqual(sb.requetes[3].params, { 'license:faux1', saisonDe(sb).id, 1, 'premium', 'trefles' }, 'claim premium : params de la réservation')
    T.check(reponseDe(sb, 1, 'claim') ~= nil, 'claim premium : réponse claim')
end)

cas('claim : réservation en panne, aucune remise, réponse error', function()
    -- Avant la correction, la remise passait avant l'enregistrement : une panne
    -- de base laissait le trèfle crédité et la réclamation répétable.
    local sb = serveur()
    sb.verdicts[1] = { xp = 95, premium = 0 }
    sb.verdicts[2] = {}
    sb.verdicts[3] = 'PANNE'
    sb.verdictsGain[1] = true
    reclamer(sb, 1, 1, 'free')
    T.equal(#sb.gains, 0, 'claim panne : aucun crédit de trèfles')
    local envoi = reponse(sb, 1)
    T.check(envoi ~= nil and envoi.args[1] == 'error', 'claim panne : réponse error')
    if envoi then T.equal(envoi.args[2].message, 'Récompense indisponible.', 'claim panne : message') end
    T.check(sb.prints[#sb.prints]:find('base indisponible', 1, true) ~= nil, 'claim panne : journal dédié')
    T.check(journauxPropres(sb), 'claim panne : journal sans identifiant')
end)

cas('claim : réservation déjà prise (0 ligne), aucune remise', function()
    local sb = serveur()
    sb.verdicts[1] = { xp = 95, premium = 0 }
    sb.verdicts[2] = {}
    sb.verdicts[3] = 0
    sb.verdictsGain[1] = true
    reclamer(sb, 1, 1, 'free')
    T.equal(#sb.gains, 0, 'claim déjà réservée : aucun crédit')
    local envoi = reponse(sb, 1)
    T.check(envoi ~= nil and envoi.args[1] == 'error', 'claim déjà réservée : réponse error')
    T.check(sb.prints[#sb.prints]:find('déjà réservée', 1, true) ~= nil, 'claim déjà réservée : journal dédié')
end)

cas('claim : deux clics en vol, une seule réservation et une seule remise', function()
    local sb = serveur()
    sb.verdicts[1] = { xp = 95, premium = 0 }
    sb.verdicts[2] = {}
    sb.verdicts[3] = 1
    sb.verdictsGain[1] = true
    sb.differer()
    reclamer(sb, 1, 1, 'free')
    reclamer(sb, 1, 1, 'free')
    T.equal(#sb.requetes, 1, 'deux clics : seule la première demande part en base')
    sb.livrer()
    T.equal(#sb.gains, 1, 'deux clics : une seule remise de trèfles')
    T.equal(ecrituresGrants(sb), 1, 'deux clics : une seule réservation')
end)

cas('claim : anti-spam 400 ms par joueur, deuxième clic refusé sans requête', function()
    local sb = serveur()
    sb.verdicts[1] = { xp = 10, premium = 0 }
    sb.verdicts[2] = {}
    reclamer(sb, 1, 1, 'free')
    local requetesAvant = #sb.requetes
    depuis(sb, 1, 'gf_pass:claim', 1, 'free')
    T.equal(#sb.requetes, requetesAvant, 'anti-spam claim : aucune requête en trop')
end)

cas('claim : un refus libère le verrou du joueur', function()
    -- Premier claim refusé (palier non atteint), second claim servi après.
    local sb = serveur()
    sb.verdicts[1] = { xp = 10, premium = 0 }
    sb.verdicts[2] = {}
    reclamer(sb, 1, 1, 'free')
    sb.verdicts[1] = { xp = 95, premium = 0 }
    sb.verdicts[2] = {}
    sb.verdicts[3] = 1
    sb.verdictsGain[1] = true
    reclamer(sb, 1, 1, 'free')
    T.equal(#sb.gains, 1, 'refus puis claim : le second est servi, verrou libéré')
    T.check(reponseDe(sb, 1, 'claim') ~= nil, 'refus puis claim : réponse claim')
end)

cas('claim : déconnexion en vol, jeton de verrou, le refus d\'un ancien claim ne libère pas le verrou d\'un nouveau', function()
    local sb = serveur()
    sb.verdicts[1] = { xp = 10, premium = 0 }   -- claim 1 : palier non atteint
    sb.verdicts[2] = { xp = 95, premium = 0 }   -- claim 2 : valide
    sb.verdicts[3] = {}                          -- grants claim 1
    sb.verdicts[4] = {}                          -- grants claim 2
    sb.verdicts[5] = 1                           -- réservation claim 2
    sb.verdictsGain[1] = true
    sb.differer()
    reclamer(sb, 1, 1, 'free')                   -- claim 1 en vol (requête 1)
    depuis(sb, 1, 'playerDropped')               -- déconnexion : verrou purgé
    reclamer(sb, 1, 1, 'free')                   -- reconnexion : claim 2 en vol (requête 2)
    T.equal(#sb.requetes, 2, 'déconnexion : la reconnexion peut réclamer')
    sb.livrer(1)                                 -- claim 1 : grants (requête 3)
    sb.livrer(1)                                 -- claim 2 : grants (requête 4)
    sb.livrer(1)                                 -- claim 1 : refusé, libère SON jeton seulement
    reclamer(sb, 1, 1, 'free')                   -- claim 3 : refusé, claim 2 tient le verrou
    T.equal(#sb.requetes, 4, 'jeton : le refus du claim 1 ne libère pas le verrou du claim 2')
    sb.livrer()                                  -- claim 2 : réservation puis crédit
    T.equal(#sb.gains, 1, 'jeton : le claim 2 est remis une fois')
    T.check(reponseDe(sb, 1, 'claim') ~= nil, 'jeton : réponse claim du claim 2')
end)

cas('claim sans identifiant : réponse error, aucune requête (B6)', function()
    local sb = serveur()
    reclamer(sb, 5, 1, 'free')
    T.equal(#sb.requetes, 0, 'claim sans identifiant : aucune requête')
    local envoi = reponse(sb, 5)
    T.check(envoi ~= nil and envoi.args[1] == 'error', 'claim sans identifiant : réponse error')
    if envoi then T.equal(envoi.args[2].message, 'Récompense indisponible.', 'claim sans identifiant : message') end
    T.check(journauxPropres(sb), 'claim sans identifiant : journal sans identifiant license')
end)

cas('claim sans saison (horloge invalide) : réponse error, aucune requête (B6)', function()
    local sb = serveur()
    sb.env.os = setmetatable({ time = function() return 0 end }, { __index = os })
    reclamer(sb, 1, 1, 'free')
    T.equal(#sb.requetes, 0, 'claim sans saison : aucune requête')
    local envoi = reponse(sb, 1)
    T.check(envoi ~= nil and envoi.args[1] == 'error', 'claim sans saison : réponse error')
end)

-- =============================================================================
--  5. gf_pass:buyPremium : réservation de la piste, débit, annulation, verrou
--  Ordre serveur : lecture, création de la ligne si absente (INSERT IGNORE),
--  réservation (UPDATE premium = 1 WHERE premium = 0), débit, réponse. Un débit
--  refusé remet premium à 0.
-- =============================================================================
cas('achat : piste déjà acquise, refus avant tout débit', function()
    local sb = serveur()
    sb.verdicts[1] = { xp = 95, premium = 1 }
    acheterPremium(sb, 1)
    local envoi = reponse(sb, 1)
    T.check(envoi ~= nil and envoi.args[1] == 'error', 'achat déjà acquis : réponse error')
    if envoi then T.equal(envoi.args[2].message, 'Piste premium déjà acquise.', 'achat déjà acquis : message') end
    T.equal(#sb.debits, 0, 'achat déjà acquis : aucun débit')
    T.equal(ecritures(sb), 0, 'achat déjà acquis : aucune écriture')
end)

cas('achat nominal : réservation de la piste, débit de 5 000, réponse premium', function()
    local sb = serveur()
    local saison = saisonDe(sb)
    sb.verdicts[1] = { xp = 95, premium = 0 }
    sb.verdicts[2] = 1
    sb.verdicts[3] = 1
    sb.verdictsDebit[1] = true
    acheterPremium(sb, 1)
    T.equal(#sb.debits, 1, 'achat : un débit')
    T.deepEqual(sb.debits[1], { cible = 1, montant = 5000, raison = 'pass premium' }, 'achat : débit exact')
    T.equal(#sb.requetes, 3, 'achat : lecture, création de la ligne, réservation')
    T.equal(sb.requetes[2].methode, 'update', 'achat : création par update (INSERT IGNORE)')
    contientSQL(sb, 2, 'INSERT IGNORE INTO gf_pass_progress', 'achat : création de la ligne')
    T.equal(sb.requetes[3].methode, 'update', 'achat : réservation par update (affectedRows)')
    contientSQL(sb, 3, 'SET premium = 1', 'achat : piste réservée à 1')
    contientSQL(sb, 3, 'premium = 0', 'achat : réservation seulement si non acquise')
    T.deepEqual(sb.requetes[3].params, { 'license:faux1', saison.id }, 'achat : params exacts')
    T.deepEqual(sb.avant.debit, { 3 }, 'achat : piste réservée AVANT le débit')
    local envoi = reponse(sb, 1)
    T.check(envoi ~= nil and envoi.args[1] == 'premium', "achat : réponse 'premium'")
    if envoi then T.equal(envoi.args[2].ok, true, 'achat : ok vrai') end
end)

cas('achat : solde insuffisant, piste remise à 0, réponse error', function()
    local sb = serveur()
    sb.verdicts[1] = { xp = 95, premium = 0 }
    sb.verdicts[2] = 1
    sb.verdicts[3] = 1
    sb.verdicts[4] = 1
    sb.verdictsDebit[1] = false
    acheterPremium(sb, 1)
    local envoi = reponse(sb, 1)
    T.check(envoi ~= nil and envoi.args[1] == 'error', 'achat solde insuffisant : réponse error')
    if envoi then T.equal(envoi.args[2].message, 'Pas assez de trèfles.', 'achat solde insuffisant : message') end
    T.equal(#sb.requetes, 4, 'achat solde insuffisant : retour arrière après la réservation')
    contientSQL(sb, 4, 'SET premium = 0', 'achat solde insuffisant : piste remise à 0')
end)

cas('achat : joueur sans ligne, la ligne est créée puis la piste réservée', function()
    local sb = serveur()
    sb.verdicts[1] = false
    sb.verdicts[2] = 1
    sb.verdicts[3] = 1
    sb.verdictsDebit[1] = true
    acheterPremium(sb, 1)
    local envoi = reponse(sb, 1)
    T.check(envoi ~= nil and envoi.args[1] == 'premium', 'joueur sans ligne : réponse premium')
    T.equal(#sb.requetes, 3, 'joueur sans ligne : création puis réservation')
end)

cas('achat : réservation déjà prise (0 ligne), aucun débit', function()
    local sb = serveur()
    sb.verdicts[1] = { xp = 95, premium = 0 }
    sb.verdicts[2] = 1
    sb.verdicts[3] = 0
    acheterPremium(sb, 1)
    T.equal(#sb.debits, 0, 'achat réservation refusée : aucun débit')
    local envoi = reponse(sb, 1)
    T.check(envoi ~= nil and envoi.args[1] == 'error', 'achat réservation refusée : réponse error')
    if envoi then T.equal(envoi.args[2].message, 'Piste premium déjà acquise.', 'achat réservation refusée : message') end
end)

cas('achat : réservation en panne, aucun débit, réponse error', function()
    local sb = serveur()
    sb.verdicts[1] = { xp = 95, premium = 0 }
    sb.verdicts[2] = 1
    sb.verdicts[3] = 'PANNE'
    acheterPremium(sb, 1)
    T.equal(#sb.debits, 0, 'achat panne : aucun débit')
    local envoi = reponse(sb, 1)
    T.check(envoi ~= nil and envoi.args[1] == 'error', 'achat panne : réponse error')
    if envoi then T.equal(envoi.args[2].message, 'Achat indisponible.', 'achat panne : message') end
end)

cas('achat : deux clics en vol, un seul débit de 5 000', function()
    local sb = serveur()
    sb.verdicts[1] = { xp = 95, premium = 0 }
    sb.verdicts[2] = { xp = 95, premium = 0 }
    sb.verdicts[3] = 1
    sb.verdicts[4] = 1
    sb.verdictsDebit[1] = true
    sb.verdictsDebit[2] = true
    sb.differer()
    acheterPremium(sb, 1)
    acheterPremium(sb, 1)
    sb.livrer()
    T.equal(#sb.debits, 1, 'deux achats en vol : un seul débit')
    T.equal(ecritures(sb), 2, 'deux achats en vol : une création et une réservation')
end)

cas('achat sans identifiant : réponse error, aucune requête ni débit (B6)', function()
    local sb = serveur()
    acheterPremium(sb, 5)
    T.equal(#sb.requetes, 0, 'achat sans identifiant : aucune requête')
    T.equal(#sb.debits, 0, 'achat sans identifiant : aucun débit')
    local envoi = reponse(sb, 5)
    T.check(envoi ~= nil and envoi.args[1] == 'error', 'achat sans identifiant : réponse error')
    if envoi then T.equal(envoi.args[2].message, 'Achat indisponible.', 'achat sans identifiant : message') end
    T.check(journauxPropres(sb), 'achat sans identifiant : journal sans identifiant license')
end)

cas('achat sans saison (horloge invalide) : réponse error, aucune requête (B6)', function()
    local sb = serveur()
    sb.env.os = setmetatable({ time = function() return 0 end }, { __index = os })
    acheterPremium(sb, 1)
    T.equal(#sb.requetes, 0, 'achat sans saison : aucune requête')
    local envoi = reponse(sb, 1)
    T.check(envoi ~= nil and envoi.args[1] == 'error', 'achat sans saison : réponse error')
end)

-- =============================================================================
--  6. Défauts D1 à D6 relevés par le vérificateur indépendant (lot de correction
--  du pass). Chaque cas a été vu rouge sur le code d'avant (règle V2).
--  Verdicts : 'LEVE' (lanceur ou export levé à l'appel), 'MUET' (rappel jamais
--  rendu), 'RAPPELLE_PUIS_LEVE' (export qui rappelle puis lève), 'PANNE' (nil).
-- =============================================================================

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

-- Lignes du journal qui commencent par « [gf_pass] ALERTE ».
local function lignesAlerte(sb)
    local out = {}
    for _, ligne in ipairs(sb.prints) do
        if ligne:find('[gf_pass] ALERTE', 1, true) == 1 then out[#out + 1] = ligne end
    end
    return out
end

-- Exactement une ligne ALERTE, qui nomme le joueur et sa source, sans identifiant.
local function verifierAlerte(sb, src, nom, message)
    local alertes = lignesAlerte(sb)
    T.equal(#alertes, 1, message .. ' : une ligne ALERTE')
    if alertes[1] then
        T.check(alertes[1]:find(nom, 1, true) ~= nil and alertes[1]:find('#' .. src, 1, true) ~= nil,
            message .. ' : nom et source du joueur dans la ligne ALERTE')
    end
    T.check(journauxPropres(sb), message .. ' : aucun identifiant dans les journaux')
end

-- ---------------------------------------------------------------- D6a, D6b : pass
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

-- ------------------------------------------------------------ D6b : réclamation
cas('D6b claim : lecture de la progression en panne → réponse error, rien écrit, verrou libéré', function()
    local sb = serveur()
    sb.verdicts[1] = 'LEVE'
    reclamer(sb, 1, 1, 'free')
    T.equal(#sb.requetes, 1, 'claim panne progression : aucune lecture suivante')
    T.equal(ecritures(sb), 0, 'claim panne progression : aucune écriture')
    local envoi = reponseDe(sb, 1, 'error')
    T.check(envoi ~= nil, 'claim panne progression : réponse error')
    if envoi then T.equal(envoi.args[2].message, 'Récompense indisponible.', 'claim panne progression : message') end
    T.check(sb.prints[#sb.prints] ~= nil and sb.prints[#sb.prints]:find('base indisponible', 1, true) ~= nil,
        'claim panne progression : motif « base indisponible » dans le journal')
    T.check(journauxPropres(sb), 'claim panne progression : journal sans identifiant')
    -- Le verrou est libéré : la réclamation suivante est lue, réservée et remise.
    sb.verdicts[1] = { xp = 95, premium = 0 }
    sb.verdicts[2] = {}
    sb.verdicts[3] = 1
    sb.verdictsGain[1] = true
    reclamer(sb, 1, 1, 'free')
    T.equal(#sb.requetes, 4, 'claim panne progression : verrou libéré, réclamation suivante lue')
    T.equal(#sb.gains, 1, 'claim panne progression : réclamation suivante remise')
end)

cas('D6b claim : lecture des remises en panne → réponse error, aucune réservation', function()
    local sb = serveur()
    sb.verdicts[1] = { xp = 95, premium = 0 }
    sb.verdicts[2] = 'LEVE'
    reclamer(sb, 1, 1, 'free')
    T.equal(#sb.requetes, 2, 'claim panne remises : deux lectures, pas de réservation')
    T.equal(ecritures(sb), 0, 'claim panne remises : aucune écriture')
    T.equal(#sb.gains, 0, 'claim panne remises : aucune remise')
    T.check(reponseDe(sb, 1, 'error') ~= nil, 'claim panne remises : réponse error')
    T.check(journauxPropres(sb), 'claim panne remises : journal sans identifiant')
end)

-- ------------------------------------------------------- D1 : verrou pendant l'annulation
cas('D1 claim : refus d\'une remise, verrou tenu jusqu\'à la fin de l\'annulation', function()
    local sb = serveur()
    sb.verdicts[1] = { xp = 95, premium = 0 }
    sb.verdicts[2] = {}
    sb.verdicts[3] = 1
    sb.verdictsGain[1] = false
    sb.verdicts[4] = 1                              -- annulation de la réservation
    sb.verdicts[5] = { xp = 95, premium = 0 }       -- seconde réclamation, si elle passait
    sb.verdicts[6] = {}
    sb.verdicts[7] = 1
    sb.verdictsGain[2] = true
    sb.differer()
    reclamer(sb, 1, 1, 'free')
    sb.livrer(4)                                    -- lecture, remises, réservation, remise refusée
    T.equal(#sb.requetes, 4, 'D1 claim : annulation émise après le refus')
    contientSQL(sb, 4, 'DELETE FROM gf_pass_grants', 'D1 claim : annulation de la réservation')
    local avant = #sb.requetes
    reclamer(sb, 1, 1, 'free')                      -- pendant l'annulation : le verrou doit tenir
    T.equal(#sb.requetes, avant, 'D1 claim : aucune requête pendant l\'annulation (verrou tenu)')
    sb.livrer()
    T.equal(#sb.gains, 1, 'D1 claim : une seule remise tentée')
    local envoi = reponseDe(sb, 1, 'error')
    T.check(envoi ~= nil, 'D1 claim : réponse error après l\'annulation')
    if envoi then T.equal(envoi.args[2].message, 'Remise impossible.', 'D1 claim : message') end
end)

cas('D1 achat : réclamation premium pendant le retour arrière ignorée, aucune remise sans débit', function()
    local sb = serveur()
    sb.verdicts[1] = { xp = 95, premium = 0 }      -- lecture de l'achat
    sb.verdicts[2] = 1                              -- création de la ligne
    sb.verdicts[3] = 1                              -- piste réservée
    sb.verdictsDebit[1] = false                     -- débit refusé
    sb.verdicts[4] = 1                              -- retour arrière
    sb.verdicts[5] = { xp = 95, premium = 1 }       -- réclamation premium, si elle passait
    sb.verdicts[6] = {}
    sb.verdicts[7] = 1
    sb.verdictsGain[1] = true
    sb.differer()
    acheterPremium(sb, 1)
    sb.livrer(4)                                    -- débit refusé : retour arrière en vol
    T.equal(#sb.requetes, 4, 'D1 achat : retour arrière émis après le refus')
    contientSQL(sb, 4, 'SET premium = 0', 'D1 achat : retour arrière')
    local avant = #sb.requetes
    reclamer(sb, 1, 1, 'premium')                   -- pendant le retour arrière : le verrou doit tenir
    T.equal(#sb.requetes, avant, 'D1 achat : aucune lecture pendant le retour arrière')
    sb.livrer()
    T.equal(#sb.gains, 0, 'D1 achat : aucune remise premium sans débit')
    T.equal(nombreReponses(sb, 1, 'claim'), 0, 'D1 achat : aucune réponse claim')
    local envoi = reponseDe(sb, 1, 'error')
    T.check(envoi ~= nil, 'D1 achat : réponse error')
    if envoi then T.equal(envoi.args[2].message, 'Pas assez de trèfles.', 'D1 achat : message') end
end)

-- ------------------------------------------------- D2 : exports qui lèvent
cas('D2 claim : GagnerTrefles lève → exception contenue, réservation annulée, réponse error', function()
    local sb = serveur()
    sb.verdicts[1] = { xp = 95, premium = 0 }
    sb.verdicts[2] = {}
    sb.verdicts[3] = 1
    sb.verdictsGain[1] = 'LEVE'
    sb.verdicts[4] = 1
    sb.differer()
    reclamer(sb, 1, 1, 'free')
    local ok, err = pcall(function() sb.livrer() end)
    T.check(ok, 'D2 claim : aucune exception ne sort du rappel : ' .. tostring(err))
    contientSQL(sb, 4, 'DELETE FROM gf_pass_grants', 'D2 claim : réservation annulée')
    local envoi = reponseDe(sb, 1, 'error')
    T.check(envoi ~= nil, 'D2 claim : réponse error')
    if envoi then T.equal(envoi.args[2].message, 'Remise impossible.', 'D2 claim : message') end
    T.equal(nombreReponses(sb, 1, 'claim'), 0, 'D2 claim : aucune réponse claim')
end)

cas('D2 claim : GagnerTrefles rappelle puis lève → une seule réponse, aucune annulation', function()
    local sb = serveur()
    sb.verdicts[1] = { xp = 95, premium = 0 }
    sb.verdicts[2] = {}
    sb.verdicts[3] = 1
    sb.verdictsGain[1] = 'RAPPELLE_PUIS_LEVE'
    sb.differer()
    reclamer(sb, 1, 1, 'free')
    local ok, err = pcall(function() sb.livrer() end)
    T.check(ok, 'D2 claim rappel puis erreur : aucune exception ne sort du rappel : ' .. tostring(err))
    T.equal(#sb.gains, 1, 'D2 claim rappel puis erreur : une seule remise')
    T.equal(ecrituresGrants(sb), 1, 'D2 claim rappel puis erreur : réservation conservée')
    T.equal(nombreReponses(sb, 1, 'claim'), 1, 'D2 claim rappel puis erreur : une seule réponse claim')
    T.equal(nombreReponses(sb, 1, 'error'), 0, 'D2 claim rappel puis erreur : aucune réponse d\'erreur')
    T.check(journauxPropres(sb), 'D2 claim rappel puis erreur : journal sans identifiant')
end)

cas('D2 achat : DepenserTrefles lève → retour arrière, réponse « Achat indisponible »', function()
    local sb = serveur()
    sb.verdicts[1] = { xp = 95, premium = 0 }
    sb.verdicts[2] = 1
    sb.verdicts[3] = 1
    sb.verdictsDebit[1] = 'LEVE'
    sb.verdicts[4] = 1
    sb.differer()
    acheterPremium(sb, 1)
    local ok, err = pcall(function() sb.livrer() end)
    T.check(ok, 'D2 achat : aucune exception ne sort du rappel : ' .. tostring(err))
    contientSQL(sb, 4, 'SET premium = 0', 'D2 achat : retour arrière de la piste')
    local envoi = reponseDe(sb, 1, 'error')
    T.check(envoi ~= nil, 'D2 achat : réponse error')
    if envoi then T.equal(envoi.args[2].message, 'Achat indisponible.', 'D2 achat : message') end
    T.equal(nombreReponses(sb, 1, 'premium'), 0, 'D2 achat : aucune réponse premium')
end)

cas('D2 achat : DepenserTrefles rappelle puis lève → une seule réponse premium, aucun retour arrière', function()
    local sb = serveur()
    sb.verdicts[1] = { xp = 95, premium = 0 }
    sb.verdicts[2] = 1
    sb.verdicts[3] = 1
    sb.verdictsDebit[1] = 'RAPPELLE_PUIS_LEVE'
    sb.differer()
    acheterPremium(sb, 1)
    local ok, err = pcall(function() sb.livrer() end)
    T.check(ok, 'D2 achat rappel puis erreur : aucune exception ne sort du rappel : ' .. tostring(err))
    T.equal(#sb.debits, 1, 'D2 achat rappel puis erreur : un débit')
    T.equal(nombreReponses(sb, 1, 'premium'), 1, 'D2 achat rappel puis erreur : une seule réponse premium')
    T.equal(ecritures(sb), 2, 'D2 achat rappel puis erreur : aucun retour arrière')
    T.equal(nombreReponses(sb, 1, 'error'), 0, 'D2 achat rappel puis erreur : aucune réponse d\'erreur')
end)

-- ------------------------------------------------- D3 : numéro de source réattribué
cas('D3 claim : déconnexion pendant la réservation, numéro réattribué : rien remis, annulation au nom de l\'ancien joueur', function()
    local sb = serveur()
    local saison = saisonDe(sb)
    sb.verdicts[1] = { xp = 95, premium = 0 }
    sb.verdicts[2] = {}
    sb.verdicts[3] = 1
    sb.verdicts[4] = 1
    sb.verdictsGain[1] = true
    sb.differer()
    reclamer(sb, 1, 1, 'free')
    sb.livrer(2)                                    -- lecture, remises : réservation en vol
    depuis(sb, 1, 'playerDropped')
    sb.identites[1] = 'license:bob'                 -- le numéro 1 est réattribué à un autre joueur
    sb.livrer()
    T.equal(#sb.gains, 0, 'D3 claim : aucune remise au numéro réattribué')
    T.equal(#sb.requetes, 4, 'D3 claim : annulation de la réservation')
    if sb.requetes[4] then
        T.deepEqual(sb.requetes[4].params, { 'license:faux1', saison.id, 1, 'free', 'trefles' },
            'D3 claim : annulation au nom de l\'ancien joueur')
    end
    T.equal(nombreReponses(sb, 1, 'claim'), 0, 'D3 claim : aucune réponse claim')
    T.check(journauxPropres(sb), 'D3 claim : journal sans identifiant')
end)

cas('D3 claim : identifiant du numéro changé pendant la réservation, sans déconnexion : rien remis', function()
    local sb = serveur()
    local saison = saisonDe(sb)
    sb.verdicts[1] = { xp = 95, premium = 0 }
    sb.verdicts[2] = {}
    sb.verdicts[3] = 1
    sb.verdicts[4] = 1
    sb.verdictsGain[1] = true
    sb.differer()
    reclamer(sb, 1, 1, 'free')
    sb.livrer(2)
    sb.identites[1] = 'license:bob'
    sb.livrer()
    T.equal(#sb.gains, 0, 'D3 claim identité changée : aucune remise')
    T.equal(#sb.requetes, 4, 'D3 claim identité changée : annulation')
    if sb.requetes[4] then
        T.deepEqual(sb.requetes[4].params, { 'license:faux1', saison.id, 1, 'free', 'trefles' },
            'D3 claim identité changée : annulation au nom de l\'ancien joueur')
    end
    T.check(journauxPropres(sb), 'D3 claim identité changée : journal sans identifiant')
end)

cas('D3 achat : déconnexion pendant la réservation, numéro réattribué : aucun débit, piste rendue', function()
    local sb = serveur()
    local saison = saisonDe(sb)
    sb.verdicts[1] = { xp = 95, premium = 0 }
    sb.verdicts[2] = 1
    sb.verdicts[3] = 1
    sb.verdicts[4] = 1
    sb.verdictsDebit[1] = true
    sb.differer()
    acheterPremium(sb, 1)
    sb.livrer(2)                                    -- lecture, création ; réservation en vol
    depuis(sb, 1, 'playerDropped')
    sb.identites[1] = 'license:bob'
    sb.livrer()
    T.equal(#sb.debits, 0, 'D3 achat : aucun débit au numéro réattribué')
    contientSQL(sb, 4, 'SET premium = 0', 'D3 achat : piste remise à 0')
    if sb.requetes[4] then
        T.deepEqual(sb.requetes[4].params, { 'license:faux1', saison.id },
            'D3 achat : piste rendue à l\'ancien joueur')
    end
    T.equal(nombreReponses(sb, 1, 'premium'), 0, 'D3 achat : aucune réponse premium')
    T.check(journauxPropres(sb), 'D3 achat : journal sans identifiant')
end)

cas('D3 achat : identifiant du numéro changé pendant la réservation, sans déconnexion : aucun débit', function()
    local sb = serveur()
    local saison = saisonDe(sb)
    sb.verdicts[1] = { xp = 95, premium = 0 }
    sb.verdicts[2] = 1
    sb.verdicts[3] = 1
    sb.verdicts[4] = 1
    sb.verdictsDebit[1] = true
    sb.differer()
    acheterPremium(sb, 1)
    sb.livrer(2)
    sb.identites[1] = 'license:bob'
    sb.livrer()
    T.equal(#sb.debits, 0, 'D3 achat identité changée : aucun débit')
    contientSQL(sb, 4, 'SET premium = 0', 'D3 achat identité changée : piste remise à 0')
    if sb.requetes[4] then
        T.deepEqual(sb.requetes[4].params, { 'license:faux1', saison.id },
            'D3 achat identité changée : piste rendue à l\'ancien joueur')
    end
    T.check(journauxPropres(sb), 'D3 achat identité changée : journal sans identifiant')
end)

-- ------------------------------------------------- D4 : compensations et ALERTE
cas('D4 claim : annulation en panne deux fois → ALERTE sans identifiant', function()
    local sb = serveur()
    sb.verdicts[1] = { xp = 95, premium = 0 }
    sb.verdicts[2] = {}
    sb.verdicts[3] = 1
    sb.verdictsGain[1] = false
    sb.verdicts[4] = 'PANNE'
    sb.verdicts[5] = 'PANNE'
    reclamer(sb, 1, 1, 'free')
    T.equal(#sb.requetes, 5, 'D4 claim : deux tentatives d\'annulation')
    contientSQL(sb, 4, 'DELETE FROM gf_pass_grants', 'D4 claim : première tentative')
    contientSQL(sb, 5, 'DELETE FROM gf_pass_grants', 'D4 claim : seconde tentative')
    verifierAlerte(sb, 1, 'Alice', 'D4 claim')
    T.check(reponseDe(sb, 1, 'error') ~= nil, 'D4 claim : réponse error')
end)

cas('D4 claim : annulation en panne une fois, réussie à la seconde : pas d\'ALERTE', function()
    local sb = serveur()
    sb.verdicts[1] = { xp = 95, premium = 0 }
    sb.verdicts[2] = {}
    sb.verdicts[3] = 1
    sb.verdictsGain[1] = false
    sb.verdicts[4] = 'PANNE'
    sb.verdicts[5] = 1
    reclamer(sb, 1, 1, 'free')
    T.equal(#sb.requetes, 5, 'D4 claim reprise : seconde tentative')
    T.equal(#lignesAlerte(sb), 0, 'D4 claim reprise : pas d\'ALERTE')
    T.equal(nombreReponses(sb, 1, 'error'), 1, 'D4 claim reprise : une seule réponse d\'erreur')
end)

cas('D4 achat : retour arrière en panne deux fois → ALERTE sans identifiant, refus conservé', function()
    local sb = serveur()
    sb.verdicts[1] = { xp = 95, premium = 0 }
    sb.verdicts[2] = 1
    sb.verdicts[3] = 1
    sb.verdictsDebit[1] = false
    sb.verdicts[4] = 'PANNE'
    sb.verdicts[5] = 'PANNE'
    acheterPremium(sb, 1)
    T.equal(#sb.requetes, 5, 'D4 achat : deux tentatives de retour arrière')
    contientSQL(sb, 4, 'SET premium = 0', 'D4 achat : première tentative')
    contientSQL(sb, 5, 'SET premium = 0', 'D4 achat : seconde tentative')
    verifierAlerte(sb, 1, 'Alice', 'D4 achat')
    local envoi = reponseDe(sb, 1, 'error')
    T.check(envoi ~= nil and envoi.args[2].message == 'Pas assez de trèfles.', 'D4 achat : refus conservé')
end)

-- ------------------------------------------------------ D5 : délai de garde
cas('D5 claim : requête muette, le délai de garde libère le verrou et répond', function()
    local sb = serveur()
    sb.verdicts[1] = { xp = 95, premium = 0 }
    sb.verdicts[2] = 'MUET'                         -- lecture des remises qui ne rend jamais
    sb.differer()
    reclamer(sb, 1, 1, 'free')
    sb.livrer(1)                                    -- lecture de la progression
    sb:advance(10000)                               -- délai de garde
    local envoi = reponseDe(sb, 1, 'error')
    T.check(envoi ~= nil, 'D5 claim muet : réponse d\'erreur après le délai de garde')
    if envoi then T.equal(envoi.args[2].message, 'Demande expirée, réessaie.', 'D5 claim muet : message') end
    sb.verdicts[1] = { xp = 95, premium = 0 }      -- file vidée : la nouvelle lecture reçoit l'index 1
    local avant = #sb.requetes
    reclamer(sb, 1, 1, 'free')
    T.equal(#sb.requetes, avant + 1, 'D5 claim muet : verrou libéré, nouvelle lecture')
end)

cas('D5 claim : rappel tardif après le délai de garde → rien remis, réservation annulée', function()
    local sb = serveur()
    sb.verdicts[1] = { xp = 95, premium = 0 }
    sb.verdicts[2] = {}
    sb.verdicts[3] = 1                              -- réservation dont le rappel arrive trop tard
    sb.verdicts[4] = 1                              -- annulation
    sb.verdictsGain[1] = true
    sb.differer()
    reclamer(sb, 1, 1, 'free')
    sb.livrer(2)                                    -- lecture, remises : réservation en vol
    sb:advance(10000)                               -- délai de garde : verrou libéré, réponse d'erreur
    local envoi = reponseDe(sb, 1, 'error')
    T.check(envoi ~= nil, 'D5 claim tardif : réponse d\'expiration')
    if envoi then T.equal(envoi.args[2].message, 'Demande expirée, réessaie.', 'D5 claim tardif : message') end
    sb.livrer()                                     -- rappel tardif de la réservation
    T.equal(#sb.gains, 0, 'D5 claim tardif : rien remis')
    contientSQL(sb, 4, 'DELETE FROM gf_pass_grants', 'D5 claim tardif : réservation annulée')
    T.equal(nombreReponses(sb, 1, 'claim'), 0, 'D5 claim tardif : aucune réponse claim')
    T.equal(nombreReponses(sb, 1, 'error'), 1, 'D5 claim tardif : une seule réponse d\'erreur')
    T.check(journauxPropres(sb), 'D5 claim tardif : journal sans identifiant')
end)

cas('D5 achat : débit muet, le délai de garde libère le verrou et répond', function()
    local sb = serveur()
    sb.verdicts[1] = { xp = 95, premium = 0 }
    sb.verdicts[2] = 1
    sb.verdicts[3] = 1
    sb.verdictsDebit[1] = 'MUET'
    sb.differer()
    acheterPremium(sb, 1)
    sb.livrer(2)                                    -- lecture, création ; réservation en vol
    sb.livrer(1)                                    -- réservation : débit en vol, muet
    sb:advance(10000)
    local envoi = reponseDe(sb, 1, 'error')
    T.check(envoi ~= nil, 'D5 achat muet : réponse d\'erreur après le délai de garde')
    if envoi then T.equal(envoi.args[2].message, 'Demande expirée, réessaie.', 'D5 achat muet : message') end
    T.equal(#sb.debits, 1, 'D5 achat muet : un débit émis')
end)

cas('D5 achat : débit confirmé après le délai de garde → piste gardée, aucune annulation', function()
    local sb = serveur()
    sb.verdicts[1] = { xp = 95, premium = 0 }
    sb.verdicts[2] = 1
    sb.verdicts[3] = 1
    sb.verdictsDebit[1] = true
    sb.differer()
    acheterPremium(sb, 1)
    sb.livrer(3)                                    -- lecture, création, réservation ; débit en vol
    sb:advance(10000)                               -- délai de garde
    sb.livrer()                                     -- débit confirmé en retard
    T.equal(#sb.debits, 1, 'D5 achat tardif : un seul débit')
    T.equal(nombreReponses(sb, 1, 'premium'), 0, 'D5 achat tardif : aucune réponse premium à une demande expirée')
    T.equal(ecritures(sb), 2, 'D5 achat tardif : aucune annulation de la piste payée')
    T.equal(nombreReponses(sb, 1, 'error'), 1, 'D5 achat tardif : une seule réponse d\'erreur')
end)

-- ----------------------------------------------------- D6b : lecture de l'achat
cas('D6b achat : lecture de la progression en panne → réponse « Achat indisponible », rien écrit', function()
    local sb = serveur()
    sb.verdicts[1] = 'LEVE'
    acheterPremium(sb, 1)
    T.equal(#sb.requetes, 1, 'achat panne lecture : aucune écriture ni lecture suivante')
    T.equal(#sb.debits, 0, 'achat panne lecture : aucun débit')
    local envoi = reponseDe(sb, 1, 'error')
    T.check(envoi ~= nil, 'achat panne lecture : réponse error')
    if envoi then T.equal(envoi.args[2].message, 'Achat indisponible.', 'achat panne lecture : message') end
    T.equal(ecritures(sb), 0, 'achat panne lecture : aucune écriture')
end)

-- Jeton du verrou : une réservation périmée (déconnexion en vol) revient après qu'une
-- nouvelle réclamation a pris le verrou. Son annulation appelle verrou.liberer(), qui ne
-- doit pas effacer le verrou de la nouvelle réclamation (sabotage S-M2 : liberer() sans
-- comparaison du jeton faisait abandonner la seconde réclamation).
cas('jeton : l\'annulation d\'un claim périmé ne libère pas le verrou du claim suivant', function()
    local sb = serveur()
    sb.verdicts[1] = { xp = 95, premium = 0 }   -- claim 1 : progression
    sb.verdicts[2] = {}                          -- claim 1 : aucun acquis
    sb.verdicts[3] = 1                           -- claim 1 : réservation
    sb.verdicts[4] = { xp = 95, premium = 0 }   -- claim 2 : progression
    sb.verdicts[5] = 1                           -- annulation de la réservation du claim 1
    sb.verdicts[6] = {}                          -- claim 2 : aucun acquis
    sb.verdicts[7] = 1                           -- claim 2 : réservation
    sb.verdictsGain[1] = true                    -- remise de trèfles du claim 2
    sb.differer()
    reclamer(sb, 1, 1, 'free')                   -- claim 1 en vol (progression demandée)
    sb.livrer(1)                                 -- progression reçue : acquis demandés
    sb.livrer(1)                                 -- acquis reçus : réservation demandée
    depuis(sb, 1, 'playerDropped')               -- déconnexion : verrou purgé
    reclamer(sb, 1, 1, 'free')                   -- claim 2 : nouveau verrou, progression demandée
    sb.livrer(1)                                 -- réservation du claim 1 : périmée, annulation demandée
    sb.livrer(1)                                 -- progression du claim 2 : acquis demandés
    sb.livrer(1)                                 -- annulation du claim 1 : liberer() ne doit rien toucher
    sb.livrer()                                  -- claim 2 jusqu'à sa réponse
    T.equal(#sb.gains, 1, 'jeton : le claim 2 est remis une fois')
    T.check(reponseDe(sb, 1, 'claim') ~= nil, 'jeton : le claim 2 reçoit sa réponse')
end)

-- ------------------------------------------------------------ bilan du lot
T.finish('pass_server_test')
