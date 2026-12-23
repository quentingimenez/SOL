-- =============================================================================
--  gf_lobby - personnages en base : vrais fichiers serveur dans un faux FiveM.
--  Lancement (depuis la racine du dépôt) : lua5.4 tests/lua/lobby_characters_test.lua
--
--  Les scripts sont ceux de server_scripts, dans l'ordre du fxmanifest. La base
--  est tests/lua/lib/characters_db.lua : elle interprète le SQL du produit et
--  sait tomber en panne. Le temps, les threads et les réponses sont pilotés.
-- =============================================================================

package.path = (os.getenv('GF_ROOT') or '.') .. '/tests/lua/lib/?.lua;' .. package.path
local T = require('assert')
local F = require('fivem')
local J = require('json')
local DB = require('characters_db')

local RESOURCE = 'server-data/resources/[sol]/gf_lobby/'
local FILE = 'data/characters.json'
local TIMEOUT, RETRY = 5000, 5000
-- Profil du forum : sans rapport, et il appelle le réseau au chargement.
local SKIPPED = { ['cfx.lua'] = true, ['cfx_serveur.lua'] = true }

local function serverScripts()
    local file = assert(io.open(F.root() .. '/' .. RESOURCE .. 'fxmanifest.lua', 'r'))
    local text = file:read('a')
    file:close()
    local list = { 'config.lua', 'appearance_schema.lua' }
    for name in text:match('server_scripts%s*(%b{})'):gmatch("'([^']+)'") do
        if name:sub(1, 1) ~= '@' and not SKIPPED[name] then list[#list + 1] = name end
    end
    return list
end

local function compte(src) return ('fivem:%d'):format(300000 + src) end

-- Un serveur neuf. `db` et `files` se passent d'un serveur à l'autre pour
-- simuler un redémarrage.
local function newServer(options)
    options = options or {}
    local s = {
        db = options.db or DB.new(), files = options.files or {},
        online = {}, modes = {}, logs = {}, fileWrites = 0,
        dbReady = options.dbReady ~= false, admin = false,
    }
    local threads, commands = {}, {}
    local identifierOf = options.identifierOf or compte

    local sb
    sb = F.sandbox({
        resource = 'gf_lobby',
        files = s.files,
        exports = {
            gf_core = {
                GetMode = function(_, src) return s.modes[src] end,
                SetMode = function() return true end,
                CountPlayersInMode = function() return 0 end,
                Peut = function() return s.admin end,
            },
            gf_db = require('comptes')({ Pret = function() return s.dbReady end }, identifierOf),
        },
        overrides = {
            print = function(text) s.logs[#s.logs + 1] = tostring(text) end,
            json = { encode = J.encode, decode = J.decode },
            MySQL = {
                query = function(sql, params, cb)
                    s.db:query(sql, params, function(ok, result)
                        if ok then cb(result) else cb(nil, result) end
                    end)
                end,
            },
            SaveResourceFile = function(_, path, content)
                s.fileWrites = s.fileWrites + 1
                s.files[path] = content
                return true
            end,
            CreateThread = function(fn) threads[#threads + 1] = coroutine.create(fn) end,
            Wait = function() coroutine.yield() end,
            GetConvar = function(_, default) return default end,
            GetResourceState = function(name)
                return name == 'gf_db' and 'started' or 'stopped'
            end,
            IsPlayerAceAllowed = function() return s.admin end,
            SetPlayerRoutingBucket = function() end,
            GetNumPlayerIndices = function() return 0 end,
            GetPlayers = function()
                local list = {}
                for src in pairs(s.online) do list[#list + 1] = tostring(src) end
                table.sort(list)
                return list
            end,
            GetPlayerName = function(src) return s.online[tonumber(src)] and ('Joueur%d'):format(src) or nil end,
            GetPlayerIdentifiers = function(src) return { 'ip:0.0.0.0', 'license:ab' .. src, identifierOf(src) } end,
            RegisterCommand = function(name, fn) commands[name] = fn end,
        },
    })
    s.sb = sb
    sb:load('server-data/resources/[sol]/gf_db/visites.lua')
    for _, name in ipairs(serverScripts()) do sb:load(RESOURCE .. name) end

    -- Fait avancer chaque thread jusqu'à son prochain Wait.
    function s.tick()
        for i = 1, #threads do
            if coroutine.status(threads[i]) == 'suspended' then
                assert(coroutine.resume(threads[i]))
            end
        end
    end
    -- Threads et base jusqu'au calme (le temps ne bouge pas).
    function s.settle()
        for _ = 1, 30 do
            s.tick()
            s.db:run()
            sb:advance(0) -- états complets groupés, envoyés au prochain tick
        end
    end
    -- Par pas de 500 ms : un minuteur posé par un autre part à sa vraie heure.
    function s.wait(ms)
        for _ = 1, ms // 500 do
            sb:advance(500)
            s.settle()
        end
    end
    function s.call(name, src, ...)
        sb.env.source = src
        for _, handler in ipairs(sb.events[name] or {}) do handler(...) end
        sb.env.source = nil
    end
    function s.enterMode(src, mode)
        s.online[src] = true
        s.modes[src] = mode
        s.call('gf:modeJoined', src, src, mode)
    end
    function s.join(src)
        s.enterMode(src, 'lobby')
        sb:advance(0) -- état complet envoyé au prochain tick
    end
    function s.drop(src)
        s.online[src], s.modes[src] = nil, nil
        s.call('playerDropped', src, 'quit')
    end
    function s.command(name, src, ...) commands[name](src, { ... }) end
    function s.create(src, payload)
        sb:advance(2500)
        s.call('gf_lobby:createCharacter', src, payload or { gender = 'male', seed = 77, skin = 1 })
    end
    function s.edit(src, skin, gender)
        sb:advance(1500)
        s.call('gf_lobby:updateAppearance', src, { skin = skin, gender = gender, appearance = {} })
    end
    -- Derniers messages reçus par un joueur.
    function s.last(event, src)
        for i = #sb.sent, 1, -1 do
            local message = sb.sent[i]
            if message.nom == event and message.cible == src then return message.args[1] end
        end
        return nil
    end
    function s.me(src)
        local state = s.last('gf_lobby:state', src)
        return state and state.me or {}
    end
    -- Vrai si un état sans personnage a été envoyé : la NUI ouvre alors le créateur
    -- (app.js, applyState), que le joueur soit déjà dans le lobby ou non.
    function s.sawCreator(src)
        for _, message in ipairs(sb.sent) do
            if message.nom == 'gf_lobby:state' and message.cible == src
                and message.args[1].me.character == nil then
                return true
            end
        end
        return false
    end
    function s.row(src) return s.db.tables.gf_characters[identifierOf(src)] end
    function s.stored(src)
        local row = s.row(src)
        return row and row.character_data and J.decode(row.character_data) or nil
    end
    function s.logged(fragment)
        for _, line in ipairs(s.logs) do
            if line:find(fragment, 1, true) then return true end
        end
        return false
    end
    return s
end

-- Un joueur prêt, son personnage créé et écrit en base.
local function withCharacter(src)
    local s = newServer()
    s.settle()
    s.join(src)
    s.settle()
    s.create(src)
    s.settle()
    return s
end

local function character(name, skin)
    return { name = name, gender = 'female', seed = 42, skin = skin or 2, createdAt = 1760000000 }
end

local function legacyFile(characters) return J.encode({ version = 1, characters = characters }) end

local function test(name, fn)
    local ok, err = pcall(fn)
    T.check(ok, name .. ' : ' .. tostring(err))
end

-- ---------------------------------------------------------------- Écriture
test('création', function()
    local s = newServer()
    s.settle()
    s.join(1)
    s.settle()
    T.check(s.sawCreator(1), 'un joueur sans personnage voit le créateur')
    s.create(1)
    s.settle()
    T.equal(s.fileWrites, 0, 'création : aucun fichier réécrit')
    T.equal(s.db.writes, 1, 'création : une seule écriture en base')
    T.equal(s.stored(1) and s.stored(1).seed, 77, 'création : la ligne du joueur porte son personnage')
    T.equal(s.last('gf_lobby:createResult', 1).ok, true, 'création : réponse positive')
    T.equal(s.me(1).character.seed, 77, 'création : personnage dans l\'état envoyé')
end)

test('création : réponse seulement après confirmation de la base', function()
    local s = newServer()
    s.settle()
    s.join(1)
    s.settle()
    s.db.mode = 'late'
    s.create(1)
    T.equal(s.last('gf_lobby:createResult', 1), nil, 'pas de réponse avant la base')
    T.equal(s.me(1).character, nil, 'pas de personnage affiché avant la base')
    s.db.mode = 'ok'
    s.db:release()
    s.settle()
    T.equal(s.last('gf_lobby:createResult', 1).ok, true, 'réponse après la base')
    T.equal(s.me(1).character.seed, 77, 'personnage affiché après la base')
end)

test('création : une seconde demande pendant l\'écriture est refusée', function()
    local s = newServer()
    s.settle()
    s.join(1)
    s.settle()
    s.db.mode = 'late'
    s.create(1)
    s.create(1)
    T.equal(s.last('gf_lobby:createResult', 1).ok, false, 'seconde demande : refusée tout de suite')
    s.db.mode = 'ok'
    s.db:release()
    s.settle()
    T.equal(s.last('gf_lobby:createResult', 1).ok, true, 'la première est confirmée')
    T.equal(s.stored(1).seed, 77, 'une seule écriture')
end)

test('création : base muette, refusée et rien en base', function()
    local s = newServer()
    s.settle()
    s.join(1)
    s.settle()
    s.db.mode = 'silent'
    s.create(1)
    s.wait(TIMEOUT)
    T.equal(s.last('gf_lobby:createResult', 1).ok, false, 'pas confirmée dans le délai : refusée')
    T.equal(s.me(1).character, nil, 'pas de personnage affiché')
    T.equal(s.row(1), nil, 'rien en base')
    s.db.mode = 'ok'
    s.create(1)
    s.settle()
    T.equal(s.last('gf_lobby:createResult', 1).ok, true, 'nouvel essai accepté au retour de la base')
    T.equal(s.stored(1).seed, 77, 'nouvel essai enregistré')
end)

test('retouche', function()
    local s = withCharacter(1)
    s.join(2)
    s.settle()
    s.create(2)
    s.settle()
    local before = s.row(2).character_data
    local writes = s.db.writes
    s.edit(1, 4, 'female')
    s.settle()
    T.equal(s.db.writes, writes + 1, 'retouche : une seule écriture')
    T.equal(s.stored(1).skin, 4, 'retouche : carnation enregistrée')
    T.equal(s.stored(1).gender, 'female', 'retouche : genre enregistré (ADR 0007)')
    T.equal(s.stored(1).seed, 77, 'retouche : la seed ne change pas')
    T.equal(s.row(2).character_data, before, 'retouche : la ligne d\'un autre joueur ne bouge pas')
    T.equal(s.fileWrites, 0, 'retouche : aucun fichier réécrit')
end)

test('reconnexion', function()
    local s = withCharacter(1)
    s.drop(1)
    s.join(1)
    s.settle()
    T.equal(s.me(1).character.seed, 77, 'reconnexion : personnage relu en base')
end)

test('date forgée', function()
    -- Un client peut envoyer un nombre infini : il rendrait le JSON illisible.
    for _, value in ipairs({ math.huge, -math.huge, 0 / 0, -5, 1e18 }) do
        local s = newServer()
        s.settle()
        s.join(1)
        s.settle()
        s.create(1, { gender = 'male', seed = 5, skin = 0, createdAt = value })
        s.settle()
        local stored = s.stored(1)
        T.check(stored and stored.createdAt >= 0 and stored.createdAt <= 4294967295,
            ('date forgée %s : ligne lisible et bornée'):format(tostring(value)))
    end
end)

test('aucun personnage sans compte Cfx', function()
    local s = newServer({ identifierOf = function(src) return 'ip:10.0.0.' .. src end })
    s.settle()
    s.join(1)
    s.create(1)
    s.settle()
    T.equal(s.last('gf_lobby:state', 1), nil, 'sans Cfx aucun état de session')
    T.equal(s.last('gf_lobby:createResult', 1), nil, 'sans Cfx aucun personnage')
    T.equal(s.db.writes + s.db.reads, 1, 'sans identifiant stable : aucune requête pour ce joueur')
end)

-- ---------------------------------------------------------------- Lecture
test('arrivée pendant la lecture', function()
    local s = withCharacter(1)
    s.drop(1)
    s.sb.sent = {}
    s.db.mode = 'late'
    s.join(1)
    s.settle()
    s.call('gf_lobby:requestState', 1)
    T.equal(s.last('gf_lobby:state', 1), nil, 'lecture en cours : aucun état envoyé')
    T.check(not s.sawCreator(1), 'lecture en cours : pas de créateur')
    s.create(1)
    T.equal(s.last('gf_lobby:createResult', 1), nil, 'lecture en cours : création impossible')
    s.db.mode = 'ok'
    s.db:release()
    s.settle()
    T.equal(s.me(1).inLobby, true, 'réponse reçue : le joueur entre dans le lobby')
    T.equal(s.me(1).character and s.me(1).character.seed, 77, 'réponse reçue : son vrai personnage')
    T.check(not s.sawCreator(1), 'le créateur n\'est jamais apparu')
end)

test('départ pendant la lecture', function()
    local s = withCharacter(1)
    s.drop(1)
    s.db.mode = 'late'
    s.join(1)
    s.drop(1)
    s.sb.sent = {}
    s.db.mode = 'ok'
    s.db:release()
    s.settle()
    T.equal(#s.sb.sent, 0, 'réponse après le départ : rien n\'est envoyé')
    s.wait(20000)
    T.equal(#s.sb.sent, 0, 'réponse après le départ : aucun nouvel essai')
end)

test('changement de mode pendant la lecture', function()
    local s = withCharacter(1)
    s.drop(1)
    s.db.mode = 'late'
    s.join(1)
    s.enterMode(1, 'redzone')
    s.sb.sent = {}
    s.db.mode = 'ok'
    s.db:release()
    s.settle()
    T.equal(s.last('gf_lobby:state', 1), nil, 'parti dans un autre mode : pas ramené au lobby')
    s.join(1)
    T.equal(s.me(1).character and s.me(1).character.seed, 77, 'retour au lobby : personnage déjà lu')
end)

test('aucun numéro de connexion dans le nom de secours', function()
    local s = newServer({ identifierOf = function(src) return compte(src), 'jeton', 876 end })
    s.join(423)
    s.settle()
    s.sb.env.GetPlayerName = function() return nil end
    T.equal(s.sb.env.GfLobbyEtat.nomPersonnage(876), 'Joueur', 'nom de personnage anonyme')
    s.sb.env.GfLobbyEtat.sendState(876)
    s.settle()
    T.equal(s.me(423).name, 'Joueur', 'nom de profil anonyme')
end)

test('joueurs déjà connectés au démarrage de la ressource', function()
    local first = withCharacter(1)
    local s = newServer({ db = first.db })
    s.online[1], s.modes[1] = true, 'lobby'
    s.settle()
    T.equal(s.me(1).character and s.me(1).character.seed, 77, 'redémarrage : personnage relu sans reconnexion')
    T.check(not s.sawCreator(1), 'redémarrage : pas de créateur')
end)

-- ---------------------------------------------------------------- Base en panne
for _, case in ipairs({
    { 'base muette', function(s) s.db.mode = 'silent' end },
    { 'base en erreur', function(s) s.db.mode = 'error' end },
}) do
    test(case[1], function()
        local s = withCharacter(1)
        s.drop(1)
        s.sb.sent = {}
        local before = s.row(1).character_data
        case[2](s)
        s.join(1)
        s.settle()
        s.wait(TIMEOUT)
        T.equal(s.me(1).inLobby, true, case[1] .. ' : le joueur entre quand même')
        T.equal(type(s.me(1).character), 'table', case[1] .. ' : personnage provisoire')
        T.equal(s.me(1).character.name, 'Joueur1', case[1] .. ' : pseudo sur le provisoire')
        T.check(not s.sawCreator(1), case[1] .. ' : pas de créateur')
        T.check((s.last('gf_lobby:notice', 1) or {}).message, case[1] .. ' : le joueur est prévenu')
        s.create(1)
        T.equal(s.last('gf_lobby:createResult', 1).ok, false, case[1] .. ' : création refusée')
        s.edit(1, 3)
        T.equal(s.last('gf_lobby:appearanceResult', 1).ok, false, case[1] .. ' : retouche refusée')
        s.db.mode = 'ok'
        s.wait(RETRY + TIMEOUT)
        T.equal(s.row(1).character_data, before, case[1] .. ' : la ligne n\'a jamais été touchée')
        T.equal(s.me(1).character.seed, 77, case[1] .. ' : le vrai personnage revient seul')
        T.check(not s.sawCreator(1), case[1] .. ' : toujours pas de créateur')
        s.edit(1, 3)
        s.settle()
        T.equal(s.stored(1).skin, 3, case[1] .. ' : retouche possible après le retour')
        T.check(not s.logged('license:') and not s.logged('fivem:'), case[1] .. ' : aucun identifiant dans le journal')
    end)
end

test('base en panne, joueur sans personnage', function()
    local s = newServer()
    s.settle()
    s.db.mode = 'silent'
    s.join(1)
    s.wait(TIMEOUT)
    T.equal(type(s.me(1).character), 'table', 'nouveau joueur, base muette : provisoire')
    s.db.mode = 'ok'
    s.wait(RETRY + TIMEOUT)
    T.equal(s.me(1).character, nil, 'nouveau joueur, base revenue : créateur')
    s.create(1)
    s.settle()
    T.equal(s.stored(1).seed, 77, 'nouveau joueur, base revenue : création enregistrée')
end)

test('schéma jamais prêt', function()
    local s = newServer({ dbReady = false })
    s.settle()
    s.join(1)
    s.wait(TIMEOUT)
    T.equal(type(s.me(1).character), 'table', 'gf_db pas prêt : le joueur entre avec un provisoire')
    T.equal(s.db.writes + s.db.reads, 0, 'gf_db pas prêt : aucune requête')
    s.dbReady = true
    s.settle()
    T.equal(s.me(1).character, nil, 'gf_db prêt : lecture faite, créateur pour un nouveau joueur')
end)

test('ligne illisible', function()
    local s = withCharacter(1)
    s.drop(1)
    s.row(1).character_data = '{"name":'
    s.sb.sent = {}
    s.join(1)
    s.settle()
    T.equal(type(s.me(1).character), 'table', 'ligne illisible : provisoire, joueur pas bloqué')
    T.check(not s.sawCreator(1), 'ligne illisible : pas de créateur')
    s.edit(1, 1)
    s.settle()
    T.equal(s.row(1).character_data, '{"name":', 'ligne illisible : jamais écrasée par le joueur')
    s.command('resetchar', 0, '1')
    s.settle()
    T.equal(s.row(1).character_data, nil, 'ligne illisible : un admin peut la réinitialiser')
    T.equal(s.me(1).character, nil, 'ligne illisible : créateur après réinitialisation')
    s.create(1)
    s.settle()
    T.equal(s.stored(1).seed, 77, 'ligne illisible : nouveau personnage enregistré')
end)

-- ---------------------------------------------------------------- Écriture en échec
test('départ pendant l\'écriture', function()
    local s = withCharacter(1)
    s.db.mode = 'late'
    s.edit(1, 4)
    s.drop(1)
    s.db.mode = 'ok'
    s.join(1)
    T.equal(s.me(1).character and s.me(1).character.skin, 1, 'aucune retouche non confirmée diffusée')
    s.drop(1)
    s.db:release()
    s.settle()
    T.equal(s.stored(1).skin, 4, 'l\'écriture finit après son départ')
    s.join(1)
    s.settle()
    T.equal(s.me(1).character.skin, 4, 'après confirmation il retrouve sa retouche')
    T.equal((s.last('gf_lobby:appearanceResult', 1) or {}).ok, nil, 'la réponse ne part pas vers un joueur parti')
end)

test('resetchar confirmé après départ reste journalisé', function()
    local s = withCharacter(1)
    local trace
    s.sb.env.GetResourceState = function() return 'started' end
    s.sb.env.exports.gf_admin = { PreparerAction = function(_, _, action, cible)
        local nom = s.sb.env.GetPlayerName(cible)
        return function() trace = { action, nom } end
    end }
    s.db.mode = 'late'
    s.command('resetchar', 0, '1')
    s.drop(1)
    s.db:release()
    s.settle()
    T.equal(trace, nil, 'aucune trace de succès avant la relecture')
    T.equal(#s.db.held, 1, 'relecture de la réinitialisation en attente')
    s.db.mode = 'ok'
    s.db:release()
    s.settle()
    T.check(trace and trace[1] == 'resetchar' and trace[2] == 'Joueur1', 'trace de la visite initiale')
end)

for _, route in ipairs({ 1, 9 }) do
    test('resetchar et renouvellement pendant la préparation de la trace ' .. route, function()
        local jetons = { [1] = 'cible', [9] = 'admin' }
        local s = newServer({ identifierOf = function(src) return compte(src), jetons[src], src end })
        s.settle()
        s.join(1)
        s.settle()
        s.create(1)
        s.settle()
        s.online[9], s.admin = true, true
        local preparer, tracer = 0, 0
        s.sb.env.GetResourceState = function() return 'started' end
        s.sb.env.exports.gf_admin = { PreparerAction = function()
            preparer = preparer + 1
            jetons[route] = 'nouvelle'
            return function() tracer = tracer + 1 end
        end }
        s.command('resetchar', 9, '1')
        s.settle()
        T.equal(preparer, 1, 'préparation exécutée')
        T.equal(tracer, 0, 'aucune annonce après remplacement')
        T.equal((s.stored(1) or {}).seed, 77, 'aucune suppression après remplacement')
    end)
end

test('resetchar pendant une panne', function()
    local s = withCharacter(1)
    s.drop(1)
    s.db.mode = 'silent'
    s.join(1)
    s.wait(TIMEOUT)
    T.equal(type(s.me(1).character), 'table', 'base muette : provisoire')
    s.online[9], s.admin = true, true
    s.command('resetchar', 9, '1')
    T.equal(s.last('gf_lobby:notice', 9).level, 'error', 'provisoire : refus expliqué')
    s.db.mode = 'ok'
    s.wait(RETRY + TIMEOUT)
    T.equal(s.stored(1).seed, 77, 'provisoire : ligne intacte')
end)

-- Une écriture envoyée à l'arrêt peut arriver après la première lecture
-- du lobby redémarré. Elle ne doit pas faire confirmer une valeur refusée.
for _,moment in ipairs({'avant', 'après'}) do
    for _,action in ipairs({'retouche','réinitialisation'}) do
        test('redémarrage '..moment..' '..action, function()
            local a = withCharacter(1)
            a.db.mode = 'late'
            a.edit(1, 2)
            a.call('onResourceStop', 1, 'gf_lobby')
            T.equal(#a.db.held, 2, 'ancienne retouche et dernière tentative en attente')
            a.db.mode = 'ok'
            local b = newServer({ db = a.db })
            b.settle()
            b.join(1)
            b.settle()
            T.equal(b.me(1).character.skin, 1, 'lecture avant la fin de la retouche')
            if moment == 'avant' then
                b.db:release()
                b.settle()
                T.equal(b.stored(1).skin, 2, 'ancienne écriture reçue après la lecture')
            end
            if action == 'retouche' then b.edit(1, 3) else b.command('resetchar', 0, '1') end
            b.settle()
            if moment == 'après' then b.db:release() b.settle() end
            local attendu
            if action == 'retouche' then attendu = 3 end
            T.equal((b.me(1).character or {}).skin, attendu, 'validation affichée '..moment..' '..action)
            T.equal((b.stored(1) or {}).skin, attendu, 'données persistées '..moment..' '..action)
            b.drop(1)
            b.join(1)
            b.settle()
            T.equal((b.me(1).character or {}).skin, attendu, 'reconnexion '..moment..' '..action)
        end)
    end
end

-- Un refus crée un trou dans la suite locale des révisions. Une requête
-- envoyée à l'arrêt ne doit pas pouvoir franchir une écriture du nouveau lobby.
for _, panne in ipairs({ 'error', 'silent', 'late' }) do
    for _, action in ipairs({ 'retouche', 'reset' }) do
        test('redémarrage après ' .. panne .. ' et ' .. action, function()
            local a = withCharacter(1)
            a.db.mode = panne
            a.edit(1, 2)
            a.wait(TIMEOUT)
            T.equal(a.last('gf_lobby:appearanceResult', 1).ok, false, 'première panne visible')
            a.db.mode = 'late'
            a.edit(1, 3)
            a.call('onResourceStop', 1, 'gf_lobby')
            T.check(#a.db.held >= 2, 'ancienne écriture encore en transit')
            a.db.mode = 'ok'
            local b = newServer({ db = a.db })
            b.settle()
            b.join(1)
            b.settle()
            T.equal(b.me(1).character.skin, 1, 'apparence relue au démarrage')
            local attendu
            if action == 'retouche' then
                attendu = 4
                b.edit(1, attendu)
            else
                b.command('resetchar', 0, '1')
            end
            b.settle()
            T.equal((b.stored(1) or {}).skin, attendu, 'modification du nouveau lobby')
            b.db:release()
            b.settle()
            T.equal((b.stored(1) or {}).skin, attendu, 'écriture précédente écartée')
            b.drop(1)
            b.join(1)
            b.settle()
            T.equal((b.me(1).character or {}).skin, attendu, 'dernière valeur conservée')
        end)
    end
end

test('arrêt de la ressource', function()
    local s = withCharacter(1)
    s.db.mode = 'silent'
    s.edit(1, 4)
    s.db.mode = 'ok'
    s.call('onResourceStop', nil, 'gf_lobby')
    s.db:run()
    T.equal(s.stored(1).skin, 4, 'arrêt : dernière tentative des écritures en attente')
    T.equal(s.fileWrites, 0, 'arrêt : aucun fichier réécrit')
    s.call('onResourceStop', nil, 'autre')
end)

-- ---------------------------------------------------------------- resetchar
test('resetchar', function()
    local s = withCharacter(1)
    s.command('resetchar', 5, '1')
    s.settle()
    T.equal(s.stored(1).seed, 77, 'resetchar : refusé sans droit admin')
    s.command('resetchar', 0, '1')
    s.settle()
    T.equal(s.me(1).character, nil, 'resetchar : retour au créateur')
    T.check(s.row(1) and s.row(1).character_data == nil, 'resetchar : la ligne reste, vide')
    s.drop(1)
    s.join(1)
    s.settle()
    T.equal(s.me(1).character, nil, 'resetchar : toujours sans personnage après reconnexion')
end)

test('reprise du lobby après réouverture des comptes sans déconnexion', function()
    local visite = 'avant'
    local s = newServer({ identifierOf = function(src) return compte(src), visite, 100 + src end })
    s.settle()
    s.join(1)
    s.settle()
    s.create(1)
    s.settle()
    local ancien = s.last('gf_lobby:state', 1)
    local etat = s.sb.env.GfLobbyEtat
    local initiale = etat.Players[101].partyId
    local lire, pendant = etat.loadCharacter
    etat.loadCharacter = function(src, joueur)
        pendant = joueur.partyId
        lire(src, joueur)
    end
    visite = 'apres'
    etat.Votes[101] = 'carte'
    s.call('gf_db:sessionRouverte', 0, 1, compte(1), visite)
    T.equal((s.last('gf_lobby:matchPrompt', 1) or {}).phase, 'retry', 'confirmation expirée au redémarrage')
    T.equal(etat.Votes[101], nil, 'la nouvelle visite ne reprend pas un vote antérieur')
    T.check(initiale and pendant == initiale, 'l’escouade est disponible dès le premier rappel de lecture')
    s.wait(1000)
    s.call('gf_lobby:requestState', 1)
    s.settle()
    T.check(s.last('gf_lobby:state', 1) ~= ancien, 'le jeton renouvelé donne une nouvelle fiche')
    s.edit(1, 3)
    s.settle()
    T.equal(s.stored(1).skin, 3, 'la visite reconstruite peut modifier son personnage')
end)

test('resetchar par UID croisé avec une adresse de transport', function()
    local s = newServer({ identifierOf = function(src)
        return compte(src), 'a-' .. src, src == 7 and 31 or 7
    end })
    s.settle()
    for _, src in ipairs({ 7,31 }) do
        s.join(src)
        s.settle()
        s.create(src)
        s.settle()
        T.equal(s.stored(src).seed, 77, 'personnage présent')
    end
    s.command('resetchar', 0, '7')
    s.settle()
    T.check(s.stored(7) ~= nil, 'le joueur connecté sur la route 7 garde son personnage')
    T.equal(s.stored(31), nil, 'le joueur d’UID 7 voit son personnage réinitialisé')
end)

test('resetchar pendant la lecture', function()
    local s = withCharacter(1)
    s.drop(1)
    s.db.mode = 'late'
    s.join(1)
    s.online[9], s.admin = true, true
    s.command('resetchar', 9, '1')
    T.equal(s.last('gf_lobby:notice', 9).level, 'error', 'resetchar pendant la lecture : refus expliqué')
    s.db.mode = 'ok'
    s.db:release()
    s.settle()
    T.equal(s.me(1).character.seed, 77, 'resetchar pendant la lecture : personnage intact')
    T.equal(s.stored(1).seed, 77, 'resetchar pendant la lecture : ligne intacte')
end)

-- ---------------------------------------------------------------- Import
local function importFini(s)
    local pret = false
    s.call('gf_db:checkLegacyImport', 0, function() pret = true end)
    return pret
end

test('admission sans fichier historique', function()
    local s = newServer()
    T.check(not importFini(s), 'suspendue au démarrage')
    s.settle()
    T.check(importFini(s), 'ouverte après vérification')
end)

test('import', function()
    local raw = legacyFile({ [compte(1)] = character('Vex'), [compte(2)] = character('Nox', 3), bad = { name = 1 } })
    local files = { [FILE] = raw }
    local s = newServer({ files = files })
    s.settle()
    T.check(importFini(s), 'admission ouverte après la marque')
    T.equal(s.stored(1).name, 'Vex', 'import : premier personnage en base')
    T.equal(s.stored(2).skin, 3, 'import : deuxième personnage en base')
    T.equal(files[FILE], raw, 'import : fichier intact')
    T.equal(s.fileWrites, 0, 'import : aucune écriture de fichier')
    local mark = s.db.tables.gf_character_imports['characters.json']
    T.check(mark and mark.entries == 2 and mark.rejected == 1, 'import : marque posée avec les comptes')
    s.join(1)
    s.settle()
    T.equal(s.me(1).character.name, 'Vex', 'import : le joueur retrouve son personnage')

    -- Réinitialisation, puis redémarrage : le fichier ne ressuscite rien.
    s.command('resetchar', 0, '1')
    s.settle()
    s = newServer({ files = files, db = s.db })
    s.settle()
    s.join(1)
    s.settle()
    T.equal(s.me(1).character, nil, 'import fait : le fichier n\'est plus relu')
end)

test('import interrompu', function()
    local list = {}
    for i = 1, 250 do list[compte(i)] = character('Nom' .. i, i % 5) end
    local files = { [FILE] = legacyFile(list) }
    local s = newServer({ files = files })
    s.tick()
    -- Coupure au milieu : marque lue, puis un lot écrit et vérifié, pas la suite.
    s.db:run(1)
    s.tick()
    s.tick()
    s.tick()
    s.tick()
    s.db:run(2)
    local count = 0
    for _ in pairs(s.db.tables.gf_characters) do count = count + 1 end
    T.equal(count, 100, 'import interrompu : un seul lot écrit')
    T.check(not importFini(s), 'pas de migration de clé à mi-import')
    T.equal(next(s.db.tables.gf_character_imports), nil, 'import interrompu : pas de marque')
    s.db.queue = {}

    local again = newServer({ files = files, db = s.db })
    again.settle()
    count = 0
    for _ in pairs(again.db.tables.gf_characters) do count = count + 1 end
    T.equal(count, 250, 'import relancé : tout est là')
    T.check(again.db.tables.gf_character_imports['characters.json'], 'import relancé : marque posée')
end)

test('import et joueur plus rapide', function()
    -- Le joueur arrive avant l'écriture de son lot, retouche, puis l'import passe.
    local files = { [FILE] = legacyFile({ [compte(1)] = character('Vex', 0) }) }
    local s = newServer({ files = files })
    s.tick()
    s.db:run(1)
    s.db.mode = 'late' -- l'écriture du lot traîne
    for _ = 1, 5 do s.tick() end
    s.db.mode = 'ok'
    s.join(1)
    s.settle()
    T.equal(s.me(1).character and s.me(1).character.name, 'Vex', 'avant son lot : personnage lu dans le fichier')
    T.check(not s.sawCreator(1), 'avant son lot : pas de créateur')
    s.edit(1, 4)
    s.settle()
    s.db:release()
    s.settle()
    T.equal(s.stored(1).skin, 4, 'la retouche n\'est pas écrasée par le fichier')
    T.check(s.db.tables.gf_character_imports['characters.json'], 'import terminé malgré la retouche')
end)

test('fichier illisible', function()
    -- Un personnage peut se trouver dans le fichier : pas de créateur à sa place.
    local files = { [FILE] = '{"version":1,"characters":{' }
    local s = newServer({ files = files })
    s.settle()
    s.join(1)
    s.settle()
    T.equal(s.me(1).inLobby, true, 'fichier illisible : le joueur n\'est pas bloqué')
    T.equal(type(s.me(1).character), 'table', 'fichier illisible : provisoire')
    T.check(not s.sawCreator(1), 'fichier illisible : pas de créateur')
    s.create(1)
    s.settle()
    T.equal(s.row(1), nil, 'fichier illisible : aucune ligne créée à la place')
    T.equal(next(s.db.tables.gf_character_imports), nil, 'fichier illisible : import non marqué fait')
    T.check(not importFini(s), 'pas de nouvelle admission sans vérifier le fichier')
    T.check(s.logged('illisible'), 'fichier illisible : écrit dans le journal')
    T.equal(files[FILE], '{"version":1,"characters":{', 'fichier illisible : intact')
end)

test('sans fichier', function()
    local s = newServer()
    s.settle()
    T.equal(next(s.db.tables.gf_character_imports), nil, 'sans fichier : rien n\'est marqué (volume oublié)')
end)

T.finish('lobby_characters_test')
