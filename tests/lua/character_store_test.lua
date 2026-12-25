-- =============================================================================
--  gf_lobby - règles des personnages en base (module pur character_store.lua).
--  Lancement (depuis la racine du dépôt) : lua5.4 tests/lua/character_store_test.lua
--
--  La base est tests/lua/lib/characters_db.lua : elle interprète le SQL du
--  produit. La fin du fichier tire des suites d'événements au hasard, à graine
--  fixe (règle V5), et vérifie qu'aucun personnage n'est perdu.
-- =============================================================================

package.path = (os.getenv('GF_ROOT') or '.') .. '/tests/lua/lib/?.lua;' .. package.path
local T = require('assert')
local F = require('fivem')
local J = require('json')
local DB = require('characters_db')

local env = setmetatable({}, { __index = _G })
assert(loadfile(F.root() .. '/server-data/resources/[sol]/gf_lobby/character_store.lua', 't', env))()
local S = env.GFLobbyCharacterStore

local ID, OTHER = 'license:aa01', 'license:aa02'
local OPTIONS = {
    legacyFile = 'data/characters.json', queryTimeoutMs = 5000, retryMs = 4000,
    importTimeoutMs = 30000, importRetryMs = 60000, importChunk = 2, maxBytes = 200,
}

-- Schéma réduit : un nom obligatoire, une valeur. « bombe » fait planter le schéma.
local function normalize(raw)
    if type(raw) ~= 'table' or type(raw.name) ~= 'string' then return nil end
    if raw.name == 'bombe' then error('schéma planté') end
    return { name = raw.name, value = raw.value }
end

