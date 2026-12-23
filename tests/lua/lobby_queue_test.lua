-- =============================================================================
--  gf_lobby - tests de la file d'attente (module pur + intégration serveur).
--
--  Lancement (depuis la racine du dépôt) : lua5.4 tests/lua/lobby_queue_test.lua
--  La racine est calculée comme dans tests/lua/lobby_nui_callbacks_test.lua
--  (GF_ROOT ou debug.getinfo du script).
--
--  Les deux premières parties testent queue.lua sans FiveM. La dernière charge
--  config.lua, queue.lua puis server.lua TELS QUELS dans un environnement bac à
--  sable : toutes les natives et exports sont des fausses pilotées par le test.
-- =============================================================================

local function repoRoot()
    local override = os.getenv('GF_ROOT')
    if override and override ~= '' then return override end
    local info = debug.getinfo(1, 'S')
    local path = info and info.source and info.source:sub(1, 1) == '@' and info.source:sub(2) or ''
    path = path:gsub('\\', '/')
    local prefix = path:match('^(.*)/tests/lua/[^/]+%.lua$')
    if prefix and prefix ~= '' then return prefix end
    return '.'
end

local RESOURCE = repoRoot() .. '/server-data/resources/[sol]/gf_lobby/'

local passed, failed = 0, 0

local function check(name, fn)
    local ok, err = pcall(fn)
    if ok then
        passed = passed + 1
        print(('ok      %s'):format(name))
    else
        failed = failed + 1
        print(('ECHEC   %s\n        %s'):format(name, tostring(err)))
    end
end

local function equal(expected, actual, message)
    if expected ~= actual then
        error(('%s : attendu %s, obtenu %s'):format(message, tostring(expected), tostring(actual)), 2)
    end
end

local function contains(text, fragment, message)
    if type(text) ~= 'string' or not text:find(fragment, 1, true) then
        error(('%s : "%s" absent de %s'):format(message, fragment, tostring(text)), 2)
    end
end

-- ---------------------------------------------------------------------------
--  Chargement du module pur dans son propre environnement.
-- ---------------------------------------------------------------------------

local function loadQueue()
    local env = setmetatable({}, { __index = _G })
    local chunk = assert(loadfile(RESOURCE .. 'queue.lua', 't', env))
    chunk()
    return assert(env.LobbyQueue, 'LobbyQueue non défini')
end

local Q = loadQueue()

local function partiesSimples()
    return {
        [1] = { id = 1, members = { 1, 2 } },
        [2] = { id = 2, members = { 3 } },
        [3] = { id = 3, members = { 4, 5, 6 }, launching = true },
    }
end

local function tousEligibles()
    return function() return true end
end