local function world(options)
    options = options or {}
    local w = { db = options.db or DB.new(), file = options.file, now = 0, logs = {}, pauses = 0 }
    local timers, order = {}, 0
    local deps = {
        query = function(sql, params, cb) w.db:query(sql, params, cb) end,
        setTimeout = function(ms, fn)
            order = order + 1
            timers[#timers + 1] = { at = w.now + ms, order = order, fn = fn }
        end,
        run = function(fn) fn() end,
        pause = function() w.pauses = w.pauses + 1 end,
        readFile = function() return w.file end,
        encode = J.encode, decode = J.decode, normalize = normalize,
        log = function(text) w.logs[#w.logs + 1] = text end,
        options = OPTIONS,
    }
    w.store = S.new(deps)
    w.deps = deps
    function w.advance(ms)
        local target = w.now + ms
        while true do
            w.db:run()
            local best
            for i, timer in ipairs(timers) do
                if timer.at <= target and (not best or timer.at < timers[best].at
                    or (timer.at == timers[best].at and timer.order < timers[best].order)) then
                    best = i
                end
            end
            if not best then break end
            local timer = table.remove(timers, best)
            w.now = timer.at
            timer.fn()
        end
        w.now = target
        w.db:run()
    end
    -- Lit un joueur ; renvoie un suivi { events, status, character, alive }.
    function w.load(identifier)
        local session = { id = identifier, alive = true, events = {} }
        w.store:load(identifier, function() return session.alive end, function(status, character)
            session.events[#session.events + 1] = status
            session.status, session.character = status, character
        end)
        return session
    end
    function w.row(identifier) return w.db.tables.gf_characters[identifier] end
    function w.put(identifier, character, revision)
        w.db.tables.gf_characters[identifier] = {
            identifier = identifier, revision = revision,
            character_data = type(character) == 'table' and J.encode(character) or character,
        }
    end
    function w.value(identifier)
        local row = w.row(identifier)
        return row and row.character_data and J.decode(row.character_data).value
    end
    if options.start ~= false then
        w.store:start()
        w.advance(0)
    end
    return w
end

local function test(name, fn)
    local ok, err = pcall(fn)
    T.check(ok, name .. ' : ' .. tostring(err))
end

local function fileOf(characters) return J.encode({ version = 1, characters = characters }) end

-- ---------------------------------------------------------------- Identifiants
test('identifiants', function()
    T.equal(S.normalizeIdentifier('license:ABC123'), 'license:abc123', 'minuscules')
    T.equal(S.normalizeIdentifier('license2:abc'), 'license2:abc', 'license2')
    for _, prefix in ipairs({ 'fivem', 'discord', 'steam' }) do
        T.equal(S.normalizeIdentifier(prefix .. ':12'), prefix .. ':12', prefix)
    end
    local longest = 'license:' .. ('a'):rep(56)
    T.equal(S.normalizeIdentifier(longest), longest, '64 caractères acceptés')
    for _, bad in ipairs({
        longest .. 'a', 'ip:127', 'session:4', 'license:', ':abc', 'license', '', 'license:a b',
        "license:a'", 'license:é', 'license:a:b', ' license:ab', 'license:ab\n', 'x license:ab',
    }) do
        T.equal(S.normalizeIdentifier(bad), nil, 'refusé : ' .. bad)
    end
    T.equal(S.normalizeIdentifier(12), nil, 'nombre refusé')
    T.equal(S.normalizeIdentifier(nil), nil, 'nil refusé')
end)

-- ---------------------------------------------------------------- Encodage
test('encodage', function()
    local w = world()
    T.check(S.encodeCharacter({ name = 'A', value = 1 }, w.deps), 'personnage normal')
    local text, reason = S.encodeCharacter({ name = ('x'):rep(OPTIONS.maxBytes) }, w.deps)
    T.equal(text, nil, 'trop gros refusé')
    T.equal(reason, 'too_large', 'trop gros : raison')
    local exact = { name = ('x'):rep(OPTIONS.maxBytes - #J.encode({ name = '' })) }
    T.equal(#(S.encodeCharacter(exact, w.deps) or ''), OPTIONS.maxBytes, 'taille maximale acceptée')
    T.equal(select(2, S.encodeCharacter({ name = 'A', value = print }, w.deps)), 'encode', 'non encodable')
    T.equal(select(2, S.encodeCharacter({ name = 'A', value = math.huge }, w.deps)), 'unreadable', 'infini refusé')
    T.equal(S.decodeCharacter('{', w.deps), nil, 'texte illisible')
    T.equal(S.decodeCharacter('{"name":"bombe"}', w.deps), nil, 'schéma qui plante')
    T.equal(S.decodeCharacter(nil, w.deps), nil, 'pas de texte')
    w.deps.encode = function() return nil end
    T.equal(select(2, S.encodeCharacter({ name = 'A' }, w.deps)), 'encode', 'encodeur sans résultat')
end)

test('erreur courte', function()
    local long = 'x was unable to execute\nQuery: y\n["license:secret"]\nConnection lost'
    T.equal(S.shortError(long), 'Connection lost', 'dernière ligne seulement')
    T.equal(S.shortError(long .. '\n'), 'Connection lost', 'saut de ligne final')
    T.equal(S.shortError('sans réponse'), 'sans réponse', 'une ligne')
    T.equal(S.shortError(nil), 'nil', 'pas d\'erreur')
    T.check(#S.shortError(('a'):rep(5000)) <= 160, 'bornée')
    local started = os.clock()
    S.shortError(('license:secret,'):rep(60000))
    T.check(os.clock() - started < 0.5, 'rapide sur un lot entier')
end)

-- ---------------------------------------------------------------- Lecture
test('lecture', function()
    local w = world()
    w.put(ID, { name = 'A', value = 7 }, 3)
    local session = w.load(ID)
    T.equal(session.status, nil, 'rien avant la réponse')
    w.advance(0)
    T.equal(session.status, 'ready', 'réponse')
    T.equal(session.character.value, 7, 'personnage lu')
    local none = w.load(OTHER)
    w.advance(0)
    T.equal(none.status, 'ready', 'sans ligne : prêt')
    T.equal(none.character, nil, 'sans ligne : pas de personnage')
    w.advance(60000)
    T.deepEqual(session.events, { 'ready' }, 'une seule réponse')
    T.deepEqual(none.events, { 'ready' }, 'une seule réponse sans ligne')
    T.equal(#w.logs, 0, 'rien au journal')
end)

test('lecture en panne', function()
    for _, mode in ipairs({ 'silent', 'error' }) do
        local w = world()
        w.put(ID, { name = 'A', value = 7 }, 3)
        w.db.mode = mode
        local session = w.load(ID)
        w.advance(4999)
        T.equal(session.status, mode == 'error' and 'unavailable' or nil, mode .. ' : avant la limite')
        w.advance(1)
        T.equal(session.status, 'unavailable', mode .. ' : indisponible, jamais « sans personnage »')
        w.advance(40000)
        T.deepEqual(session.events, { 'unavailable' }, mode .. ' : signalé une fois')
        T.equal(#w.logs, 1, mode .. ' : une ligne de journal par panne')
        T.check(not w.logs[1]:find('license', 1, true), mode .. ' : sans identifiant')
        w.db.mode = 'ok'
        w.advance(9000)
        T.deepEqual(session.events, { 'unavailable', 'ready' }, mode .. ' : reprise seule')
        T.equal(session.character.value, 7, mode .. ' : personnage intact')
        w.db.mode = mode
        w.load(ID)
        w.advance(9000)
        T.equal(#w.logs, 2, mode .. ' : nouvelle panne, nouvelle ligne')
    end
end)

test('réponse tardive', function()
    local w = world()
    w.put(ID, { name = 'A', value = 7 }, 3)
    w.db.mode = 'late'
    local session = w.load(ID)
    w.advance(5000)
    w.db.mode = 'ok'
    w.db:release()
    T.equal(session.status, 'unavailable', 'réponse après la limite : ignorée')
    w.advance(4000)
    T.deepEqual(session.events, { 'unavailable', 'ready' }, 'l\'essai suivant répond')
end)

test('départ pendant la lecture', function()
    local w = world()
    w.db.mode = 'late'
    local session = w.load(ID)
    session.alive = false
    w.db.mode = 'ok'
    w.db:release()
    w.advance(60000)
    T.equal(#session.events, 0, 'plus rien après le départ')
    T.equal(w.store.revisions[ID], nil, 'aucune révision retenue')
    local reads = w.db.reads
    w.db.mode = 'error'
    local other = w.load(OTHER)
    w.advance(0)
    other.alive = false
    w.db.mode = 'ok'
    w.advance(60000)
    T.equal(w.db.reads, reads, 'un joueur parti n\'est plus relu')
end)

test('avant l\'ouverture', function()
    local w = world({ start = false })
    w.put(ID, { name = 'A', value = 7 }, 3)
    local session, gone = w.load(ID), w.load(OTHER)
    gone.alive = false
    w.advance(5000)
    T.deepEqual(session.events, { 'unavailable' }, 'base pas prête : indisponible')
    T.equal(w.db.reads, 0, 'base pas prête : aucune requête')
    w.store:start()
    w.advance(0)
    T.equal(session.character and session.character.value, 7, 'lu à l\'ouverture')
    T.equal(#gone.events, 0, 'parti avant l\'ouverture : rien')
end)

test('démarrage en panne', function()
    local w = world({ start = false, file = fileOf({ [ID] = { name = 'A', value = 1 } }) })
    w.db.mode = 'silent'
    w.store:start()
    w.advance(5000)
    T.equal(w.store.opened, false, 'marque illisible : pas ouvert')
    w.db.mode = 'ok'
    w.advance(4000)
    T.equal(w.store.opened, true, 'nouvel essai : ouvert')
    T.equal(w.value(ID), 1, 'nouvel essai : import fait')
end)

test('ligne illisible', function()
    local w = world()
    w.put(ID, '{"name":', 3)
    local session = w.load(ID)
    w.advance(60000)
    T.deepEqual(session.events, { 'invalid' }, 'ni prêt, ni vide')
    T.equal(#w.logs, 1, 'écrit au journal')
    T.check(w.store:save(ID, nil), 'réinitialisation possible')
    w.advance(0)
    T.equal(w.row(ID).character_data, nil, 'réinitialisée')
    T.equal(w.row(ID).revision, 4, 'révision suivante')
end)

-- ---------------------------------------------------------------- Écriture
test('écriture', function()
    local w = world()
    local ok, reason = w.store:save(ID, { name = 'A', value = 1 })
    T.equal(ok, false, 'pas lu : pas écrit')
    T.equal(reason, 'not_loaded', 'pas lu : raison')
    T.equal(w.store:save(ID, nil), false, 'pas lu : pas réinitialisé')
    w.load(ID)
    w.advance(0)
    T.equal(w.store:save(ID, { name = 'A', value = 1 }), true, 'lu : écrit')
    w.advance(0)
    T.equal(w.value(ID), 1, 'valeur en base')
    T.equal(w.row(ID).revision, 1, 'première révision')
    T.equal(w.store.pending[ID], nil, 'confirmée')
    local writes = w.db.writes
    T.equal(w.store:save(ID, { name = ('x'):rep(500) }), false, 'trop gros refusé')
    w.advance(60000)
    T.equal(w.db.writes, writes, 'refus : rien d\'écrit, rien de rejoué')
    T.equal(w.store:save(ID, { name = 'A', value = 2 }), true, 'écriture suivante')
    w.advance(0)
    T.equal(w.row(ID).revision, 2, 'un refus ne saute pas de révision')
end)

test('écritures groupées', function()
    local w = world()
    w.load(ID)
    w.advance(0)
    local writes = w.db.writes
    for value = 1, 10 do w.store:save(ID, { name = 'A', value = value }) end
    w.advance(0)
    T.equal(w.value(ID), 10, 'la dernière valeur gagne')
    T.equal(w.db.writes - writes, 2, 'dix retouches, deux écritures')
    T.equal(w.store.pending[ID], nil, 'tout est confirmé')
end)

test('confirmation après la base', function()
    local w = world()
    w.load(ID)
    w.advance(0)
    local answers = {}
    w.store:save(ID, { name = 'A', value = 1 }, function(ok) answers[#answers + 1] = ok end)
    T.equal(#answers, 0, 'pas de réponse avant la base')
    w.advance(0)
    T.deepEqual(answers, { true }, 'confirmée une fois, après la base')
    w.advance(60000)
    T.deepEqual(answers, { true }, 'jamais une seconde réponse')
end)

test('écritures qui se suivent : chacune confirmée, la dernière gagne', function()
    local w = world()
    w.load(ID)
    w.advance(0)
    local first, second = {}, {}
    w.store:save(ID, { name = 'A', value = 1 }, function(ok) first[#first + 1] = ok end)
    w.store:save(ID, { name = 'A', value = 2 }, function(ok) second[#second + 1] = ok end)
    w.advance(0)
    T.deepEqual(first, { true }, 'première confirmée')
    T.deepEqual(second, { true }, 'seconde confirmée')
    T.equal(w.value(ID), 2, 'la dernière valeur gagne')
    T.equal(w.row(ID).revision, 2, 'révision 2')
end)

test('trois écritures pendant une écriture : chacune confirmée', function()
    local w = world()
    w.load(ID)
    w.advance(0)
    local answers = { {}, {}, {} }
    for i = 1, 3 do
        w.store:save(ID, { name = 'A', value = i }, function(ok) answers[i][#answers[i] + 1] = ok end)
    end
    w.advance(0)
    for i = 1, 3 do T.deepEqual(answers[i], { true }, 'écriture ' .. i .. ' confirmée une fois') end
    T.equal(w.value(ID), 3, 'la dernière valeur gagne')
end)

test('écriture en panne : annoncée non enregistrée, jamais rejouée', function()
    for _, mode in ipairs({ 'silent', 'error' }) do
        local w = world()
        w.load(ID)
        w.advance(0)
        w.db.mode = mode
        local answers = {}
        w.store:save(ID, { name = 'A', value = 1 }, function(ok, reason)
            answers[#answers + 1] = { ok = ok, reason = reason }
        end)
        w.advance(5000)
        T.equal(#answers, 1, mode .. ' : une réponse')
        T.equal(answers[1].ok, false, mode .. ' : non confirmée')
        T.equal(answers[1].reason, 'unavailable', mode .. ' : raison')
        T.equal(w.row(ID), nil, mode .. ' : rien en base')
        T.equal(w.store.pending[ID], nil, mode .. ' : plus rien en attente')
        w.db.mode = 'ok'
        w.advance(60000)
        T.equal(#answers, 1, mode .. ' : jamais une seconde réponse')
        T.equal(w.row(ID), nil, mode .. ' : jamais rejouée au retour de la base')
        T.equal(#w.logs, 1, mode .. ' : une ligne de journal')
        local again = w.load(ID)
        w.advance(0)
        T.equal(again.status, 'ready', mode .. ' : relu après la panne')
        T.equal(again.character, nil, mode .. ' : rien n\'a été enregistré')
    end
end)

test('fichier illisible : pas de personnage à la place d\'une ligne', function()
    local w = world({ file = '{"characters":{' })
    w.put(OTHER, { name = 'A', value = 9 }, 2)
    local blank, known = w.load(ID), w.load(OTHER)
    w.advance(0)
    T.equal(blank.status, 'blocked', 'sans ligne : bloqué, jamais un personnage vide')
    T.equal(blank.character, nil, 'sans ligne : aucun personnage')
    T.equal(known.status, 'ready', 'avec ligne : lue')
    T.equal(known.character.value, 9, 'avec ligne : sa ligne')
    T.equal(w.store:save(ID, { name = 'A', value = 1 }), false, 'bloqué : rien n\'est écrit')
    T.equal(w.row(ID), nil, 'bloqué : aucune ligne créée')
end)

test('fichier lisible sans personnage valable : aucun blocage', function()
    local w = world({ file = fileOf({ a = { name = 'A' } }) })
    local session = w.load(ID)
    w.advance(0)
    T.equal(session.status, 'ready', 'personne n\'est bloqué')
    T.equal(session.character, nil, 'sans ligne : nouveau joueur')
end)

test('écriture tardive', function()
    -- Une vieille écriture oubliée s'exécute après une plus récente.
    local w = world()
    w.load(ID)
    w.advance(0)
    w.db.mode = 'late'
    w.store:save(ID, { name = 'A', value = 1 })
    w.advance(5000)
    w.db.mode = 'ok'
    w.store:save(ID, { name = 'A', value = 2 })
    w.advance(0)
    T.equal(w.value(ID), 2, 'nouvelle valeur écrite')
    w.db:release()
    T.equal(w.value(ID), 2, 'la vieille écriture ne l\'écrase pas')
    T.equal(w.row(ID).revision, 2, 'la révision ne recule pas')
    w.store:save(ID, nil)
    w.advance(0)
    T.equal(w.row(ID).character_data, nil, 'réinitialisation')
    w.db.mode = 'late'
    local reponses = {}
    local function verdict(ok) reponses[#reponses + 1] = ok end
    w.store:save(ID, { name = 'A', value = 3 }, verdict)
    w.advance(5000)
    w.store:save(ID, nil, verdict)
    w.db.mode = 'ok'
    w.advance(4000)
    w.db:release()
    T.deepEqual(reponses, { false }, 'ancienne retouche expirée, réinitialisation à vérifier')
    -- Les deux requêtes sont revenues. Exécuter aussi leurs relectures,
    -- au même instant et sans déclencher le moindre délai de reprise.
    w.advance(0)
    T.deepEqual(reponses, { false, true }, 'seule la réinitialisation est confirmée')
    T.equal(w.row(ID).revision, 5, 'dernière demande confirmée sans sauter une révision')
    T.equal(w.row(ID).character_data, nil, 'une vieille écriture n\'annule pas la réinitialisation')
end)

test('réinitialisation tardive', function()
    local w = world()
    w.load(ID)
    w.advance(0)
    w.db.mode = 'late'
    local reponses = {}
    local function verdict(ok) reponses[#reponses + 1] = ok end
    w.store:save(ID, nil, verdict)
    w.advance(5000)
    w.store:save(ID, { name = 'A', value = 2 }, verdict)
    w.db.mode = 'ok'
    w.advance(4000)
    w.db:release()
    T.deepEqual(reponses, { false }, 'ancienne réinitialisation expirée, retouche à vérifier')
    w.advance(0)
    T.deepEqual(reponses, { false, true }, 'seule la dernière retouche est confirmée')
    T.equal(w.row(ID).revision, 2, 'deux requêtes et aucune écriture de plus')
    T.equal(w.value(ID), 2, 'une vieille réinitialisation n\'efface pas le nouveau personnage')
end)

test('reconnexion pendant création, modification et effacement', function()
    for _, action in ipairs({ 'création', 'modification', 'effacement' }) do
        for _, succes in ipairs({ true, false }) do
            local w = world()
            local initial
            if action ~= 'création' then
                initial = 1
                w.put(ID, { name = 'A', value = initial }, 1)
            end
            w.load(ID)
            w.advance(0)
            w.db.mode = succes and 'late' or 'silent'
            local changement
            if action ~= 'effacement' then changement = { name = 'A', value = 2 } end
            w.store:save(ID, changement)
            local retour = w.load(ID)
            T.equal(retour.status, nil, action .. ' : attend le résultat')
            w.db.mode = 'ok'
            if succes then w.db:release() end
            w.advance(60000)
            T.equal(retour.status, 'ready', action .. ' : base relue')
            local attendu = initial
            if succes then attendu = changement and changement.value end
            T.equal(retour.character and retour.character.value, attendu, action .. ' : état confirmé uniquement')
        end
    end
end)

test('réconciliation des confirmations SQL reçues après le délai', function()
    for _, action in ipairs({ 'création', 'modification', 'effacement' }) do
        local w = world()
        if action ~= 'création' then w.put(ID, { name = 'A', value = 1 }, 1) end
        local premiere = w.load(ID)
        w.advance(0)
        w.db.mode = 'late'
        local appels, mutation = 0, nil
        if action ~= 'effacement' then mutation = { name = 'A', value = 2 } end
        w.store:save(ID, mutation, function() appels = appels + 1 end)
        premiere.alive = false
        local retour = w.load(ID)
        w.db.mode = 'ok'
        w.advance(6000)
        T.equal(appels, 1, 'une seule réponse au demandeur avant livraison')
        T.equal(retour.character and retour.character.value, w.value(ID), 'seul le personnage confirmé est visible')
        w.db:release()
        w.advance(10000)
        T.equal(w.value(ID), mutation and mutation.value, action .. ' tardive réellement appliquée')
        T.equal(retour.character and retour.character.value, w.value(ID), action .. ' tardive visible')
        T.equal(appels, 1, 'aucune double réponse')
    end
end)

test('une validation tardive pendant une autre sauvegarde est réconciliée', function()
    local w = world()
    w.put(ID, { name = 'A', value = 1 }, 1)
    local premiere = w.load(ID)
    w.advance(0)
    w.db.mode = 'late'
    w.store:save(ID, { name = 'A', value = 2 })
    premiere.alive = false
    w.db.mode = 'ok'
    local retour = w.load(ID)
    w.advance(6000)
    T.equal(retour.character.value, 1, 'avant le retour SQL')
    w.db.mode = 'silent'
    w.store:save(ID, { name = 'A', value = 3 })
    w.db.mode = 'ok'
    w.db:release()
    w.advance(6000)
    T.equal(w.value(ID), 2, 'seule la première retouche est validée')
    T.equal(retour.character.value, 2, 'la reprise attend la seconde retouche')
end)

test('une lecture en retard ne masque pas une écriture déjà terminée', function()
    local w = world()
    w.put(ID, { name = 'A', value = 1 }, 5)
    w.load(ID)
    w.advance(0)
    w.db.mode = 'late'
    local second = w.load(ID)
    local held = w.db.held[1]
    w.db.held, w.db.mode = {}, 'ok'
    w.store:save(ID, { name = 'A', value = 2 })
    w.advance(0)
    held.cb(true, { { character_data = J.encode({ name = 'A', value = 1 }), revision = 5 } })
    w.advance(0)
    T.equal(second.character.value, 2, 'dernier état relu')
end)

test('lecture doublée par une écriture', function()
    -- Deux clients du même compte (-cl2) : l'un lit pendant que l'autre écrit.
    local w = world()
    w.put(ID, { name = 'A', value = 1 }, 5)
    w.load(ID)
    w.advance(0)
    w.db.mode = 'late'
    local second = w.load(ID)
    w.store:save(ID, { name = 'A', value = 2 })
    w.db.mode = 'ok'
    local held = w.db.held
    w.db.held = {}
    held[1].cb(true, { { character_data = J.encode({ name = 'A', value = 1 }), revision = 5 } })
    T.equal(second.status, nil, 'la lecture et la sauvegarde ne sont pas encore confirmées')
    w.advance(9000)
    T.equal(second.character.value, 1, 'après expiration la base garde la valeur antérieure')
    local stale = w.load(ID)
    w.db.queue = {}
    w.store:ask('', {}, 1, function() end)
    w.db.queue = {}
    stale.alive = false
    T.equal(w.store.revisions[ID], 6, 'la révision connue ne recule pas')
end)

test('révision connue', function()
    -- Une lecture lente rend une révision plus vieille que la dernière écrite.
    local w = world()
    w.load(ID)
    w.advance(0)
    w.store:save(ID, { name = 'A', value = 1 })
    w.advance(0)
    w.store:save(ID, { name = 'A', value = 2 })
    w.advance(0)
    w.db.mode = 'late'
    w.load(ID)
    local held = w.db.held[1]
    w.db.held, w.db.mode = {}, 'ok'
    held.cb(true, { { character_data = J.encode({ name = 'A', value = 1 }), revision = 1 } })
    w.store:save(ID, { name = 'A', value = 3 })
    w.advance(0)
    T.equal(w.value(ID), 3, 'l\'écriture suivante passe quand même')
end)

test('ne pas dépasser la révision confirmée par un autre serveur', function()
    for _, cas in ipairs({ 'plus récente', 'écriture déjà fermée', 'double collision', 'contenu identique' }) do
        local w, reponses = world(), {}
        w.load(ID)
        w.advance(0)
        w.store:save(ID, { name = 'A', value = 2 }, function(ok) reponses[#reponses+1] = ok end)
        w.put(ID, { name = 'A', value = cas == 'contenu identique' and 2 or 3 }, cas == 'plus récente' and 5 or 1)
        if cas == 'écriture déjà fermée' then w.store:flush() end
        if cas == 'double collision' then
            w.db:run(2)
            w.put(ID, { name = 'A', value = 3 }, 2)
        end
        w.advance(20000)
        local meme = cas == 'contenu identique'
        T.deepEqual(reponses, { meme }, 'confirmation unique ' .. cas)
        T.equal(w.value(ID), meme and 2 or 3, 'préserver la ligne ' .. cas)
        T.equal(w.store.pending[ID], nil, 'libérer la file ' .. cas)
    end
end)

test('sa propre révision doit être lue avant confirmation', function()
    local w = world()
    w.load(ID)
    w.advance(0)
    local reponses = {}
    w.store:save(ID, { name = 'A', value = 2 }, function(ok) reponses[#reponses+1] = ok end)
    w.db.mode = 'silent'
    w.db:run(1)
    T.equal(#reponses, 0, 'un accusé de requête seul ne confirme pas la valeur')
    w.advance(10000)
    T.deepEqual(reponses, { false }, 'sans relecture, annoncer un échec unique')
    w.db.mode = 'ok'
    local retour = w.load(ID)
    w.advance(0)
    T.equal(retour.character.value, 2, 'le retour charge la ligne réellement présente')
end)

test('arrêt', function()
    local w = world()
    w.load(ID)
    w.load(OTHER)
    w.advance(0)
    T.equal(w.store:flush(), 0, 'rien en attente')
    w.db.mode = 'silent'
    w.store:save(ID, { name = 'A', value = 1 })
    w.store:save(OTHER, nil)
    w.db.mode = 'ok'
    T.equal(w.store:flush(), 2, 'deux écritures renvoyées')
    w.db:run()
    T.equal(w.value(ID), 1, 'personnage écrit à l\'arrêt')
    T.equal(w.row(OTHER).revision, 1, 'réinitialisation écrite à l\'arrêt')
    w.advance(9000)
    T.equal(w.row(ID).revision, 1, 'rejouer ne change rien')
end)

-- ---------------------------------------------------------------- Import
test('plan', function()
    local w = world()
    local function plan(raw) return S.planImport(raw, w.deps, w.deps.pause) end
    T.equal(select(2, plan(nil)), 'absent', 'fichier absent')
    T.equal(select(2, plan('')), 'absent', 'fichier vide')
    T.equal(select(2, plan('{"a":')), 'unreadable', 'JSON coupé')
    T.equal(select(2, plan('12')), 'unreadable', 'pas une table')
    T.equal(select(2, plan('{"characters":5}')), 'unreadable', 'personnages pas une table')
    T.equal(select(2, plan(fileOf({ a = { name = 'A' } }))), 'no_valid', 'rien de valable : fichier lisible')
    T.deepEqual(plan('{"characters":[]}'), { entries = {}, rejected = 0 }, 'liste vide : rien à importer')
    T.equal(#plan(J.encode({ [ID] = { name = 'A' } })).entries, 1, 'ancien format sans enveloppe')
    local result = plan(fileOf({
        [ID] = { name = 'A', value = 1 }, ['LICENSE:AA01'] = { name = 'B', value = 2 },
        [OTHER] = { name = 'C', value = 3 }, ['session:1'] = { name = 'D' },
        ['license:ff'] = { name = 'bombe' }, ['license:fe'] = { name = ('x'):rep(500) },
        ['license:fd'] = { value = 3 },
    }))
    T.equal(#result.entries, 2, 'deux personnages valables')
    T.equal(result.rejected, 5, 'cinq rejets comptés')
    for _, entry in ipairs(result.entries) do
        local expected = entry.identifier == ID and 1 or 3
        T.equal(J.decode(entry.payload).value, expected, 'la clé en minuscules gagne')
    end
    T.equal(select(2, plan('[{"name":"A"}]')), 'no_valid', 'liste sans identifiants : fichier lisible')
    local mixed = plan(fileOf({ [ID] = { name = 'A' } }))
    T.equal(mixed.rejected, 0, 'aucun rejet')
    w.pauses = 0
    plan(fileOf({ [ID] = { name = 'A' }, [OTHER] = { name = 'B' }, ['license:aa03'] = { name = 'C' } }))
    T.equal(w.pauses, 1, 'rend la main à chaque lot')
    T.check(S.planImport(fileOf({ [ID] = { name = 'A' }, [OTHER] = { name = 'B' } }), w.deps), 'sans pause')
end)

test('vérification d\'un lot', function()
    local chunk = { { identifier = ID, payload = 'a' }, { identifier = OTHER, payload = 'b' } }
    local function row(identifier, data, revision)
        return { identifier = identifier, character_data = data, revision = revision }
    end
    T.deepEqual(S.verifyChunk(chunk, { row(ID, 'a', 0), row(OTHER, 'b', 0) }),
        { kept = 0, missing = 0, different = 0 }, 'identique')
    T.deepEqual(S.verifyChunk(chunk, { row(ID, 'a', 0) }), { kept = 0, missing = 1, different = 0 }, 'absent')
    T.deepEqual(S.verifyChunk(chunk, { row(ID, 'x', 0), row(OTHER, 'b', 0) }),
        { kept = 0, missing = 0, different = 1 }, 'différent')
    T.deepEqual(S.verifyChunk(chunk, { row(ID, 'x', 1), row(OTHER, nil, 2) }),
        { kept = 2, missing = 0, different = 0 }, 'déjà écrit en jeu')
end)

local FIVE = fileOf({
    ['license:a1'] = { name = 'A', value = 1 }, ['license:a2'] = { name = 'A', value = 2 },
    ['license:a3'] = { name = 'A', value = 3 }, ['license:a4'] = { name = 'A', value = 4 },
    ['license:a5'] = { name = 'A', value = 5 },
})

test('import complet', function()
    local db = DB.new()
    local w = world({ db = db, file = FIVE, start = false })
    w.put('license:a2', { name = 'A', value = 20 }, 6)
    w.put('license:a3', nil, 1)
    w.store:start()
    w.advance(0)
    T.equal(w.value('license:a1'), 1, 'importé')
    T.equal(w.value('license:a5'), 5, 'dernier lot importé')
    T.equal(w.row('license:a1').revision, 0, 'révision 0')
    T.equal(w.value('license:a2'), 20, 'ligne plus récente gardée')
    T.equal(w.row('license:a2').revision, 6, 'révision gardée')
    T.equal(w.value('license:a3'), nil, 'réinitialisation gardée')
    T.deepEqual(db.tables.gf_character_imports['characters.json'],
        { source = 'characters.json', entries = 5, kept = 2, rejected = 0 }, 'marque')
    T.equal(w.store.legacy, nil, 'copie en mémoire libérée')
    T.equal(#w.logs, 1, 'un compte rendu')

    -- Deuxième démarrage : le fichier n'est plus lu, même changé.
    local again = world({ db = db, file = fileOf({ ['license:b1'] = { name = 'Z', value = 1 } }) })
    T.equal(again.row('license:b1'), nil, 'import unique')
    T.equal(again.store.opened, true, 'ouvert sans import')
end)

test('import relancé après coupure', function()
    for cut = 1, 6 do
        local db = DB.new()
        local w = world({ db = db, file = FIVE, start = false })
        w.store:start()
        db:run(cut)
        db.queue = {}
        T.equal(db.tables.gf_character_imports['characters.json'], nil, 'coupure ' .. cut .. ' : pas de marque')
        -- Entre-temps le fichier a changé (retour à l'ancienne version du serveur).
        local changed = FIVE:gsub('"value":1%f[%D]', '"value":11')
        w = world({ db = db, file = changed })
        for i = 1, 5 do
            T.equal(w.value('license:a' .. i), i == 1 and 11 or i, 'coupure ' .. cut .. ' : personnage ' .. i)
        end
        T.check(db.tables.gf_character_imports['characters.json'], 'coupure ' .. cut .. ' : marque posée')
    end
end)

test('import en panne', function()
    for _, mode in ipairs({ 'silent', 'error' }) do
        -- Panne à chaque requête : écriture d'un lot, vérification, marque.
        for step = 1, 7 do
            local db = DB.new()
            local w = world({ db = db, file = FIVE, start = false })
            w.store:start()
            local count, query = 0, db.query
            db.query = function(self, ...)
                count = count + 1
                self.mode = count == step and mode or 'ok'
                return query(self, ...)
            end
            w.advance(30000)
            T.equal(db.tables.gf_character_imports['characters.json'], nil,
                ('%s, étape %d : pas de marque'):format(mode, step))
            local player = w.load('license:a5')
            w.advance(0)
            T.equal(player.character and player.character.value, 5,
                ('%s, étape %d : personnage lu dans le fichier'):format(mode, step))
            w.advance(60000)
            T.check(db.tables.gf_character_imports['characters.json'],
                ('%s, étape %d : import repris seul'):format(mode, step))
            for i = 1, 5 do T.equal(w.value('license:a' .. i), i, 'personnage ' .. i) end
            for _, line in ipairs(w.logs) do
                T.check(not line:find('license', 1, true), 'journal sans identifiant')
            end
        end
    end
end)

test('import mal relu', function()
    for _, spoil in ipairs({
        function(row) row.character_data = row.character_data:sub(1, 5) end,
        function(row, rows) rows[row.identifier] = nil end,
    }) do
        local db = DB.new()
        local w = world({ db = db, file = FIVE, start = false })
        local execute, broken = db.execute, true
        db.execute = function(self, op)
            local result = execute(self, op)
            local rows = self.tables.gf_characters
            if broken and rows['license:a3'] then spoil(rows['license:a3'], rows) end
            return result
        end
        w.store:start()
        w.advance(0)
        T.equal(db.tables.gf_character_imports['characters.json'], nil, 'mal relu : pas de marque')
        local player = w.load('license:a3')
        w.advance(0)
        T.equal(player.character and player.character.value, 3, 'mal relu : le fichier sert')
        broken = false
        w.advance(60000)
        T.check(db.tables.gf_character_imports['characters.json'], 'mal relu : repris et marqué')
        T.equal(w.value('license:a3'), 3, 'mal relu : réparé')
    end
end)

test('import et joueur', function()
    local db = DB.new()
    local w = world({ db = db, file = FIVE, start = false })
    w.store:start()
    db:run(1)
    local known, new = w.load('license:a1'), w.load('license:b9')
    db.queue[1], db.queue[2], db.queue[3] = db.queue[2], db.queue[3], db.queue[1]
    db:run(2)
    T.equal(known.character and known.character.value, 1, 'avant son lot : lu dans le fichier')
    T.equal(new.status, 'ready', 'absent du fichier : prêt')
    T.equal(new.character, nil, 'absent du fichier : sans personnage')
    w.store:save('license:a1', { name = 'A', value = 100 })
    w.advance(0)
    T.equal(w.value('license:a1'), 100, 'sa retouche gagne sur le fichier')
end)

test('ordre des choix', function()
    T.equal(S.choose(nil, nil), nil, 'rien')
    T.equal((S.choose(nil, 'f')), 'f', 'fichier seul')
    T.equal((S.choose({ character_data = 'b', revision = 0 }, 'f')), 'f', 'ligne importée : le fichier fait foi')
    T.equal((S.choose({ character_data = 'b', revision = 0 }, nil)), 'b', 'ligne importée seule')
    T.equal((S.choose({ character_data = 'b', revision = 1 }, 'f')), 'b', 'ligne du jeu : elle gagne')
    T.equal((S.choose({ revision = 2 }, 'f')), nil, 'réinitialisée : le fichier ne ressuscite pas')
    T.equal(select(2, S.choose({ character_data = 'b', revision = '4' }, nil)), 4, 'révision en texte')
end)

test('fichier illisible', function()
    local w = world({ file = '{"characters":{' })
    T.equal(w.store.opened, true, 'ouvert quand même')
    T.equal(next(w.db.tables.gf_character_imports), nil, 'pas de marque')
    T.equal(#w.logs, 1, 'écrit au journal')
    local quiet = world()
    T.equal(#quiet.logs, 0, 'sans fichier : rien au journal')
    T.equal(next(quiet.db.tables.gf_character_imports), nil, 'sans fichier : pas de marque')
end)

-- ---------------------------------------------------------------- Propriétés (V5)
-- Suites d'événements au hasard : connexions, départs, retouches, pannes, lenteurs,
-- arrêts brutaux, relances. À la fin, la base répond : chaque ligne doit valoir la
-- dernière valeur acceptée, ou à défaut celle du fichier.
-- Vrai si `value` (false : réinitialisation) est la valeur d'une révision entre
-- `from` et `to` : une lecture ne peut donner qu'une version écrite, et jamais
-- une version plus ancienne que celle déjà confirmée au début de l'action.
local function possible(attempted, from, to, value)
    for revision = from, to do
        if attempted[revision] == value then return true end
    end
    return false
end

local function scenario(seed)
    math.randomseed(seed)
    local ids, characters = {}, {}
    for i = 1, 5 do
        ids[i] = 'license:c' .. i
        if i <= 3 then characters[ids[i]] = { name = 'F', value = -i } end
    end
    local file = fileOf(characters)
    local db = DB.new()
    -- attempted[id][révision] = valeur demandée (false : réinitialisation),
    -- acked[id] = plus haute révision confirmée par la base.
    local attempted, acked, counter, saves = {}, {}, 0, 0
    for _, id in ipairs(ids) do
        attempted[id] = { [0] = characters[id] and characters[id].value or false }
    end

    local w = world({ db = db, file = file })
    local sessions = {}
    local function checkRevisions(before)
        for id, revision in pairs(before) do
            assert(w.row(id).revision >= revision, 'révision qui recule : ' .. id)
        end
    end

    for _ = 1, 120 do
        local before, floor = {}, {}
        for id, row in pairs(db.tables.gf_characters) do before[id] = row.revision end
        for _, other in ipairs(ids) do floor[other] = acked[other] or 0 end
        local id = ids[math.random(#ids)]
        local session = sessions[id]
        local action = math.random(10)
        if action <= 2 then
            if session then session.alive = false end
            sessions[id] = w.load(id)
        elseif action == 3 and session then
            session.alive = false
            sessions[id] = nil
        elseif action <= 5 and session and session.status == 'ready' then
            counter = counter + 1
            local value = math.random(8) > 1 and counter or nil
            local revision
            assert(w.store:save(id, value and { name = 'A', value = value } or nil, function(confirmed)
                if confirmed then acked[id] = math.max(acked[id] or 0, revision) end
            end), 'écriture refusée')
            revision = w.store.revisions[id]
            attempted[id][revision] = value or false
            saves = saves + 1
        elseif action == 6 then
            db.mode = ({ 'ok', 'ok', 'silent', 'error', 'late' })[math.random(5)]
        elseif action == 7 then
            db:release()
        elseif action == 8 and math.random(4) == 1 then
            -- Arrêt brutal : ce qui n'a pas été confirmé peut être perdu, le reste non.
            db.queue, db.held = {}, {}
            sessions = {}
            w = world({ db = db, file = file })
        else
            w.advance(math.random(6000))
        end
        for _, current in pairs(sessions) do
            if current.alive and current.status == 'ready' and not current.seen then
                current.seen = true
                local value = current.character and current.character.value or false
                local top = w.store.revisions[current.id]
                assert(possible(attempted[current.id], floor[current.id], top, value),
                    ('lu %s pour %s : ni la version confirmée ni une plus récente'):format(
                        tostring(value), current.id))
            end
        end
        checkRevisions(before)
    end

    db.mode = 'ok'
    db:release()
    w.advance(200000)
    assert(db.tables.gf_character_imports['characters.json'], 'import jamais terminé')
    for _, other in ipairs(ids) do
        local row = w.row(other)
        local revision = row and row.revision or 0
        assert(revision >= (acked[other] or 0), 'confirmée puis perdue : ' .. other)
        local value = w.value(other) or false
        assert(attempted[other][revision] == value,
            ('en base %s à la révision %d, attendu %s'):format(tostring(value), revision,
                tostring(attempted[other][revision])))
        assert(w.store.pending[other] == nil, 'écriture jamais close : ' .. other)
    end
    return saves
end

test('propriétés', function()
    local saves = 0
    for seed = 1, 400 do
        local ok, result = pcall(scenario, seed)
        if not ok then error(('graine %d : %s'):format(seed, tostring(result))) end
        saves = saves + result
    end
    T.check(saves > 1000, ('propriétés : assez d\'écritures (%d)'):format(saves))
end)

T.finish('character_store_test')