check('join, leave et has sur une file vide', function()
    local q = Q.new()
    equal(false, Q.has(q, 1), 'has avant join')
    equal(true, Q.join(q, 1, 'attack'), 'join')
    equal(true, Q.has(q, 1), 'has après join')
    equal('attack', q.entries[1].mode, 'mode enregistré')
    equal(true, Q.leave(q, 1), 'leave')
    equal(false, Q.leave(q, 1), 'leave répété')
    equal(false, Q.has(q, 1), 'has après leave')
    -- Une réinscription reprend un nouvel ordre : on inscrit l'escouade 2
    -- entre le départ et le retour de l'escouade 1.
    local q2 = Q.new()
    Q.join(q2, 1)
    Q.leave(q2, 1)
    Q.join(q2, 2)
    Q.join(q2, 1)
    assert(q2.entries[1].order > q2.entries[2].order, 'nouvel ordre après réinscription')
    local ready = Q.ready(q2, { [1] = { members = { 1 } }, [2] = { members = { 2 } } }, tousEligibles())
    equal(2, #ready, 'deux escouades prêtes')
    equal(2, ready[1].partyId, 'escouade 2 garde son rang')
    equal(1, ready[2].partyId, 'escouade 1 réinscrite en dernier')
end)

check('un join en double ne change pas l ordre', function()
    local q = Q.new()
    Q.join(q, 1)
    Q.join(q, 2)
    local before = q.entries[1].order
    equal(false, Q.join(q, 1), 'join en double refusé')
    equal(before, q.entries[1].order, 'ordre inchangé')
    Q.join(q, 1)
    equal(before, q.entries[1].order, 'ordre toujours inchangé')
end)

check('ready exige tous les membres éligibles', function()
    local q = Q.new()
    Q.join(q, 1)
    Q.join(q, 2)
    local parties = partiesSimples()
    local eligible = function(src) return src ~= 2 end
    local ready = Q.ready(q, parties, eligible)
    equal(1, #ready, 'ready taille')
    equal(2, ready[1].partyId, 'seule l escouade 2 est prête')
end)

check('ready exclut une escouade en lancement', function()
    local q = Q.new()
    Q.join(q, 1)
    Q.join(q, 2)
    Q.join(q, 3)
    local ready = Q.ready(q, partiesSimples(), tousEligibles())
    equal(2, #ready, 'ready exclut launching')
    equal(1, ready[1].partyId, 'première escouade')
    equal(2, ready[2].partyId, 'deuxième escouade')
end)

check('ready purge une escouade disparue', function()
    local q = Q.new()
    Q.join(q, 1)
    Q.join(q, 99)
    local ready = Q.ready(q, partiesSimples(), tousEligibles())
    equal(1, #ready, 'ready après purge')
    equal(false, Q.has(q, 99), 'entrée obsolète retirée')
end)

check('ready respecte l ordre FIFO', function()
    local q = Q.new()
    Q.join(q, 3)
    Q.join(q, 1)
    Q.join(q, 2)
    -- Trois escouades sans drapeau launching : toutes doivent être prêtes.
    local parties = {
        [1] = { id = 1, members = { 1, 2 } },
        [2] = { id = 2, members = { 3 } },
        [3] = { id = 3, members = { 4 } },
    }
    local ready = Q.ready(q, parties, tousEligibles())
    equal(3, #ready, 'trois escouades prêtes')
    equal(3, ready[1].partyId, 'première inscrite')
    equal(1, ready[2].partyId, 'deuxième inscrite')
    equal(2, ready[3].partyId, 'troisième inscrite')
end)

check('ready renvoie une copie des membres', function()
    local q = Q.new()
    Q.join(q, 1)
    local parties = partiesSimples()
    local ready = Q.ready(q, parties, tousEligibles())
    equal(1, #ready, 'une escouade')
    equal(1, ready[1].members[1], 'membre copié')
    ready[1].members[1] = 999
    ready[1].partyId = 999
    equal(1, parties[1].members[1], 'parties non modifiées')
    local again = Q.ready(q, parties, tousEligibles())
    equal(1, again[1].partyId, 'file non modifiée')
end)

check('count ignore les escouades lancées et inéligibles', function()
    local q = Q.new()
    Q.join(q, 1)
    Q.join(q, 2)
    Q.join(q, 3)
    equal(3, Q.count(q, partiesSimples(), tousEligibles()), 'toutes prêtes')
    equal(1, Q.count(q, partiesSimples(), function(src) return src ~= 2 end), 'membre 2 exclu')
end)

check('pick : trois exemples de la spécification', function()
    local function squad(id, count)
        local members = {}
        for i = 1, count do members[i] = id * 100 + i end
        return { partyId = id, members = members }
    end
    local list = { squad(1, 3), squad(2, 2), squad(3, 4) }
    -- Exemple 1 : tailles 2 puis 2, min 2 max 3 -> seule la première tient.
    local ex1 = Q.pick({ squad(1, 2), squad(2, 2) }, 2, 3)
    assert(ex1, 'exemple 1 : pick doit renvoyer une liste')
    equal(1, #ex1, 'exemple 1 : une seule escouade')
    equal(1, ex1[1].partyId, 'exemple 1 : première escouade retenue')
    -- Exemple 2 : tailles 3 puis 1, min 4 max 4 -> les deux.
    local ex2 = Q.pick({ squad(1, 3), squad(2, 1) }, 4, 4)
    assert(ex2, 'exemple 2 : pick doit renvoyer une liste')
    equal(2, #ex2, 'exemple 2 : deux escouades')
    equal(1, ex2[1].partyId, 'exemple 2 : première escouade')
    equal(2, ex2[2].partyId, 'exemple 2 : deuxième escouade')
    -- Exemple 3 : une escouade de 1, min 2 -> nil.
    equal(nil, Q.pick({ squad(1, 1) }, 2, 10), 'exemple 3 : pick sous le seuil')
    -- Cas supplémentaire : sous le seuil (total 3+2+4 = 9 < 10).
    equal(nil, Q.pick(list, 10, 10), 'pick sous le seuil')
    -- Plafond : on garde les escouades entières qui tiennent.
    local chosen = Q.pick(list, 4, 6)
    assert(chosen, 'pick doit renvoyer une liste')
    equal(2, #chosen, 'deux escouades choisies')
    equal(1, chosen[1].partyId, 'première escouade')
    equal(2, chosen[2].partyId, 'deuxième escouade')
    -- Une escouade trop grosse est sautée, pas coupée.
    local chosen2 = Q.pick({ squad(1, 4), squad(2, 2) }, 2, 3)
    assert(chosen2, 'pick doit renvoyer une liste')
    equal(1, #chosen2, 'grosse escouade sautée')
    equal(2, chosen2[1].partyId, 'deuxième escouade retenue')
end)

check('pick ne coupe jamais une escouade ni sa liste', function()
    local list = {
        { partyId = 1, members = { 10, 11 } },
        { partyId = 2, members = { 20, 21 } },
    }
    local copy = {
        { partyId = 1, members = { 10, 11 } },
        { partyId = 2, members = { 20, 21 } },
    }
    local chosen = Q.pick(list, 4, 5)
    assert(chosen, 'pick doit renvoyer une liste')
    equal(2, #chosen, 'deux escouades entières')
    equal(2, #chosen[1].members, 'première escouade entière')
    equal(2, #chosen[2].members, 'deuxième escouade entière')
    equal(2, #list, 'liste d entrée intacte')
    equal(10, list[1].members[1], 'membres d entrée intacts')
    equal(20, copy[2].members[1], 'référence d entrée inchangée')
    equal(nil, Q.pick(nil, 1, 2), 'pick sur liste nil')
end)

-- ---------------------------------------------------------------------------
--  Environnement bac à sable pour server.lua.
-- ---------------------------------------------------------------------------

local function newServer()
    local env = {}
    local online = {}          -- [src] = true
    local states = {}          -- [src] = dernier gf_lobby:state
    local notices = {}         -- [src] = liste de messages
    local launching = {}       -- liste de { target, data }
    local timers = {}          -- liste de { ms, fn } SetTimeout
    local threads = {}         -- liste de coroutines CreateThread
    local setModeCalls = {}    -- liste de { src, mode }
    -- Journal commun : SetMode et RegisterSquads y sont consignés dans l'ordre
    -- d'appel, ce qui permet de vérifier que l'enregistrement précède le
    -- lancement des escouades.
    local journal = {}         -- liste de { kind, ... }
    local clock = 0            -- horloge GetGameTimer
    local canJoin = true
    local modes = {}           -- mode simulé par joueur dans gf_core
    local netHandlers = {}
    local eventHandlers = {}
    local logs = {}
    -- exports(name, fn) enregistre les exports dynamiques du serveur (par
    -- exemple ForceLaunchQueue), tout en gardant l'accès par champ pour les
    -- exports statiques gf_core / gf_attack.
    local registeredExports = {}
    -- Vote de carte : choix exposés par gf_attack et appels à SetNextMap.
    local mapChoices = {
        { id = 'a', name = 'Alpha' },
        { id = 'b', name = 'Bravo' },
    }
    local setNextMapCalls = {}
    local randomFn = nil

    env.print = function(...)
        local parts = {}
        for i = 1, select('#', ...) do parts[#parts + 1] = tostring((select(i, ...))) end
        logs[#logs + 1] = table.concat(parts, ' ')
    end
    env.source = nil

    env.GetCurrentResourceName = function() return 'gf_lobby' end
    env.GetConvar = function(_name, default) return default end
    env.GetResourceState = function() return 'started' end
    env.LoadResourceFile = function() return nil end
    env.SaveResourceFile = function() return true end
    env.IsPlayerAceAllowed = function() return false end
    env.GetPlayerRoutingBucket = function() return 0 end
    env.SetPlayerRoutingBucket = function() return nil end
    env.GetGameTimer = function() return clock end
    -- math.random pilotable par les scénarios d'égalité ; les autres fonctions
    -- math restent accessibles via _G.math.
    env.math = setmetatable({
        random = function(n)
            if randomFn then return randomFn(n) end
            return 1
        end,
    }, { __index = _G.math })
    env.GetPlayers = function()
        local list = {}
        for src in pairs(online) do list[#list + 1] = tostring(src) end
        table.sort(list)
        return list
    end
    env.GetNumPlayerIndices = function() return #env.GetPlayers() end
    env.GetPlayerName = function(src)
        if online[tonumber(src)] then return ('Joueur%d'):format(tonumber(src)) end
        return nil
    end
    env.GetPlayerIdentifiers = function(src)
        return { 'license:test' .. tostring(src) }
    end
    env.json = dofile(repoRoot() .. '/tests/lua/lib/json.lua')
    env.MySQL = dofile(repoRoot() .. '/tests/lua/lib/characters_db.lua').immediate()

    env.RegisterNetEvent = function(name, handler)
        if type(name) == 'function' and handler == nil then
            -- RegisterNetEvent peut être appelé avec un seul argument.
            return
        end
        netHandlers[name] = handler
    end
    env.AddEventHandler = function(name, handler) eventHandlers[name] = handler end
    env.RegisterCommand = function() return nil end

    env.CreateThread = function(fn)
        threads[#threads + 1] = coroutine.create(fn)
    end
    env.Wait = function() return coroutine.yield() end
    env.SetTimeout = function(ms, fn)
        timers[#timers + 1] = { ms = ms, fn = fn }
    end

    env.exports = setmetatable({
        gf_core = {
            GetMode = function(_self, src) return modes[tonumber(src)] end,
            SetMode = function(self, src, mode)
                modes[tonumber(src)] = mode
                local call = { src = tonumber(src), mode = mode }
                setModeCalls[#setModeCalls + 1] = call
                journal[#journal + 1] = { kind = 'SetMode', call = call }
                return true
            end,
            CountPlayersInMode = function() return 0 end,
        },
        gf_db = dofile('tests/lua/lib/comptes.lua')({ Pret = function() return true end }),
        gf_attack = {
            CanJoin = function() return canJoin end,
            RegisterSquads = function(self, escouades, force, cle)
                local call = { escouades = escouades, force = force, cle = cle }
                journal[#journal + 1] = { kind = 'RegisterSquads', call = call }
                return true
            end,
            GetMapChoices = function() return mapChoices end,
            SetNextMap = function(_self, id)
                local call = { id = id }
                setNextMapCalls[#setNextMapCalls + 1] = call
                journal[#journal + 1] = { kind = 'SetNextMap', call = call }
                return true
            end,
        },
    }, {
        __call = function(_self, name, fn)
            registeredExports[name] = fn
        end,
    })

    -- Comme msgpack : un message déjà parti ne change plus.
    local function copy(value)
        if type(value) ~= 'table' then return value end
        local out = {}
        for k, v in pairs(value) do out[k] = copy(v) end
        return out
    end

    local dialogues, invitations = {}, {}
    env.TriggerClientEvent = function(name, target, data)
        if name == 'gf_lobby:invite' then invitations[target] = copy(data) end
        if name == 'gf_lobby:matchPrompt' then dialogues[target] = copy(data) end
        if name == 'gf_lobby:state' then
            states[target] = copy(data)
        elseif name == 'gf_lobby:queue' then
            -- Le client complète son état (file_client.lua).
            if states[target] then states[target].queue = copy(data).queue or nil end
        elseif name == 'gf_lobby:notice' then
            notices[target] = notices[target] or {}
            notices[target][#notices[target] + 1] = data and data.message or ''
        elseif name == 'gf_lobby:launching' then
            launching[#launching + 1] = { target = target, data = data }
        end
    end

    setmetatable(env, { __index = _G })

    assert(loadfile(RESOURCE .. '../gf_db/visites.lua', 't', env))()
    for _, file in ipairs({
        'config.lua', 'config_serveur.lua',
        'queue.lua',
        'diffusion.lua',
        'etat.lua',
        'character_store.lua',
        'characters.lua',
        'fichier.lua',
        'escouade.lua',
        'lancement.lua',
        'server.lua',
    }) do
        local chunk = assert(loadfile(RESOURCE .. file, 't', env))
        chunk()
    end

    env.Config.Matchmaking.readySeconds = 0
    -- Fait avancer chaque coroutine d'un pas (jusqu'au premier Wait).
    local function tick()
        for i = 1, #threads do
            local co = threads[i]
            if coroutine.status(co) ~= 'dead' then
                local ok, err = coroutine.resume(co)
                if not ok then error('thread: ' .. tostring(err), 2) end
            end
        end
    end

    local function flushTimers()
        local pending = timers
        timers = {}
        for _, timer in ipairs(pending) do timer.fn() end
    end

    -- Laisse passer l'intervalle de diffusion : les envois regroupés partent,
    -- les minuteries plus longues (lancement, invitations) restent en attente.
    local function laisserDiffuser()
        local i = 1
        while timers[i] do
            if timers[i].ms <= env.Config.QueueBroadcastMs then
                table.remove(timers, i).fn()
                i = 1
            else
                i = i + 1
            end
        end
    end

    local function callNet(name, src, ...)
        env.source = src
        local handler = assert(netHandlers[name], 'handler net absent: ' .. name)
        handler(...)
        env.source = nil
    end

    local function callEvent(name, ...)
        local handler = assert(eventHandlers[name], 'handler event absent: ' .. name)
        handler(...)
    end

    local function makePlayer(src)
        online[src] = true
        -- Le joueur entre d'abord dans le lobby, puis crée son personnage.
        callEvent('gf:modeJoined', src, 'lobby')
        clock = clock + 3000  -- cooldown de création (2 s) et de mode (1 s)
        callNet('gf_lobby:createCharacter', src, {
            name = 'Alpha', gender = 'male', seed = 123, skin = 0,
        })
        clock = clock + 2000
    end

    local function stateOf(src)
        laisserDiffuser()
        return assert(states[src], 'aucun state pour ' .. tostring(src))
    end

    local function queueOf(src)
        return assert(stateOf(src).queue, 'aucun état de file pour ' .. tostring(src))
    end

    local function partyOf(src)
        return assert(stateOf(src).party, 'aucune escouade pour ' .. tostring(src))
    end

    local function noticesOf(src)
        return notices[src] or {}
    end

    local function lastNotice(src)
        local list = noticesOf(src)
        return list[#list] or ''
    end

    local function setModeCount()
        return #setModeCalls
    end

    local function setModeFor(src, mode)
        for _, call in ipairs(setModeCalls) do
            if call.src == src and call.mode == mode then return true end
        end
        return false
    end

    local function launchingCount()
        return #launching
    end

    -- Amorçage : les deux threads créés au chargement avancent jusqu'à Wait(500).
    tick()

    return {
        env = env, tick = tick, flushTimers = flushTimers, dialogues = dialogues,
        accepter = function(route, partyId)
            local offre = assert(invitations[route], 'invitation effectivement reçue')
            callNet('gf_lobby:respondInvite', route, { partyId = partyId, inviteId = offre.inviteId, accept = true })
        end,
        callNet = callNet, callEvent = callEvent, makePlayer = makePlayer,
        stateOf = stateOf, queueOf = queueOf, partyOf = partyOf,
        noticesOf = noticesOf, lastNotice = lastNotice,
        setModeCount = setModeCount, setModeFor = setModeFor,
        journal = journal,
        registerCalls = function()
            local calls = {}
            for _, entry in ipairs(journal) do
                if entry.kind == 'RegisterSquads' then
                    calls[#calls + 1] = entry.call
                end
            end
            return calls
        end,
        firstSetModeIndex = function()
            for i, entry in ipairs(journal) do
                if entry.kind == 'SetMode' then return i end
            end
            return nil
        end,
        launchingCount = launchingCount, logs = logs,
        setNextMapCalls = setNextMapCalls,
        journalIndex = function(kind)
            for i, entry in ipairs(journal) do
                if entry.kind == kind then return i end
            end
            return nil
        end,
        changerMode = function(src, mode) callEvent('gf:modeJoined', src, mode) end,
        setRandom = function(fn) randomFn = fn end,
        -- 600 ms pour passer l'anti-spam de 500 ms du vote.
        vote = function(src, id)
            clock = clock + 600
            callNet('gf_lobby:voteMap', src, { id = id })
        end,
        advance = function(ms) clock = clock + ms end,
        setCanJoin = function(value) canJoin = value end,
        clearModes = function()
            for src in pairs(modes) do modes[src] = nil end
        end,
        play = function(src, mode)
            clock = clock + 2000
            callNet('gf_lobby:play', src, { mode = mode })
        end,
        cancel = function(src)
            callNet('gf_lobby:selectMode', src, { mode = 'attack', cancel = true })
        end,
        threshold = function()
            tick()
            flushTimers()
        end,
        min = function(value) env.Config.Matchmaking.attackMin = value end,
        max = function(value) env.Config.Matchmaking.attackMax = value end,
        forceLaunch = function(maxPlayers, admin, cle)
            local fn = assert(registeredExports.ForceLaunchQueue, 'export ForceLaunchQueue absent')
            return fn(maxPlayers, admin, cle)
        end,
    }
end

-- ---------------------------------------------------------------------------
--  Scénarios d'intégration : a à h.
-- ---------------------------------------------------------------------------

check('un seul relevé de noms pour toute une diffusion de dix membres', function()
    local s = newServer()
    s.env.os = { time = function() return s.env.GetGameTimer() // 1000 end }
    s.makePlayer(1)
    local id = s.partyOf(1).id
    for i = 2, 10 do
        s.makePlayer(i)
        s.callNet('gf_lobby:invite', 1, { id = i })
        s.accepter(i, id)
        equal(i, s.partyOf(1).size, 'membre ajouté')
    end
    local appels, versions, prefixe = 0, 0, 'Test'
    s.env.GetConvar = function(nom, defaut)
        if nom ~= 'gf_build_sha' then return defaut end
        versions = versions + 1
        return prefixe
    end
    s.env.GetPlayerName = function(src)
        appels = appels + 1
        return prefixe .. src
    end
    s.callNet('gf_lobby:selectMode', 1, { mode = 'redzone' })
    for i = 1, 10 do
        local state = s.stateOf(i)
        equal('redzone', state.party.selectedMode, 'nouvel état reçu')
        equal('Test', state.build, 'version de la diffusion')
        equal('Test' .. i, state.me.name, 'pseudo de chacun')
        equal(true, state.party.members[i].isSelf, 'position de chacun')
        equal(false, state.party.members[i % 10 + 1].isSelf, 'position des autres')
        equal('Test1', state.party.leaderName, 'chef')
    end
    equal(1, versions, 'une lecture de version par diffusion')
    equal(10, appels, 'une lecture du pseudo par joueur sur la diffusion')
    prefixe = 'Autre'
    s.env.GfLobbyEtat.profil = function(src) if src == 1 then return { pseudo = 'Admin' } end end
    s.advance(2000)
    s.callNet('gf_lobby:selectMode', 1, { mode = 'attack' })
    equal('Autre2', s.partyOf(3).members[2].displayName, 'pseudo relu au changement suivant')
    equal('Autre', s.stateOf(3).build, 'version relue au changement suivant')
    equal('Admin', s.partyOf(3).leaderName, 'pseudo du profil prioritaire')
    equal('Autre1', s.stateOf(1).me.name, 'pseudo FiveM séparé du profil')
end)

check('quitter le lobby pendant une diffusion annule la livraison', function()
    local s = newServer()
    s.makePlayer(1)
    local etat = s.env.GfLobbyEtat
    local groupe = s.partyOf(1).id
    local messages = 0
    local versions = 0
    s.env.GetConvar = function(nom, defaut)
        if nom == 'gf_build_sha' then versions = versions + 1 end
        return defaut
    end
    s.env.TriggerClientEvent = function(nom)
        if nom == 'gf_lobby:state' then messages = messages + 1 end
    end
    etat.broadcastParty(groupe)
    etat.Players[1].inLobby = false
    s.flushTimers()
    equal(0, messages, 'aucun retour tardif du lobby')
    equal(0, versions, 'aucune lecture de version si tout le groupe est parti')
end)

check('file vide sans session : pas de consultation des ressources', function()
    local s = newServer()
    local appels = 0
    s.env.GetResourceState = function() appels = appels + 1 return 'started' end
    for _, delai in ipairs({ 0, 10 }) do
        s.env.Config.Matchmaking.readySeconds = delai
        for _ = 1, 20 do s.tick() end
        equal(0, appels, 'aucune lecture au repos')
    end
    s.makePlayer(1)
    s.play(1, 'attack')
    appels = 0
    s.tick()
    assert(appels > 0, 'reprise immédiate après inscription')
end)

check('file vide avec une confirmation en cours : prévenir le dernier sortant', function()
    local s = newServer()
    s.env.Config.Matchmaking.readySeconds = 10
    s.min(1)
    s.makePlayer(1)
    local phase
    local envoi = s.env.TriggerClientEvent
    s.env.TriggerClientEvent = function(nom, id, data, ...)
        if nom == 'gf_lobby:matchPrompt' and id == 1 then phase = data.phase end
        return envoi(nom, id, data, ...)
    end
    s.play(1, 'attack')
    s.tick()
    equal('found', phase, 'attente de confirmation')
    s.cancel(1)
    s.tick()
    equal('retry', phase, 'confirmation fermée malgré la file vide')
end)

check('F10 : entrée en service puis retour hors file', function()
    local s = newServer()
    s.makePlayer(1)
    s.play(1, 'attack')
    equal(true, s.queueOf(1).joined, 'en file')
    s.changerMode(1, 'staff')
    s.changerMode(1, 'lobby')
    equal(false, s.queueOf(1).joined, 'file quittée')
end)

check('une invitation ne survit pas au départ en partie du chef', function()
    local s = newServer()
    s.makePlayer(1)
    s.makePlayer(2)
    local partie = s.partyOf(1).id
    local avant = s.partyOf(2).id
    s.callNet('gf_lobby:invite', 1, { id = 2 })
    assert(s.env.GfLobbyEtat.Invites[2])
    s.callEvent('gf:modeLeft', 1, 'lobby')
    s.accepter(2, partie)
    equal(avant, s.partyOf(2).id, 'le joueur invité reste dans sa propre escouade')
    equal(nil, s.env.GfLobbyEtat.Invites[2], 'invitation invalidée')
end)

check('la sélection publique utilise les UID, même si les routes sont différentes', function()
    local s = newServer()
    s.env.exports.gf_db = dofile('tests/lua/lib/comptes.lua')({ Pret = function() return true end }, function(src)
        return 'fivem:' .. (99000 + src), 'visite', src + 70000
    end)
    s.makePlayer(1)
    s.makePlayer(2)
    equal(70001, s.stateOf(1).me.id, 'UID du profil')
    s.callNet('gf_lobby:invite', 1, { id = 2 })
    equal(nil, s.env.GfLobbyEtat.Invites[70002], 'une adresse brute est refusée')
    equal(nil, s.env.GfLobbyEtat.Invites[2], 'aucune invitation par adresse')
    s.callNet('gf_lobby:invite', 1, { id = 70002 })
    assert(s.env.GfLobbyEtat.Invites[70002], 'cible par UID')
    s.env.Config.Matchmaking.readySeconds = 10
    equal(0, s.forceLaunch(30, 1), 'lancement refusé sur adresse seule')
    equal(1, s.forceLaunch(30, 70001), 'lancement par UID public')
end)

check('un état en préparation ne suit ni le chef ni un membre sur une adresse réutilisée', function()
    local s, jetons = newServer(), { 'un', 'deux' }
    s.env.exports.gf_db = dofile('tests/lua/lib/comptes.lua')({ Pret = function() return true end }, function(src)
        return 'fivem:' .. (99000 + src), jetons[src], src
    end)
    s.makePlayer(1)
    s.makePlayer(2)
    s.callNet('gf_lobby:invite', 1, { id = 2 })
    local partyId = s.stateOf(1).party.id
    s.accepter(2, partyId)
    equal(2, s.partyOf(1).size, 'escouade formée')
    local M, envois = s.env.GfLobbyEtat, 0
    s.env.TriggerClientEvent = function(nom) if nom == 'gf_lobby:state' then envois = envois + 1 end end
    jetons[1] = 'autre'
    M.sendState(2)
    equal(0, envois, 'pas de chef périmé')
    jetons[1] = 'un'
    local file = M.queueState
    M.queueState = function(src) jetons[2] = 'autre' return file(src) end
    M.sendState(2)
    equal(0, envois, 'visite du destinataire changée en cours de préparation')
    jetons[2] = 'deux'
    M.sendState(1)
    equal(0, envois, 'visite du membre changée pendant la préparation')
end)

check('a. joueur seul : play inscrit sans notice d erreur', function()
    local s = newServer()
    s.makePlayer(1)
    s.play(1, 'attack')
    equal(true, s.queueOf(1).joined, 'joined du joueur 1')
    equal(1, s.queueOf(1).size, 'taille de file')
    for _, message in ipairs(s.noticesOf(1)) do
        if message:find('Aucun joueur', 1, true) then
            error('notice inattendue: ' .. message, 2)
        end
    end
    -- Joueur 2 : lobby, personnage, non inscrit.
    s.makePlayer(2)
    equal(1, s.queueOf(2).size, 'taille vue par le joueur 2')
    equal(false, s.queueOf(2).joined, 'joueur 2 non inscrit')
end)

check('b. un second play ne retire pas l escouade', function()
    local s = newServer()
    s.makePlayer(1)
    local avant = #s.noticesOf(1)
    s.play(1, 'attack')
    s.play(1, 'attack')
    equal(true, s.queueOf(1).joined, 'joined après second play')
    equal(1, s.queueOf(1).size, 'taille après second play')
    equal(avant, #s.noticesOf(1), 'file silencieuse')
end)

check('c1. le chef annule sa recherche', function()
    local s = newServer()
    s.makePlayer(1)
    local avant = #s.noticesOf(1)
    s.play(1, 'attack')
    s.cancel(1)
    equal(false, s.queueOf(1).joined, 'joined après annulation')
    equal(0, s.queueOf(1).size, 'file vide après annulation')
    equal(avant, #s.noticesOf(1), 'file silencieuse')
end)

check('c2. un non-chef ne peut pas annuler', function()
    local s = newServer()
    s.makePlayer(1)
    s.makePlayer(2)
    s.callNet('gf_lobby:invite', 1, { id = 2 })
    local partyId = s.stateOf(1).party.id
    s.accepter(2, partyId)
    equal(2, s.partyOf(1).size, 'escouade 1+2')
    s.play(1, 'attack')
    -- Le joueur 2 est membre, pas chef.
    s.cancel(2)
    contains(s.lastNotice(2), 'Seul le chef', 'erreur de droits')
    equal(true, s.queueOf(1).joined, 'file du chef inchangée')
    equal(2, s.queueOf(1).size, 'taille inchangée')
    s.cancel(1)
    equal(false, s.queueOf(1).joined, 'annulation par le chef')
end)

check('d. escouade 1+2 inscrite ensemble', function()
    local s = newServer()
    s.makePlayer(1)
    s.makePlayer(2)
    s.callNet('gf_lobby:invite', 1, { id = 2 })
    local partyId = s.stateOf(1).party.id
    s.accepter(2, partyId)
    equal(2, s.partyOf(1).size, 'escouade formée')
    equal(2, s.partyOf(2).size, 'escouade formée pour le membre')
    s.play(1, 'attack')
    equal(2, s.queueOf(1).size, 'deux joueurs comptés')
    equal(true, s.queueOf(1).joined, 'chef inscrit')
    equal(true, s.queueOf(2).joined, 'membre inscrit')
end)

check('e. seuil, départ, retour et relancement', function()
    local s = newServer()
    s.min(2)
    s.makePlayer(1)
    s.makePlayer(2)
    s.makePlayer(3)  -- observateur
    s.callNet('gf_lobby:invite', 1, { id = 2 })
    local partyId = s.stateOf(1).party.id
    s.accepter(2, partyId)
    s.play(1, 'attack')

    s.threshold()
    equal(true, s.setModeFor(1, 'attack'), 'SetMode pour 1')
    equal(true, s.setModeFor(2, 'attack'), 'SetMode pour 2')
    equal(2, s.launchingCount(), 'deux événements launching')

    -- Départ des joueurs 1 et 2 vers attack : l'observateur lit la file à 0.
    s.callEvent('gf:modeJoined', 1, 'attack')
    s.callEvent('gf:modeJoined', 2, 'attack')
    equal(0, s.queueOf(3).size, 'file à 0 pour l observateur')

    -- Retour au lobby : seule l’escouade persiste.
    s.callEvent('gf:modeJoined', 1, 'lobby')
    s.callEvent('gf:modeJoined', 2, 'lobby')
    equal(2, s.partyOf(1).size, 'escouade toujours de 2')
    equal(2, s.partyOf(2).size, 'escouade toujours de 2 pour le membre')
    equal(false, s.queueOf(1).joined, 'inscription terminée')
    equal(false, s.queueOf(2).joined, 'inscription terminée pour le membre')
    equal(false, s.partyOf(1).launching, 'drapeau launching libéré pour le chef')
    equal(false, s.partyOf(2).launching, 'drapeau launching libéré pour le membre')

    -- Le mode des joueurs est censé avoir été quitté.
    s.clearModes()
    local beforeModes = s.setModeCount()
    local beforeLaunch = s.launchingCount()
    s.threshold()
    equal(beforeModes, s.setModeCount(), 'aucun départ automatique')
    equal(beforeLaunch, s.launchingCount(), 'aucune nouvelle recherche')
    s.play(1, 'attack')
    s.threshold()
    assert(s.setModeCount() > beforeModes, 'de nouveaux SetMode attendus')
    assert(s.launchingCount() > beforeLaunch, 'un nouvel événement launching attendu')
    equal(true, s.setModeFor(1, 'attack'), 'relancement pour 1')
    equal(true, s.setModeFor(2, 'attack'), 'relancement pour 2')
end)

check('f. CanJoin false bloque le seuil', function()
    local s = newServer()
    s.min(2)
    s.setCanJoin(false)
    s.makePlayer(1)
    s.makePlayer(2)
    s.callNet('gf_lobby:invite', 1, { id = 2 })
    local partyId = s.stateOf(1).party.id
    s.accepter(2, partyId)
    s.play(1, 'attack')
    local beforeModes = s.setModeCount()
    local beforeLaunch = s.launchingCount()
    s.threshold()
    equal(beforeModes, s.setModeCount(), 'aucun SetMode')
    equal(beforeLaunch, s.launchingCount(), 'aucun launching')
end)

check('g. un membre hors lobby n est pas compté ni lancé', function()
    local s = newServer()
    s.min(2)
    s.makePlayer(1)
    s.makePlayer(2)
    s.callNet('gf_lobby:invite', 1, { id = 2 })
    local partyId = s.stateOf(1).party.id
    s.accepter(2, partyId)
    s.play(1, 'attack')
    equal(2, s.queueOf(1).size, 'deux joueurs inscrits')

    -- Le joueur 2 quitte le lobby : l'escouade persiste mais n'est plus prête.
    s.callEvent('gf:modeJoined', 2, 'attack')
    equal(0, s.queueOf(1).size, 'file à 0 pour le joueur 1')
    local beforeModes = s.setModeCount()
    local beforeLaunch = s.launchingCount()
    s.threshold()
    equal(beforeModes, s.setModeCount(), 'aucun SetMode')
    equal(beforeLaunch, s.launchingCount(), 'aucun launching')
end)

check('h. pick ne coupe pas deux escouades de 2', function()
    local s = newServer()
    s.min(2)
    s.max(3)
    s.makePlayer(1)
    s.makePlayer(2)
    s.makePlayer(3)
    s.makePlayer(4)
    -- Première escouade : 1+2.
    s.callNet('gf_lobby:invite', 1, { id = 2 })
    local party1 = s.stateOf(1).party.id
    s.accepter(2, party1)
    -- Deuxième escouade : 3+4.
    s.callNet('gf_lobby:invite', 3, { id = 4 })
    local party2 = s.stateOf(3).party.id
    s.accepter(4, party2)
    s.play(1, 'attack')
    s.play(3, 'attack')
    equal(4, s.queueOf(1).size, 'quatre joueurs dans la file')

    s.threshold()
    equal(true, s.setModeFor(1, 'attack'), 'SetMode pour 1')
    equal(true, s.setModeFor(2, 'attack'), 'SetMode pour 2')
    equal(false, s.setModeFor(3, 'attack'), 'pas de SetMode pour 3')
    equal(false, s.setModeFor(4, 'attack'), 'pas de SetMode pour 4')
    equal(true, s.queueOf(3).joined, 'escouade 2 toujours inscrite')
    equal(2, s.partyOf(3).size, 'escouade 2 intacte')
end)

-- ---------------------------------------------------------------------------
--  Scénarios d'intégration : enregistrement auprès de gf_attack.
-- ---------------------------------------------------------------------------

-- Compare deux listes de membres sans tenir compte de leur ordre.
local function memesMembres(attendu, obtenu)
    if type(obtenu) ~= 'table' or #obtenu ~= #attendu then return false end
    local restants = {}
    for i = 1, #obtenu do restants[i] = obtenu[i] end
    for _, src in ipairs(attendu) do
        local trouve = false
        for i, candidat in ipairs(restants) do
            if candidat == src then
                table.remove(restants, i)
                trouve = true
                break
            end
        end
        if not trouve then return false end
    end
    return #restants == 0
end

-- Compare deux listes d'escouades sans tenir compte de l'ordre des listes ni
-- de celui des membres (la spécification demande une égalité d'ensemble).
local function memesEscouades(attendu, obtenu)
    if type(obtenu) ~= 'table' or #obtenu ~= #attendu then return false end
    local restants = {}
    for i = 1, #obtenu do restants[i] = obtenu[i] end
    for _, squad in ipairs(attendu) do
        local trouve = false
        for i, candidat in ipairs(restants) do
            if memesMembres(squad, candidat) then
                table.remove(restants, i)
                trouve = true
                break
            end
        end
        if not trouve then return false end
    end
    return #restants == 0
end

check('i. RegisterSquads enregistre les deux escouades avant SetMode', function()
    local s = newServer()
    s.min(3)
    s.makePlayer(1)
    s.makePlayer(2)
    s.makePlayer(3)
    -- Escouade {1, 2}.
    s.callNet('gf_lobby:invite', 1, { id = 2 })
    local partyId = s.stateOf(1).party.id
    s.accepter(2, partyId)
    -- Joueur 3 seul dans sa propre escouade.
    s.play(1, 'attack')
    s.play(3, 'attack')
    equal(3, s.queueOf(1).size, 'trois joueurs dans la file')

    s.threshold()

    local registerCalls = s.registerCalls()
    equal(1, #registerCalls, 'un seul appel à RegisterSquads')
    local escouades = registerCalls[1].escouades
    assert(memesEscouades({ { 1, 2 }, { 3 } }, escouades),
        'RegisterSquads doit recevoir les escouades {1,2} et {3}')
    local premierSetMode = s.firstSetModeIndex()
    assert(premierSetMode, 'au moins un SetMode attendu')
    -- RegisterSquads est consigné avant le premier SetMode dans le journal.
    equal('RegisterSquads', s.journal[1].kind, 'RegisterSquads en tête du journal')
    assert(1 < premierSetMode, 'RegisterSquads appelé avant le premier SetMode')
    equal(true, s.setModeFor(1, 'attack'), 'SetMode pour 1')
    equal(true, s.setModeFor(2, 'attack'), 'SetMode pour 2')
    equal(true, s.setModeFor(3, 'attack'), 'SetMode pour 3')
end)

check('j. un RegisterSquads qui échoue laisse les groupes intacts et en attente', function()
    local s = newServer()
    s.min(2)
    -- Remplacement de la méthode du faux export avant le seuil.
    s.env.exports.gf_attack.RegisterSquads = function(_self, _escouades)
        error('panne simulée de gf_attack')
    end
    s.makePlayer(1)
    s.makePlayer(2)
    s.makePlayer(3)
    s.callNet('gf_lobby:invite', 1, { id = 2 })
    local partyId = s.stateOf(1).party.id
    s.accepter(2, partyId)
    s.play(1, 'attack')
    s.play(3, 'attack')

    s.threshold()

    equal(0, s.setModeCount(), 'aucun départ sans confirmation des escouades')
    for i = 1, 3 do
        equal(true, s.queueOf(i).joined, 'priorité conservée')
        equal(false, s.partyOf(i).launching, 'aucune attente bloquée')
    end
end)

-- ---------------------------------------------------------------------------
--  Scénarios d'intégration : export ForceLaunchQueue (lancement forcé).
-- ---------------------------------------------------------------------------

check('k. ForceLaunchQueue lance une escouade solo sous le seuil', function()
    local s = newServer()
    -- attackMin reste à 20 : le lancement forcé ne doit pas en tenir compte.
    equal(20, s.env.Config.Matchmaking.attackMin, 'seuil inchangé')
    s.makePlayer(1)
    s.play(1, 'attack')
    equal(true, s.queueOf(1).joined, 'joueur inscrit')
    equal(1, s.forceLaunch(30), 'ForceLaunchQueue renvoie 1 joueur')

    -- Avant flushTimers : le lancement est en attente.
    equal(-1, s.forceLaunch(30), 'second appel pendant le lancement')

    s.flushTimers()
    equal(true, s.setModeFor(1, 'attack'), 'SetMode pour le joueur 1')
    local registerCalls = s.registerCalls()
    equal(1, #registerCalls, 'un seul appel à RegisterSquads')
    equal(true, registerCalls[1].force, 'essai déclaré avant le premier SetMode')
    assert(memesEscouades({ { 1 } }, registerCalls[1].escouades),
        'RegisterSquads doit recevoir l escouade {1}')
    local premierSetMode = s.firstSetModeIndex()
    assert(premierSetMode, 'au moins un SetMode attendu')
    assert(1 < premierSetMode, 'RegisterSquads appelé avant le premier SetMode')
end)

check('l. ForceLaunchQueue respecte la limite et l ordre FIFO', function()
    local s = newServer()
    s.makePlayer(1)
    s.makePlayer(2)
    s.makePlayer(3)
    s.makePlayer(4)
    -- Première escouade inscrite : 1+2.
    s.callNet('gf_lobby:invite', 1, { id = 2 })
    local party1 = s.stateOf(1).party.id
    s.accepter(2, party1)
    -- Deuxième escouade inscrite : 3+4.
    s.callNet('gf_lobby:invite', 3, { id = 4 })
    local party2 = s.stateOf(3).party.id
    s.accepter(4, party2)
    s.play(1, 'attack')
    s.play(3, 'attack')
    equal(4, s.queueOf(1).size, 'quatre joueurs dans la file')

    -- Limite 3 : la première escouade de 2 tient, la seconde (2 joueurs) ne
    -- tient plus (2+2 > 3) et n'est pas coupée.
    equal(2, s.forceLaunch(3), 'ForceLaunchQueue renvoie 2 joueurs')
    s.flushTimers()

    equal(true, s.setModeFor(1, 'attack'), 'SetMode pour 1')
    equal(true, s.setModeFor(2, 'attack'), 'SetMode pour 2')
    equal(false, s.setModeFor(3, 'attack'), 'pas de SetMode pour 3')
    equal(false, s.setModeFor(4, 'attack'), 'pas de SetMode pour 4')
    local registerCalls = s.registerCalls()
    equal(1, #registerCalls, 'un seul appel à RegisterSquads')
    assert(memesEscouades({ { 1, 2 } }, registerCalls[1].escouades),
        'seule la première escouade est enregistrée')
    equal(true, s.queueOf(3).joined, 'escouade 2 toujours inscrite')
end)

check('m. ForceLaunchQueue sans cible ou limite invalide renvoie 0', function()
    local s = newServer()
    -- File vide : aucune escouade prête.
    equal(0, s.forceLaunch(30), 'file vide')

    s.makePlayer(1)
    s.play(1, 'attack')
    -- Limite absente / nil : pick ne peut pas retenir d'escouade (max = nil).
    equal(0, s.forceLaunch(nil), 'maxPlayers nil')
    -- Limite 0 : rejet explicite avant même la lecture de la file.
    equal(0, s.forceLaunch(0), 'maxPlayers 0')
    equal(0, s.forceLaunch(-1), 'maxPlayers négatif')
    equal(0, s.forceLaunch('abc'), 'maxPlayers non numérique')
    local beforeModes = s.setModeCount()
    s.flushTimers()
    equal(beforeModes, s.setModeCount(), 'aucun SetMode après un retour 0')
end)

local function changerVisite(s, src)
    local joueurs = s.env.GfLobbyEtat.Players
    local copie, base = {}, s.env.exports.gf_db
    for cle, valeur in pairs(joueurs[src]) do copie[cle] = valeur end
    copie.jeton = 'visite renouvelée'
    joueurs[src] = copie
    local session = base.Session
    function base:Session(id)
        if id == src then return copie.identifier, copie.jeton, copie.uid end
        return session(self, id)
    end
end

for _, changement in ipairs({ 'départ', 'remplacement', 'nouveau jeton' }) do
    check('transfert différé après ' .. changement, function()
        local s = newServer()
        s.makePlayer(1)
        s.makePlayer(2)
        s.callNet('gf_lobby:invite', 1, { id = 2 })
        s.accepter(2, s.partyOf(1).id)
        s.play(1, 'attack')
        equal(2, s.forceLaunch(30), 'sélection initiale')
        if changement == 'départ' then
            s.callNet('gf_lobby:leaveParty', 2)
        elseif changement == 'remplacement' then
            s.env.source = 2
            s.callEvent('playerDropped')
            s.env.source = nil
            s.makePlayer(2)
        else
            changerVisite(s, 2)
        end
        s.env.GfLobbyEtat.Votes[2] = 'a'
        s.flushTimers()
        equal(false, s.setModeFor(2, 'attack'), 'aucun transfert du joueur sorti de la sélection')
        equal('a', s.env.GfLobbyEtat.Votes[2], 'un autre vote reste intact')
        for _, call in ipairs(s.registerCalls()) do
            for _, groupe in ipairs(call.escouades) do
                for _, id in ipairs(groupe) do assert(id ~= 2, 'inscription tardive du joueur parti') end
            end
        end
        if changement == 'nouveau jeton' then
            equal(false, s.setModeFor(1, 'attack'), 'une escouade restée groupée ne doit pas être scindée')
        end
    end)
end

check('fermer la confirmation après départ sans toucher à une autre visite', function()
    for _, renouvelle in ipairs({ false, true }) do
        local s = newServer()
        s.env.Config.Matchmaking.readySeconds = 10
        s.min(2)
        s.makePlayer(1)
        s.makePlayer(2)
        s.callNet('gf_lobby:invite', 1, { id = 2 })
        s.accepter(2, s.partyOf(1).id)
        s.play(1, 'attack')
        s.tick()
        equal('found', s.dialogues[2].phase, 'partie trouvée')
        s.callNet('gf_lobby:leaveParty', 2)
        if renouvelle then changerVisite(s, 2) end
        s.dialogues[2] = {}
        s.tick()
        if renouvelle then
            equal(nil, s.dialogues[2].phase, 'aucun envoi vers une autre visite')
        else
            equal('retry', s.dialogues[2].phase, 'fenêtre fermée sur la même visite')
        end
        equal('retry', s.dialogues[1].phase, 'fenêtre fermée sur le chef')
    end
end)

check('annuler et rechercher à nouveau exige une nouvelle confirmation', function()
    local s = newServer()
    s.env.Config.Matchmaking.readySeconds = 10
    s.min(1)
    s.makePlayer(1)
    s.play(1, 'attack')
    s.tick()
    local initial = s.dialogues[1].token
    s.callNet('gf_lobby:acceptMatch', 1, initial)
    s.cancel(1)
    s.play(1, 'attack')
    s.tick()
    equal('retry', s.dialogues[1].phase, 'ancienne confirmation fermée')
    s.tick()
    equal('found', s.dialogues[1].phase, 'nouveau ticket')
    equal(false, s.dialogues[1].accepted, 'aucune confirmation héritée')
    assert(s.dialogues[1].token ~= initial)
end)

check('une confirmation ne peut pas servir après changement de visite', function()
    local s = newServer()
    s.env.Config.Matchmaking.readySeconds = 10
    s.min(1)
    s.env.exports.gf_attack.PrepareMatch = function() return true end
    s.makePlayer(1)
    s.play(1, 'attack')
    s.tick()
    s.callNet('gf_lobby:acceptMatch', 1, 1)
    s.tick()
    changerVisite(s, 1)
    s.callNet('gf_lobby:voteMap', 1, { token = 1, id = 'a' })
    equal(nil, s.env.GfLobbyEtat.Votes[1], 'vote de la visite précédente refusé')
    s.advance(20000)
    s.tick()
    equal(0, s.setModeCount(), 'nouvelle confirmation nécessaire')
end)

check('n. l escouade revient hors file après un lancement forcé et un retour lobby', function()
    local s = newServer()
    s.makePlayer(1)
    s.makePlayer(2)
    s.callNet('gf_lobby:invite', 1, { id = 2 })
    local partyId = s.stateOf(1).party.id
    s.accepter(2, partyId)
    s.play(1, 'attack')
    equal(2, s.forceLaunch(30), 'deux joueurs lancés')
    s.flushTimers()
    equal(true, s.setModeFor(1, 'attack'), 'SetMode pour 1')
    equal(true, s.setModeFor(2, 'attack'), 'SetMode pour 2')

    -- Départ vers attack puis retour au lobby, comme dans le scénario e.
    s.callEvent('gf:modeJoined', 1, 'attack')
    s.callEvent('gf:modeJoined', 2, 'attack')
    s.callEvent('gf:modeJoined', 1, 'lobby')
    s.callEvent('gf:modeJoined', 2, 'lobby')

    equal(false, s.queueOf(1).joined, 'inscription terminée pour le chef')
    equal(false, s.queueOf(2).joined, 'inscription terminée pour le membre')
    equal(0, s.queueOf(1).size, 'aucun joueur remis en file')
    equal(2, s.partyOf(1).size, 'escouade toujours de 2')
    equal(false, s.partyOf(1).launching, 'drapeau launching libéré')
    -- Un second lancement forcé est de nouveau possible.
    s.clearModes()
    equal(0, s.forceLaunch(30), 'file vide au retour')
    s.play(1, 'attack')
    equal(2, s.forceLaunch(30), 'relancement possible après inscription')
end)

-- ---------------------------------------------------------------------------
--  Partie F.1 : dépouillement pur (LobbyQueue.tally) et vote de carte.
-- ---------------------------------------------------------------------------

-- Nombre de voix d'une carte dans un état de file ; -1 si la carte est absente
-- de la liste envoyée au client.
local function mapVotes(queue, id)
    for _, map in ipairs(queue.maps or {}) do
        if map.id == id then return map.votes end
    end
    return -1
end

local choicesVote = {
    { id = 'a', name = 'Alpha' },
    { id = 'b', name = 'Bravo' },
}

check('o. tally : majorité simple', function()
    local winner, counts = Q.tally(
        { [1] = 'a', [2] = 'b', [3] = 'a' }, { 1, 2, 3 }, choicesVote,
        function(_n) return 1 end
    )
    equal('a', winner, 'gagnant')
    equal(2, counts.a, 'voix pour a')
    equal(1, counts.b, 'voix pour b')
end)

check('p. tally : égalité départagée par l ordre des choix', function()
    local winner, counts = Q.tally(
        { [1] = 'a', [2] = 'b' }, { 1, 2 }, choicesVote,
        function(_n) return 2 end
    )
    equal('b', winner, 'gagnant en égalité')
    equal(1, counts.a, 'voix pour a')
    equal(1, counts.b, 'voix pour b')
end)

check('q. tally : aucun vote donne un gagnant nil', function()
    local winner, counts = Q.tally({}, {}, choicesVote, function(_n) return 1 end)
    equal(nil, winner, 'gagnant sans vote')
    equal(nil, next(counts), 'comptes vides')
end)

check('r. tally : votes hors liste ou id inconnu ignorés', function()
    local votes = { [1] = 'a', [2] = 'b', [4] = 'a', [5] = 'z' }
    local voters = { 1, 2 }
    local winner1, counts1 = Q.tally(votes, voters, choicesVote, function(_n) return 1 end)
    equal('a', winner1, 'gagnant avec tirage 1')
    equal(1, counts1.a, 'voix pour a')
    equal(1, counts1.b, 'voix pour b')
    equal(nil, counts1.z, 'id inconnu non compté')
    local winner2 = Q.tally(votes, voters, choicesVote, function(_n) return 2 end)
    equal('b', winner2, 'gagnant avec tirage 2')
end)

check('s. tally : fonction pure (votes et voters inchangés)', function()
    local votes = { [1] = 'a', [2] = 'b', [4] = 'a', [5] = 'z' }
    local voters = { 1, 2 }
    Q.tally(votes, voters, choicesVote, function(_n) return 1 end)
    equal('a', votes[1], 'votes[1] inchangé')
    equal(2, #voters, 'voters inchangé')
end)

check('t. tally : sans fonction aléatoire, premier candidat gagne', function()
    local winner, counts = Q.tally({ [1] = 'a', [2] = 'b' }, { 1, 2 }, choicesVote)
    equal('a', winner, 'gagnant par défaut en égalité')
    equal(1, counts.a, 'voix pour a')
    equal(1, counts.b, 'voix pour b')
end)

check('t2. summary : joueurs et escouades prêts, voix de tous les inscrits éligibles', function()
    local q = Q.new()
    Q.join(q, 1)
    Q.join(q, 2)
    Q.join(q, 3)
    Q.join(q, 5)
    Q.join(q, 99) -- escouade disparue : ignorée
    local parties = {
        [1] = { id = 1, members = { 1, 2 } },
        [2] = { id = 2, members = { 3 } },
        [3] = { id = 3, members = { 4, 5 } },
        [4] = { id = 4, members = { 6 } },
        [5] = { id = 5, members = { 7 }, launching = true },
    }
    -- 5 est absent : l'escouade 3 n'est pas prête mais 4 vote quand même.
    local eligible = function(src) return src ~= 5 end
    local votes = { [1] = 'a', [3] = 'b', [4] = 'a', [5] = 'b', [6] = 'a', [2] = 'z' }
    local size, nombre, counts = Q.summary(q, parties, eligible, votes, choicesVote)
    equal(3, size, 'joueurs prêts')
    equal(2, nombre, 'escouades prêtes')
    equal(2, counts.a, 'voix pour a : 1 et 4')
    equal(1, counts.b, 'voix pour b : 3 seulement')
    equal(nil, counts.z, 'carte inconnue non comptée')
    equal('b', votes[5], 'votes inchangés')
    local vide, aucune, rien = Q.summary(Q.new(), {}, eligible, {}, choicesVote)
    equal(0, vide, 'file vide')
    equal(0, aucune, 'aucune escouade')
    equal(nil, next(rien), 'aucune voix')
end)

check('u. vote : un joueur non inscrit reçoit une erreur', function()
    local s = newServer()
    s.makePlayer(1)
    s.vote(1, 'a')
    equal('Inscris ton escouade dans la file pour voter.', s.lastNotice(1), 'notice d erreur exacte')
    equal(false, s.queueOf(1).joined, 'joueur toujours non inscrit')
    equal(0, mapVotes(s.queueOf(1), 'a'), 'aucune voix pour a')
    equal(0, mapVotes(s.queueOf(1), 'b'), 'aucune voix pour b')
    equal(nil, s.queueOf(1).myVote, 'aucun vote personnel')
end)

check('v. vote : deux joueurs inscrits votent pour des cartes distinctes', function()
    local s = newServer()
    s.makePlayer(1)
    s.makePlayer(2)
    s.callNet('gf_lobby:invite', 1, { id = 2 })
    local partyId = s.stateOf(1).party.id
    s.accepter(2, partyId)
    s.play(1, 'attack')
    s.vote(1, 'a')
    s.vote(2, 'b')
    equal(1, mapVotes(s.queueOf(1), 'a'), 'voix pour a')
    equal(1, mapVotes(s.queueOf(1), 'b'), 'voix pour b')
    equal('a', s.queueOf(1).myVote, 'vote du joueur 1')
    equal('b', s.queueOf(2).myVote, 'vote du joueur 2')
end)

check('w. vote : revoter la même carte retire le vote, id inconnu refusé', function()
    local s = newServer()
    s.makePlayer(1)
    s.makePlayer(2)
    s.callNet('gf_lobby:invite', 1, { id = 2 })
    local partyId = s.stateOf(1).party.id
    s.accepter(2, partyId)
    s.play(1, 'attack')
    s.vote(1, 'a')
    s.vote(2, 'b')

    s.vote(1, 'a')
    equal(nil, s.queueOf(1).myVote, 'vote du joueur 1 retiré')
    equal(0, mapVotes(s.queueOf(1), 'a'), 'voix pour a après retrait')
    equal(1, mapVotes(s.queueOf(1), 'b'), 'voix pour b après retrait')

    s.vote(1, 'z')
    contains(s.lastNotice(1), 'Carte inconnue.', 'notice d id inconnu')
    equal(nil, s.queueOf(1).myVote, 'vote du joueur 1 toujours nil')
    equal(0, mapVotes(s.queueOf(1), 'a'), 'voix pour a inchangée')
    equal(1, mapVotes(s.queueOf(1), 'b'), 'voix pour b inchangée')
end)

check('x. lancement : SetNextMap avant l enregistrement et le premier SetMode', function()
    local s = newServer()
    s.min(2)
    s.makePlayer(1)
    s.makePlayer(2)
    s.makePlayer(3)
    s.callNet('gf_lobby:invite', 1, { id = 2 })
    local partyId = s.stateOf(1).party.id
    s.accepter(2, partyId)
    s.play(1, 'attack')
    s.play(3, 'attack')
    s.vote(1, 'a')
    s.vote(2, 'a')
    s.vote(3, 'b')
    equal(2, mapVotes(s.queueOf(1), 'a'), 'deux voix pour a avant seuil')
    equal(1, mapVotes(s.queueOf(1), 'b'), 'une voix pour b avant seuil')

    s.threshold()

    equal(1, #s.setNextMapCalls, 'un seul appel à SetNextMap')
    equal('a', s.setNextMapCalls[1].id, 'carte gagnante')
    local setNextMapIndex = s.journalIndex('SetNextMap')
    assert(setNextMapIndex, 'SetNextMap doit figurer au journal')
    local registerIndex = s.journalIndex('RegisterSquads')
    assert(registerIndex, 'RegisterSquads doit figurer au journal')
    local firstSetMode = s.firstSetModeIndex()
    assert(firstSetMode, 'au moins un SetMode attendu')
    assert(setNextMapIndex < registerIndex, 'SetNextMap avant RegisterSquads')
    assert(setNextMapIndex < firstSetMode, 'SetNextMap avant le premier SetMode')

    equal(true, s.setModeFor(1, 'attack'), 'SetMode pour 1')
    equal(true, s.setModeFor(2, 'attack'), 'SetMode pour 2')
    equal(true, s.setModeFor(3, 'attack'), 'SetMode pour 3')

    equal(nil, s.queueOf(1).myVote, 'votes vidés pour 1')
    equal(nil, s.queueOf(2).myVote, 'votes vidés pour 2')
    equal(nil, s.queueOf(3).myVote, 'votes vidés pour 3')
    equal(0, mapVotes(s.queueOf(1), 'a'), 'carte a à 0 après lancement')
    equal(0, mapVotes(s.queueOf(1), 'b'), 'carte b à 0 après lancement')
    for _, src in ipairs({ 1, 2, 3 }) do
        contains(s.lastNotice(src), 'Carte choisie : Alpha (2 vote(s)).',
            ('notice de carte envoyée à %d'):format(src))
    end
end)

check('y. égalité : le gagnant suit math.random', function()
    local function equalVote(randomValue)
        local s = newServer()
        s.min(2)
        s.makePlayer(1)
        s.makePlayer(2)
        s.callNet('gf_lobby:invite', 1, { id = 2 })
        local partyId = s.stateOf(1).party.id
        s.accepter(2, partyId)
        s.play(1, 'attack')
        s.vote(1, 'a')
        s.vote(2, 'b')
        s.setRandom(function(_n) return randomValue end)
        s.threshold()
        return s
    end

    local first = equalVote(1)
    equal(1, #first.setNextMapCalls, 'un seul appel sur le premier serveur')
    equal('a', first.setNextMapCalls[1].id, 'tirage 1 donne a')

    local second = equalVote(2)
    equal(1, #second.setNextMapCalls, 'un seul appel sur le second serveur')
    equal('b', second.setNextMapCalls[1].id, 'tirage 2 donne b')
end)

check('z. aucun vote : SetNextMap jamais appelé mais escouades enregistrées', function()
    local s = newServer()
    s.min(2)
    s.makePlayer(1)
    s.makePlayer(2)
    s.callNet('gf_lobby:invite', 1, { id = 2 })
    local partyId = s.stateOf(1).party.id
    s.accepter(2, partyId)
    s.play(1, 'attack')
    s.threshold()
    equal(0, #s.setNextMapCalls, 'aucun appel à SetNextMap')
    equal(nil, s.journalIndex('SetNextMap'), 'aucune trace de SetNextMap')
    equal(1, #s.registerCalls(), 'RegisterSquads toujours appelé')
end)

check('aa. annulation par le chef : votes de l escouade effacés', function()
    local s = newServer()
    s.min(20)
    s.makePlayer(1)
    s.makePlayer(2)
    s.callNet('gf_lobby:invite', 1, { id = 2 })
    local partyId = s.stateOf(1).party.id
    s.accepter(2, partyId)
    s.play(1, 'attack')
    s.vote(1, 'a')
    s.vote(2, 'b')
    equal(1, mapVotes(s.queueOf(1), 'a'), 'voix pour a avant annulation')
    equal(1, mapVotes(s.queueOf(1), 'b'), 'voix pour b avant annulation')

    s.cancel(1)
    equal(false, s.queueOf(1).joined, 'chef retiré de la file')
    equal(nil, s.queueOf(1).myVote, 'vote du chef effacé')
    equal(nil, s.queueOf(2).myVote, 'vote du membre effacé')
    equal(0, mapVotes(s.queueOf(1), 'a'), 'carte a à 0 après annulation')
    equal(0, mapVotes(s.queueOf(1), 'b'), 'carte b à 0 après annulation')
end)

check('personnage sans nom : le pseudo FiveM est affiché partout', function()
    local s = newServer()
    s.makePlayer(1)
    -- Le nom envoyé par le client est ignoré : plus de champ nom dans l'éditeur.
    equal('Joueur1', s.stateOf(1).me.character.name, 'nom du personnage = pseudo FiveM')
    equal('Joueur1', s.partyOf(1).members[1].displayName, 'escouade : pseudo FiveM')
    equal('Joueur1', s.partyOf(1).leaderName, 'chef : pseudo FiveM')
    equal('Joueur1', s.stateOf(1).me.displayName, 'profil : nom affiché transmis à la page')
    -- Profil Steam ou Discord trouvé (cfx_serveur.lua) : son pseudo est affiché.
    local profil = { source = 'steam', pseudo = 'NomSteam' }
    s.env.GfLobbyEtat.profil = function(src) if src == 1 then return profil end end
    equal('NomSteam', s.env.GfLobbyEtat.displayNameOf(1), 'nom affiché : pseudo Steam ou Discord')
    profil = { source = 'steam' }
    equal('Joueur1', s.env.GfLobbyEtat.displayNameOf(1), 'profil sans pseudo : pseudo FiveM')
end)

check('Domination : file indépendante, douze confirmations et vote Nuketown',function()
    local s=newServer()
    s.env.Config.Matchmaking.readySeconds=10
    local resultat
    s.env.exports.gf_domination={PrepareMatch=function(_,groupes,carte)
        assert(#groupes==12)
        resultat=carte
        return true
    end}
    for i=1,31 do s.makePlayer(i) end
    for i=1,19 do s.play(i,'attack') end
    for i=20,30 do s.play(i,'domination') end
    s.tick()
    s.play(31,'domination')
    s.tick()
    for i=20,31 do s.callNet('gf_lobby:acceptMatch',i,1) end
    s.tick()
    s.callNet('gf_lobby:voteMap',20,{token=1,id='nuketown'})
    equal('nuketown',s.env.GfLobbyEtat.Votes[20],'vote Domination')
    s.advance(10000)
    s.tick()
    equal('nuketown',resultat,'carte choisie')
    equal(12,s.setModeCount(),'seuls les joueurs Domination sont transférés')
end)

check('un essai direct prend toute l’escouade du staff et confirme sa demande', function()
    local s=newServer()
    for i=1,3 do s.makePlayer(i) end
    s.callNet('gf_lobby:invite',1,{id=2})
    s.accepter(2, s.partyOf(1).id)
    s.play(3,'attack')
    local total = s.forceLaunch(2,1,'essai-7')
    equal(2,total,'les deux membres prioritaires')
    local second,traite=s.forceLaunch(30,1,'essai-8')
    equal(-1,second,'un lancement à la fois')
    equal(true,traite,'aucun repli en solo pendant le transfert')
    s.flushTimers()
    local appel=s.registerCalls()[1] or {}
    equal('essai-7',appel.cle,'même demande à la confirmation')
    assert(memesEscouades({{1,2}},appel.escouades))
    equal(true,s.queueOf(3).joined,'priorité du suivant retenue')
end)

check('Domination immédiate relève du mode réservé, sans lancement Attaque différé', function()
    local s = newServer()
    s.makePlayer(1)
    s.play(1,'domination')
    s.env.exports.gf_domination = { PrepareMatch = function(_, _, carte, force)
        return carte == 'nuketown' and force == true
    end }
    local total, traite = s.forceLaunch(30, 1)
    equal(1, total, 'essai Domination')
    equal(true, traite, 'ne pas basculer le staff en Attaque après 2,5 s')
end)

check('Domination : lancement solo du staff depuis la bonne file',function()
    local s=newServer()
    s.env.Config.Matchmaking.readySeconds=10
    s.makePlayer(1)
    s.play(1,'domination')
    local resultat
    s.env.exports.gf_domination={PrepareMatch=function(_,groupes,carte,force)
        assert(force and groupes[1][1]==1)
        resultat=carte
        return true
    end}
    equal(1,s.forceLaunch(30,1),'un joueur en test')
    s.callNet('gf_lobby:acceptMatch',1,1)
    s.advance(10000)
    s.tick()
    s.advance(10000)
    s.tick()
    equal('nuketown',resultat,'test staff')
end)

check('les cartes reprennent les bornes du serveur indépendamment du mode en file', function()
    local s = newServer()
    local cfg = s.env.Config.Matchmaking
    cfg.dominationMin, cfg.dominationMax = 14, 18
    cfg.attackMin, cfg.attackMax = 22, 27
    s.makePlayer(1)
    local modes = {}
    for _, mode in ipairs(s.stateOf(1).modes) do modes[mode.id] = mode end
    equal(14, modes.domination.queueMin, 'seuil Domination')
    equal(18, modes.domination.queueMax, 'plafond Domination')
    equal(22, modes.attack.queueMin, 'seuil Attaque')
    equal(27, modes.attack.queueMax, 'plafond Attaque')
    equal(nil, modes.redzone.queueMin, 'entrée directe en Redzone')
end)

check('la zone de Redzone garde son rayon pendant la partie', function()
    local s = newServer()
    s.makePlayer(1)
    for _, mode in ipairs(s.stateOf(1).modes) do
        if mode.id == 'redzone' then
            return contains(mode.description, 'rayon fixe', 'règle de Redzone')
        end
    end
    error('Redzone absente')
end)

check('deux escouades sans vote utilisent une des propositions, le reste du lobby attend', function()
    local s = newServer()
    s.env.Config.Matchmaking.readySeconds = 10
    s.min(2)
    for i = 1, 3 do s.makePlayer(i) end
    local resultat
    s.env.exports.gf_attack.PrepareMatch = function(_, groupes, carte, force)
        assert(not force and #groupes == 2)
        resultat = carte
        return true
    end
    for i = 1, 2 do s.play(i, 'attack') end
    s.tick()
    for i = 1, 2 do s.callNet('gf_lobby:acceptMatch', i, s.dialogues[i].token) end
    s.tick()
    local propositions = s.dialogues[1]
    equal('vote', propositions.phase, 'scrutin ouvert')
    s.advance(10000)
    s.tick()
    local presente = false
    for _, carte in ipairs(propositions.maps) do
        if carte.id == resultat then presente = true end
    end
    assert(presente and resultat, 'carte tirée parmi les propositions')
    equal(2, s.setModeCount(), 'deux participants')
    equal(false, s.setModeFor(3, 'attack'), 'aucune inscription implicite')
end)

check('confirmation, retardataire, vote isolé et majorité', function()
    local s = newServer()
    s.env.Config.Matchmaking.readySeconds = 10
    local winner
    s.env.exports.gf_attack.PrepareMatch = function(_, groupes, carte)
        winner = carte
        return #groupes == 21
    end
    for i=1,21 do s.makePlayer(i) end
    for i=1,20 do s.play(i,'attack') end
    s.tick()
    s.callNet('gf_lobby:voteMap',1,{token=1,id='a'})
    equal(nil, s.env.GfLobbyEtat.Votes[1], 'vote avant confirmation refusé')
    s.play(21,'attack')
    s.tick()
    for i=1,20 do s.callNet('gf_lobby:acceptMatch',i,1) end
    s.tick()
    equal(0,s.launchingCount(),'attente du dernier')
    s.callNet('gf_lobby:acceptMatch',21,1)
    s.tick()
    s.callNet('gf_lobby:voteMap',1,{token=1,id='b'})
    s.callNet('gf_lobby:voteMap',2,{token=1,id='b'})
    s.callNet('gf_lobby:voteMap',3,{token=1,id='a'})
    s.advance(9999)
    s.tick()
    equal(nil,winner,'dix secondes pleines')
    s.advance(1)
    s.tick()
    equal('b',winner,'majorité')
    equal(21,s.setModeCount(),'21 participants')
end)

for _, absent in ipairs({1, 2}) do
    check('une confirmation manquante conserve l’escouade entière, absent ' .. absent, function()
        local s = newServer()
        s.env.Config.Matchmaking.readySeconds = 10
        s.min(3)
        for i = 1, 3 do s.makePlayer(i) end
        local partyId = s.partyOf(1).id
        s.callNet('gf_lobby:invite', 1, { id = 2 })
        s.accepter(2, partyId)
        s.play(1,'attack')
        s.play(3,'attack')
        s.tick()
        for i = 1, 3 do
            if i ~= absent then s.callNet('gf_lobby:acceptMatch', i, 1) end
        end
        s.advance(10000)
        s.tick()
        equal(0,s.setModeCount(),'aucun transfert incomplet')
        for i = 1, 2 do
            equal(partyId, s.partyOf(i).id, 'même escouade')
            equal(2, s.partyOf(i).size, 'toujours ensemble')
            equal(false, s.queueOf(i).joined, 'réinscription du chef requise')
            equal('afk', s.dialogues[i].phase, 'délai expliqué')
        end
        equal(true,s.queueOf(3).joined,'priorité du groupe prêt inchangée')
        s.play(1,'attack')
        s.tick()
        equal(3, s.dialogues[1].total, 'le groupe revient entier')
    end)
end

check('AFK retiré sans perdre les joueurs prêts', function()
    local s = newServer()
    s.env.Config.Matchmaking.readySeconds = 10
    s.min(2)
    for i=1,2 do s.makePlayer(i) s.play(i,'attack') end
    s.tick()
    s.callNet('gf_lobby:acceptMatch',1,1)
    s.callNet('gf_lobby:acceptMatch',2,0)
    s.advance(10000)
    s.tick()
    equal(true,s.queueOf(1).joined,'priorité conservée')
    equal(false,s.queueOf(2).joined,'ticket périmé ignoré')
    equal(0,s.setModeCount(),'aucun lancement')
end)

check('startround solo depuis le lobby, confirmation et vote complets', function()
    local s = newServer()
    s.env.Config.Matchmaking.readySeconds = 10
    s.makePlayer(1)
    local resultat
    s.env.exports.gf_attack.PrepareMatch = function(_, groupes, carte, force)
        assert(force and groupes[1][1] == 1)
        resultat = carte
        return true
    end
    equal(1, s.forceLaunch(30, 1), 'admin non inscrit inclus')
    s.callNet('gf_lobby:acceptMatch',1,1)
    s.advance(9999)
    s.tick()
    s.callNet('gf_lobby:voteMap',1,{token=1,id='a'})
    equal(nil,s.env.GfLobbyEtat.Votes[1],'vote encore fermé')
    s.advance(1)
    s.tick()
    s.callNet('gf_lobby:voteMap',1,{token=1,id='b'})
    s.advance(9999)
    s.tick()
    equal(0,s.setModeCount(),'attente du dépouillement')
    s.advance(1)
    s.tick()
    equal('b',resultat,'choix de la carte solo')
    equal(1,s.setModeCount(),'admin lancé')
    s.callEvent('gf:modeJoined', 1, 'attack')
    s.callEvent('gf:modeJoined', 1, 'lobby')
    equal(false,s.queueOf(1).joined,'admin de retour hors file')
end)

-- L'UID public peut coïncider avec la route d'un autre joueur.
local function serveurVisites()
    local s, comptes = newServer(), { [7] = 31, [31] = 7, [2] = 81234 }
    local visites, paquet = {}, {}
    local function session(route)
        local uid = comptes[route]
        if uid then return 'fivem:' .. (99000 + uid), visites[route] or ('passage-' .. uid), uid end
    end
    s.env.exports.gf_db = dofile('tests/lua/lib/comptes.lua')({ Pret = function() return true end }, session)
    s.seaux = {}
    s.env.SetPlayerRoutingBucket = function(route, numero) s.seaux[route] = numero end
    local emettre = s.env.TriggerClientEvent
    s.env.TriggerClientEvent = function(nom, route, data)
        assert(comptes[route] ~= nil, 'envoi hors visite active vers ' .. tostring(route))
        paquet[#paquet+1] = { nom = nom, route = route, data = data }
        emettre(nom, route, data)
    end
    function s.dernier(nom, route)
        for i = #paquet, 1, -1 do
            local r = paquet[i]
            if nom == r.nom and route == r.route then return r.data end
        end
    end
    function s.moteur(nom, route, ...)
        s.env.source = route
        s.callEvent(nom, ...)
        s.env.source = nil
    end
    function s.renouveler(route, uid, jeton, reprise)
        comptes[route], visites[route] = uid, jeton
        if reprise then
            local compte = session(route)
            s.moteur('gf_db:sessionRouverte', 0, route, compte, jeton)
        else
            s.moteur('playerJoining', route)
            s.makePlayer(route)
        end
    end
    function s.grouper()
        local partyId = s.partyOf(7).id
        s.callNet('gf_lobby:invite', 7, { id = 7 })
        s.accepter(31, partyId)
        equal(2, s.partyOf(7).size, 'groupe formé')
        return partyId
    end
    for _, route in ipairs({ 7, 31, 2 }) do
        s.moteur('playerJoining', route)
        s.makePlayer(route)
    end
    s.flushTimers()
    return s, s.env.GfLobbyEtat, comptes, visites
end

check('deux UID et adresses inversés dans le lobby, les votes et les invitations', function()
    local s, etat = serveurVisites()
    equal(nil, etat.Players[2], 'aucune fiche indexée par une simple route')
    equal(81234, etat.Players[81234].uid, 'troisième UID')
    equal(31, etat.Players[31].uid, 'fiche du premier compte')
    local groupe = s.grouper()
    local party = etat.Parties[groupe]
    equal(31, party.leader, 'chef par UID')
    equal(7, party.members[2], 'coéquipier par UID')
    equal(7, s.partyOf(7).members[1].route, 'adresse du premier personnage')
    equal(31, s.partyOf(7).members[2].route, 'adresse du second personnage')
    equal('Joueur7', s.partyOf(31).leaderName, 'nom du chef')
    equal(s.env.Config.BucketBase + groupe, s.seaux[31], 'monde du destinataire')
    s.callNet('gf_lobby:requestPlayers', 7)
    local liste = assert(s.dernier('gf_lobby:players', 7)).players
    equal(1, #liste, 'un autre groupe')
    equal(81234, liste[1].id, 'UID du joueur à inviter')
    s.callNet('gf_lobby:invite', 31, { id = 81234 })
    equal(7, etat.Invites[81234].from, 'auteur de la seconde invitation')
    equal(7, s.dernier('gf_lobby:invite', 2).from.id, 'auteur vu par le destinataire')
    s.play(7, 'attack')
    s.vote(31, 'b')
    equal('b', etat.Votes[7], 'vote par UID')
    equal(nil, etat.Votes[31], 'le chef ne vote pas')
    equal(2, s.forceLaunch(30), 'groupe complet')
    s.flushTimers()
    equal('b', s.setNextMapCalls[1].id, 'vote décompté')
    equal(7, s.registerCalls()[1].escouades[1][1], 'adresse du chef pour le mode')
    equal(31, s.registerCalls()[1].escouades[1][2], 'adresse du membre pour le mode')
    assert(s.setModeFor(7, 'attack') and s.setModeFor(31, 'attack') and not s.setModeFor(2, 'attack'))
end)

for _, meme in ipairs({ false, true }) do
    check('une réattribution ne transmet ni escouade ni invitation, même compte ' .. tostring(meme), function()
        local s, etat = serveurVisites()
        local groupe = s.grouper()
        s.callNet('gf_lobby:invite', 31, { id = 81234 })
        s.play(7, 'attack')
        s.vote(31, 'a')
        local uid = meme and 7 or 991
        s.renouveler(31, uid, 'suivante')
        equal(uid, s.stateOf(31).me.id, 'arrivée sans départ annoncé')
        equal(1, s.partyOf(7).size, 'escouade initiale nettoyée')
        equal(1, s.partyOf(31).size, 'nouvel arrivant seul')
        assert(s.partyOf(31).id ~= groupe and not s.queueOf(31).joined)
        equal(nil, etat.Invites[81234], 'ancienne invitation retirée')
        equal(nil, etat.Votes[7], 'ancien vote retiré')
        s.moteur('playerDropped', 31)
        s.flushTimers()
        assert(etat.Players[uid] and etat.Players[uid].inLobby, 'le départ tardif ne ferme pas la visite active')
        s.play(31, 'attack')
        equal(true, s.queueOf(31).joined, 'réinscription possible')
    end)
end

check('une demande périmée ne quitte pas la file ou le groupe existant', function()
    local s, etat, _, visites = serveurVisites()
    local groupe = s.grouper()
    s.play(7, 'attack')
    visites[7] = 'inconnue'
    s.cancel(7)
    s.callNet('gf_lobby:kickMember', 7, { id = 7 })
    s.callNet('gf_lobby:leaveParty', 7)
    local p = etat.Parties[groupe]
    assert(p and p.members[1] == 7, 'le membre restant est toujours dans son groupe')
    assert(etat.Queue.entries[groupe], 'une autre personne ne peut annuler la file')
end)

check('la réponse de profil suit la visite interrogée et la durée de présence', function()
    local s, etat, _, visites = serveurVisites()
    local groupe, reponse = s.grouper()
    s.env.exports.gf_stats = { GetPlayerStats = function(_, route, suite)
        equal(31, route, 'route de la cible')
        reponse = suite
    end }
    s.callNet('gf_lobby:profile', 7, 7, 45)
    assert(reponse)({ points = 23 })
    local message = assert(s.dernier('gf_lobby:profileResult', 7))
    equal(45, message.request, 'réponse corrélée')
    equal(7, message.id, 'UID interrogé')
    equal(10, message.stats.session, 'durée depuis playerJoining')
    s.advance(2000)
    s.callNet('gf_lobby:profile', 7, 7, 46)
    visites[31] = 'reprise'
    s.renouveler(31, 7, 'reprise', true)
    reponse({ points = 34 })
    equal(45, s.dernier('gf_lobby:profileResult', 7).request, 'ancien résultat refusé')
    s.changerMode(31, 'lobby')
    equal(groupe, etat.Players[7].partyId, 'le groupe est conservé après réouverture')
    reponse = nil
    s.advance(151) -- délai de protection entre deux demandes
    s.callNet('gf_lobby:profile', 7, 7, 47)
    assert(reponse, 'nouvelle demande transmise')({ points = 56 })
    local dernier = assert(s.dernier('gf_lobby:profileResult', 7))
    equal(47, dernier.request, 'nouvel appel autorisé')
    equal(12, dernier.stats.session, 'durée de présence préservée')
end)

check('la diffusion différée ignore une route dont la visite a changé', function()
    local s, _, _, visites = serveurVisites()
    local envois = 0
    local avant = s.env.TriggerClientEvent
    s.env.TriggerClientEvent = function(nom, route, ...)
        if route == 31 then envois = envois + 1 end
        return avant(nom, route, ...)
    end
    s.play(7, 'attack')
    visites[31] = 'changement'
    s.flushTimers()
    equal(0, envois, 'aucune diffusion à un remplaçant')
end)

check('la file avec confirmation conserve les UID distincts des adresses', function()
    local s, etat = serveurVisites()
    s.env.Config.Matchmaking.readySeconds = 10
    s.min(2)
    s.grouper()
    s.play(7, 'attack')
    s.tick()
    local token = s.dialogues[7].token
    for _, route in ipairs({ 7, 31 }) do s.callNet('gf_lobby:acceptMatch', route, token) end
    s.tick()
    s.callNet('gf_lobby:voteMap', 31, { token = token, id = 'a' })
    equal('a', etat.Votes[7], 'vote avec confirmation')
    local selection
    s.env.exports.gf_attack.PrepareMatch = function(_, groupes, carte)
        selection = { groupes = groupes, carte = carte }
        return true
    end
    s.advance(10000)
    s.tick()
    equal('a', selection.carte, 'vote authentifié')
    equal(7, selection.groupes[1][1], 'chef sur le moteur')
    equal(31, selection.groupes[1][2], 'membre sur le moteur')
    equal(2, s.setModeCount(), 'deux transferts')
end)

for _, accepter in ipairs({true, false}) do
    check('une réponse tardive laisse intacte la nouvelle invitation, acceptation ' .. tostring(accepter), function()
        local s, etat = serveurVisites()
        s.env.os = { time = function() return s.env.GetGameTimer() // 1000 end }
        local groupe = s.grouper()
        s.advance(3000)
        s.callNet('gf_lobby:invite', 7, { id = 81234 })
        local ancienne = assert(s.dernier('gf_lobby:invite', 2))
        s.renouveler(2, 81234, 'reprise', true)
        s.makePlayer(2)
        s.callNet('gf_lobby:invite', 31, { id = 81234 })
        local offre = assert(s.dernier('gf_lobby:invite', 2))
        assert(offre ~= ancienne and offre.partyId == groupe and ancienne.partyId == groupe)
        local attente = assert(etat.Invites[81234])
        local function repondre(ref, decision)
            s.callNet('gf_lobby:respondInvite', 2, { partyId = groupe, accept = decision, inviteId = ref })
        end
        repondre(ancienne.inviteId, accepter)
        equal(attente, etat.Invites[81234], 'la réponse en retard est ignorée')
        assert(type(offre.inviteId) == 'string' and offre.inviteId ~= ancienne.inviteId)
        assert(not offre.inviteId:find('fivem:',1,true) and not offre.inviteId:find('reprise',1,true))
        repondre(nil, accepter)
        repondre(offre.inviteId, 'non')
        equal(attente, etat.Invites[81234], 'une réponse invalide ne retire pas l’offre')
        repondre(offre.inviteId, accepter)
        equal(nil, etat.Invites[81234], 'la réponse actuelle est prise en compte')
        equal(accepter, etat.Players[81234].partyId == groupe, 'décision appliquée à la bonne offre')
    end)
end

check('l’heure de première arrivée survit à la réouverture avant chargement', function()
    local s, _, comptes, visites = serveurVisites()
    comptes[4] = 811
    s.moteur('playerJoining', 4)
    s.advance(10000)
    visites[4] = 'reprise'
    s.renouveler(4, 811, 'reprise', true)
    s.makePlayer(4)
    s.env.exports.gf_stats = { GetPlayerStats = function(_, route, suite)
        equal(4, route, 'route de la nouvelle fiche')
        suite({})
    end }
    s.callNet('gf_lobby:profile', 4, 811, 11)
    equal(15, assert(s.dernier('gf_lobby:profileResult', 4)).stats.session, 'durée depuis la première arrivée')
end)

print(('%d passed, %d failed'):format(passed, failed))
if failed > 0 then os.exit(1) end
