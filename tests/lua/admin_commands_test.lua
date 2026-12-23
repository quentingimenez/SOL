-- =============================================================================
--  Partie D - commandes admin : message explicite au lieu du refus silencieux.
--
--  Lancement (depuis la racine du dépôt) : lua5.4 tests/lua/admin_commands_test.lua
--  La racine est calculée comme dans tests/lua/lobby_queue_test.lua
--  (GF_ROOT ou debug.getinfo du script).
--
--  Les vrais fichiers serveur sont chargés avec loadfile(path, 't', env) dans
--  TROIS bacs à sable distincts (un par ressource : chaque config.lua définit
--  le global Config). Aucune règle métier n'est recopiée ici : seules les
--  natives FiveM et les exports sont remplacées par des fausses pilotées.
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

local RESOURCES = repoRoot() .. '/server-data/resources/[sol]/'

local ADMIN_REQUIS = 'Réservé aux administrateurs. Ouvre la console (F8) et tape whoami pour voir ton identifiant.'
local IDENTIFIANTS = 'Identifiants : license:abc, fivem:42, discord:99'
local AIDE_ADMIN = 'Un fondateur peut te donner un rôle depuis la fiche joueur du panneau F10.'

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

local eq = equal

local function expectList(obtenu, attendu, message)
    equal(#attendu, #obtenu, message .. ' (taille)')
    for i = 1, #attendu do
        equal(attendu[i], obtenu[i], ('%s (%d)'):format(message, i))
    end
end

-- ---------------------------------------------------------------------------
--  Faux partagés par les trois ressources.
-- ---------------------------------------------------------------------------

local function stub() return nil end

-- Vecteur minimal : les configs utilisent vector3(...) et redzone fait
-- #(vector2(a) - vector2(b)) ; on fournit donc l'arithmétique et la norme.
local function newVector(x, y, z)
    return setmetatable({ x = x, y = y, z = z or 0 }, {
        __add = function(a, b) return newVector(a.x + b.x, a.y + b.y, a.z + b.z) end,
        __sub = function(a, b) return newVector(a.x - b.x, a.y - b.y, a.z - b.z) end,
        __mul = function(a, b)
            if type(b) == 'number' then return newVector(a.x * b, a.y * b, a.z * b) end
            if type(a) == 'number' then return newVector(b.x * a, b.y * a, b.z * a) end
            return newVector(a.x * b.x, a.y * b.y, a.z * b.z)
        end,
        __unm = function(a) return newVector(-a.x, -a.y, -a.z) end,
        __len = function(a) return math.sqrt(a.x * a.x + a.y * a.y + a.z * a.z) end,
    })
end

local function newHarness(admin)
    local h = {
        admin = admin and true or false,
        aceValue = admin and true or false, -- valeur exacte rendue par IsPlayerAceAllowed
        commands = {},        -- [nom] = gestionnaire
        netHandlers = {},
        eventHandlers = {},
        notices = {},         -- liste de { src, msg } (exports.gf_core:Notify)
        clients = {},         -- liste de { name, target, data }
        events = {},          -- liste de { name, args }
        logs = {},            -- lignes print()
        exportsByName = {},   -- exports('Nom', fn)
        setTimeouts = {},     -- timers programmés : { ms, fn } (jamais exécutés)
        setModeCalls = {},    -- appels exports.gf_core:SetMode : { src, mode }
        forceLaunchQueueCalls = {}, -- arguments reçus par gf_lobby:ForceLaunchQueue
        forceLaunchQueue = nil,     -- pilote : fonction renvoyant le nombre de joueurs lancés
    }

    local envMetatable = {
        __index = function(_, name)
            local valeur = rawget(_G, name)
            if valeur ~= nil then return valeur end
            -- Toute native FiveM non nommément simulée ne fait rien.
            return stub
        end,
    }

    local function newEnv(resource)
        local env = {}
        -- gf_core/server.lua lit _G.Validation, _G.RateLimit, etc. : les modules
        -- chargés dans env doivent être visibles par ce biais, pas dans le _G du test.
        env._G = env
        env.print = function(...)
            local parts = {}
            for i = 1, select('#', ...) do parts[#parts + 1] = tostring((select(i, ...))) end
            h.logs[#h.logs + 1] = table.concat(parts, ' ')
        end
        env.GetCurrentResourceName = function() return resource end
        env.GetResourceState = function() return 'started' end
        env.GetConvar = function(_name, default) return default end
        env.LoadResourceFile = function() return nil end
        env.GetGameTimer = function() return 0 end
        env.GetPlayerName = function() return 'Joueur' end
        env.GetPlayerIdentifiers = function()
            return { 'license:abc', 'ip:1.2.3.4', 'fivem:42', 'discord:99' }
        end
        -- On renvoie EXACTEMENT h.aceValue : pas de repli sur h.admin, sinon nil
        -- retomberait sur le faux coreExport.IsAdmin et masquerait le bug des BOOL.
        env.IsPlayerAceAllowed = function() return h.aceValue end
        env.GetAllVehicles = function() return {} end
        env.GetPlayers = function() return {} end
        env.GetPlayerPed = function() return 0 end
        env.GetEntityCoords = function() return newVector(0, 0, 0) end
        env.GetVehiclePedIsIn = function() return 0 end
        env.SetPlayerRoutingBucket = stub
        env.GetPlayerRoutingBucket = function() return 0 end
        env.SetRoutingBucketPopulationEnabled = stub
        env.AddStateBagChangeHandler = stub
        env.Player = function()
            return { state = { set = stub } }
        end
        env.json = {
            encode = function() return '{}' end,
            decode = function() return nil end,
        }
        env.vector2 = function(x, y) return newVector(x, y, 0) end
        env.vec2 = env.vector2
        env.vector3 = function(x, y, z) return newVector(x, y, z) end
        env.vec3 = env.vector3

        env.RegisterCommand = function(name, handler)
            h.commands[name] = handler
        end
        env.RegisterNetEvent = function(name, handler)
            if type(name) == 'function' and handler == nil then return end
            h.netHandlers[name] = handler
        end
        env.AddEventHandler = function(name, handler)
            h.eventHandlers[name] = handler
        end
        -- Les threads et timers ne sont jamais lancés : on teste les commandes,
        -- pas la boucle de jeu.
        env.CreateThread = stub
        env.SetTimeout = function(ms, fn)
            h.setTimeouts[#h.setTimeouts + 1] = { ms = ms, fn = fn }
        end
        env.Wait = stub

        env.TriggerClientEvent = function(name, target, data)
            h.clients[#h.clients + 1] = { name = name, target = target, data = data }
        end
        env.TriggerEvent = function(name, ...)
            h.events[#h.events + 1] = { name = name, args = { ... } }
        end

        -- exports('Nom', fn) : table appelable. Les objets de ressources sont
        -- des tables à méthodes appelées avec ':' (self en premier argument).
        local genericExport = setmetatable({}, {
            __index = function() return stub end,
        })
        local coreExport = {
            Peut = function(_self, _src) return h.admin end,
            Notify = function(_self, src, msg)
                h.notices[#h.notices + 1] = { src = src, msg = msg }
            end,
            SetMode = function(_self, src, mode)
                h.setModeCalls[#h.setModeCalls + 1] = { src = src, mode = mode }
                return true
            end,
            GetMode = function() if resource=='gf_attack' then return 'lobby' end end,
            Spawn = stub,
            SetTeam = stub,
            SetProtected = stub,
            GetEquippedWeapons = function() return {} end,
            GetOwnedWeapons = function() return {} end,
            ResolveSelection = function(_self, _src, ids) return ids or {} end,
            BuildWeaponList = function() return {} end,
            GetSelectionSettings = function() return { count = 2, armour = 100 } end,
            CanJoin = function() return true end,
        }
        -- Toute méthode non listée (ex. Freeze, GiveWeapons) renvoie nil au
        -- lieu de lever une erreur ; les méthodes explicites restent prioritaires.
        if resource == 'gf_attack' then
            local peut = coreExport.Peut
            coreExport.Peut = function(...)
                if h.reconnexion then h.jeton = 'nouvelle visite' return h.reconnexion == 'accord' end
                return peut(...)
            end
        end
        setmetatable(coreExport, { __index = function() return stub end })
        local mapsExport = {
            GetActiveMaps = function() return {} end,
        }
        local lobbyExport = {
            ForceLaunchQueue = function(_self, maxPlayers, uid, cle)
                h.cle = cle
                h.dernierUid = uid
                h.forceLaunchQueueCalls[#h.forceLaunchQueueCalls + 1] = maxPlayers
                if h.forceLaunchQueue then return h.forceLaunchQueue(maxPlayers) end
                return 0
            end,
        }
        local exportsTable = setmetatable({
            gf_db = dofile('tests/lua/lib/visites.lua')({ jeton = function(id) if id==5 then return h.jeton end end }),
            gf_core = coreExport,
            gf_maps = mapsExport,
            gf_attack = genericExport,
            gf_redzone = genericExport,
            gf_inventory = genericExport,
            gf_lobby = lobbyExport,
        }, {
            __call = function(_t, name, fn)
                h.exportsByName[name] = fn
            end,
        })
        env.exports = exportsTable

        setmetatable(env, envMetatable)
        return env
    end

    local function loadFiles(env, files)
        for _, file in ipairs(files) do
            local chunk = assert(loadfile(RESOURCES .. file, 't', env),
                'loadfile impossible : ' .. file)
            local ok, err = pcall(chunk)
            if not ok then error('chargement de ' .. file .. ' : ' .. tostring(err), 2) end
        end
    end

    -- Ordre des fxmanifest.lua : shared puis scripts serveur, modules gf_core
    -- chargés dans env (visibles via _G) avant server.lua.
    -- On garde la référence à l'environnement gf_attack pour lire Config.Zones
    -- (les zones de secours servent de référence aux tests des exports de cartes).
    local attackEnv = newEnv('gf_attack')
    h.attackEnv = attackEnv
    loadFiles(attackEnv, {
        'gf_attack/config.lua', 'gf_attack/config_serveur.lua', 'gf_attack/chrono.lua', 'gf_attack/rules.lua', 'gf_db/participants.lua', 'gf_attack/bilan.lua', 'gf_attack/visites.lua', 'gf_attack/livraisons.lua', 'gf_attack/server.lua',
    })
    h.entree = h.eventHandlers['gf:modeJoined']
    h.depart = h.eventHandlers['gf:modeLeft']
    h.tuer = h.eventHandlers['gf:playerKilled']
    h.inscrire = h.exportsByName.RegisterSquads
    loadFiles(newEnv('gf_redzone'), {
        'gf_redzone/config.lua', 'gf_redzone/config_serveur.lua', 'gf_redzone/regles.lua', 'gf_redzone/tableau.lua',
        'gf_db/participants.lua', 'gf_db/visites.lua', 'gf_core/rate_limit.lua', 'gf_redzone/apparitions.lua', 'gf_redzone/server.lua',
    })
    h.core = newEnv('gf_core')
    loadFiles(h.core, {
        'gf_core/config.lua', 'gf_core/config_serveur.lua', 'gf_core/config_degats.lua', 'gf_core/validation.lua', 'gf_core/rate_limit.lua',
        'gf_core/shot_validation.lua', 'gf_core/droits.lua', 'gf_core/bans_pur.lua', 'gf_db/visites.lua', 'gf_core/roles.lua',
        'gf_core/victimes.lua', 'gf_core/state_guard.lua',
        'gf_core/modes.lua',
        'gf_core/joueurs.lua', 'gf_core/server_modes.lua', 'gf_core/apparition.lua', 'gf_core/server_apparition.lua',
        'gf_core/server_armes.lua',
        'gf_core/server.lua',
    })

    function h.call(name, src)
        local handler = assert(h.commands[name], 'commande absente : ' .. name)
        -- args est TOUJOURS une table : setmode indexe args[1].
        handler(src, {})
    end

    function h.resetRecords()
        h.notices, h.clients, h.events, h.logs = {}, {}, {}, {}
        h.setTimeouts, h.forceLaunchQueueCalls = {}, {}
        -- h.forceLaunchQueue est volontairement conservé : chaque scénario le pose après reset.
    end

    function h.noticesMessages()
        local list = {}
        for _, n in ipairs(h.notices) do list[#list + 1] = n.msg end
        return list
    end

    function h.noticesFrom(src)
        for _, n in ipairs(h.notices) do
            if n.src ~= src then return false end
        end
        return true
    end

    function h.notifyMessages(src)
        local list = {}
        for _, c in ipairs(h.clients) do
            if c.name == 'gf_ui:notify' and c.target == src then
                list[#list + 1] = c.data and c.data.text
            end
        end
        return list
    end

    function h.clientNames()
        local list = {}
        for _, c in ipairs(h.clients) do list[#list + 1] = c.name end
        return list
    end

    function h.eventNames()
        local list = {}
        for _, e in ipairs(h.events) do list[#list + 1] = e.name end
        return list
    end

    return h
end

-- ---------------------------------------------------------------------------
--  Scénarios 1 : joueur 5 NON admin, message ADMIN_REQUIS et rien d'autre.
-- ---------------------------------------------------------------------------

local COMMANDES = {
    { name = 'startround', canal = 'notify' },
    { name = 'endmatch',   canal = 'notify' },
    { name = 'nextzone',   canal = 'notify' },
    { name = 'setteam',    canal = 'notify' },
    { name = 'endgame',    canal = 'notify' },
    { name = 'nextmap',    canal = 'notify' },
    { name = 'setmode',    canal = 'client' },
}

for _, commande in ipairs(COMMANDES) do
    local nom = commande.name
    check('1. ' .. nom .. ' refuse le non-admin avec le message exact', function()
        local h = newHarness(false)
        h.resetRecords()
        h.call(nom, 5)

        if commande.canal == 'notify' then
            eq(1, #h.notices, 'un seul Notify')
            eq(true, h.noticesFrom(5), 'Notify destiné au joueur 5')
            expectList(h.noticesMessages(), { ADMIN_REQUIS }, 'message ADMIN_REQUIS')
            expectList(h.clientNames(), {}, 'aucun TriggerClientEvent')
        elseif commande.canal == 'client' then
            expectList(h.noticesMessages(), {}, 'aucun Notify pour setmode')
            expectList(h.clientNames(), { 'gf_ui:notify' }, 'une seule notification')
            expectList(h.notifyMessages(5), { ADMIN_REQUIS }, 'message ADMIN_REQUIS exact')
        end
        expectList(h.eventNames(), {}, 'aucun TriggerEvent')
        expectList(h.logs, {}, 'aucun print')
    end)
end

-- ---------------------------------------------------------------------------
--  Scénarios 2 : les mêmes commandes par un admin ne délivrent PAS le message.
--  Les effets annexes sont tolérés (faux sans erreur).
-- ---------------------------------------------------------------------------

for _, commande in ipairs(COMMANDES) do
    local nom = commande.name
    check('2. ' .. nom .. ' admin ne renvoie pas le message de refus', function()
        local h = newHarness(true)
        h.resetRecords()
        h.call(nom, 5)

        for _, msg in ipairs(h.noticesMessages()) do
            if msg == ADMIN_REQUIS then
                error('message ADMIN_REQUIS envoyé à un admin', 2)
            end
        end
        for _, msg in ipairs(h.notifyMessages(5)) do
            if msg == ADMIN_REQUIS then
                error('notification ADMIN_REQUIS envoyée à un admin', 2)
            end
        end
    end)
end

-- ---------------------------------------------------------------------------
--  Scénarios 3 : /whoami.
-- ---------------------------------------------------------------------------

check('3a. /whoami non-admin : identifiants sans ip puis aide', function()
    local h = newHarness(false)
    h.resetRecords()
    h.call('whoami', 5)

    expectList(h.clientNames(), {
        'gf_ui:notify', 'gf_ui:notify', 'gf_ui:notify',
    }, 'trois messages')
    expectList(h.notifyMessages(5), {
        'Rôle : Joueur', IDENTIFIANTS, AIDE_ADMIN,
    }, 'contenu exact des messages')
    expectList(h.noticesMessages(), {}, 'aucun Notify')
    expectList(h.eventNames(), {}, 'aucun TriggerEvent')
    expectList(h.logs, {}, 'aucun print')
end)

check('3d. /whoami : les identifiants ne suivent pas une adresse réutilisée', function()
    local h = newHarness(false)
    h.resetRecords()
    local lire = h.core.GfRoles.roleDe
    h.core.GfRoles.roleDe = function(src)
        local role = lire(src)
        h.jeton = 'nouvelle visite'
        return role
    end
    h.call('whoami', 5)
    expectList(h.clientNames(), {}, 'aucune réponse de la visite précédente')
end)

check('3b. /whoami admin : pas de message d aide', function()
    local h = newHarness(true)
    h.resetRecords()
    h.call('whoami', 5)

    expectList(h.clientNames(), { 'gf_ui:notify', 'gf_ui:notify' }, 'deux messages')
    expectList(h.notifyMessages(5), {
        'Rôle : Fondateur', IDENTIFIANTS,
    }, 'contenu exact des messages')
    for _, msg in ipairs(h.notifyMessages(5)) do
        if msg == AIDE_ADMIN then error('aide envoyée à un admin', 2) end
    end
    expectList(h.noticesMessages(), {}, 'aucun Notify')
    expectList(h.eventNames(), {}, 'aucun TriggerEvent')
    expectList(h.logs, {}, 'aucun print')
end)

check('3c. /whoami depuis la console : print exact, aucun message réseau', function()
    local h = newHarness(false)
    h.resetRecords()
    h.call('whoami', 0)

    expectList(h.logs, { "[gf_core] La commande /whoami s'utilise en jeu." }, 'print exact')
    expectList(h.clientNames(), {}, 'aucun TriggerClientEvent')
    expectList(h.noticesMessages(), {}, 'aucun Notify')
    expectList(h.eventNames(), {}, 'aucun TriggerEvent')
end)

-- ---------------------------------------------------------------------------
--  Scénarios 4 : /startround et la file du lobby (ForceLaunchQueue).
--  Le faux SetMode n'ajoute aucun joueur : sans la file, le message reste
--  'Aucun joueur dans le mode Attaque.'
-- ---------------------------------------------------------------------------

local function timer2500(h)
    local count = 0
    for _, t in ipairs(h.setTimeouts) do
        if t.ms == 2500 then count = count + 1 end
    end
    return count
end

local function hasMessage(messages, needle)
    for _, msg in ipairs(messages) do
        if msg and msg:find(needle, 1, true) then return true end
    end
    return false
end

check('4a. startround : ForceLaunchQueue renvoie 3, message exact et timer 2500', function()
    local h = newHarness(true)
    h.resetRecords()
    h.forceLaunchQueue = function() return 3 end
    h.call('startround', 5)

    local messages = h.noticesMessages()
    local found = false
    for _, msg in ipairs(messages) do
        if msg == 'Lancement forcé : 3 joueur(s) de la file rejoignent la partie.' then found = true end
    end
    eq(true, found, 'message exact de lancement forcé reçu par l admin')

    local called = false
    for _, arg in ipairs(h.forceLaunchQueueCalls) do
        if type(arg) == 'number' and arg > 0 then called = true end
    end
    eq(true, called, 'ForceLaunchQueue appelé avec un nombre de places > 0')

    eq(true, timer2500(h) > 0, 'au moins un timer de 2500 ms programmé')
end)

check('4d. startround : la file part avant l admin, qui n entre qu au coup d envoi', function()
    local h = newHarness(true)
    h.resetRecords()
    h.setModeCalls = {}
    h.forceLaunchQueue = function() return 2 end
    h.call('startround', 5)

    -- L'admin ne doit pas quitter le lobby avant le lancement de la file :
    -- s'il y est avec son escouade, il part avec elle.
    eq(0, #h.setModeCalls, 'aucun SetMode avant le timer')
    local timer = nil
    for _, t in ipairs(h.setTimeouts) do
        if t.ms == 2500 then timer = t end
    end
    eq(true, timer ~= nil, 'timer de 2500 ms programmé')
    -- Le transfert a bien eu lieu pendant le délai.
    assert(h.inscrire({{11},{12}},true,h.cle))
    h.entree(11,'attack')
    h.entree(12,'attack')
    timer.fn()
    eq(1, #h.setModeCalls, 'un SetMode au coup d envoi')
    eq(5, h.setModeCalls[1].src, 'SetMode pour l admin')
    eq('attack', h.setModeCalls[1].mode, 'vers le mode attack')
end)

check('4b. startround : ForceLaunchQueue renvoie 0, comportement actuel conservé', function()
    local h = newHarness(true)
    h.resetRecords()
    h.forceLaunchQueue = function() return 0 end
    h.call('startround', 5)

    local messages = h.noticesMessages()
    eq(false, hasMessage(messages, 'Lancement forcé'), 'aucun message de lancement forcé')
    eq(false, hasMessage(h.logs, 'Lancement forcé'), 'aucun print de lancement forcé')
    eq(0, timer2500(h), 'aucun timer de 2500 ms')

    local found = false
    for _, msg in ipairs(messages) do
        if msg == 'Aucun joueur dans le mode Attaque.' then found = true end
    end
    eq(true, found, 'message actuel conservé')
end)

check('4c. startround : ForceLaunchQueue lève une erreur, rien ne propage', function()
    local h = newHarness(true)
    h.resetRecords()
    h.forceLaunchQueue = function() error('panne simulée') end

    local ok, err = pcall(h.call, 'startround', 5)
    eq(true, ok, 'aucune erreur propagée : ' .. tostring(err))

    local messages = h.noticesMessages()
    eq(false, hasMessage(messages, 'Lancement forcé'), 'aucun message de lancement forcé')
    eq(false, hasMessage(h.logs, 'Lancement forcé'), 'aucun print de lancement forcé')
    eq(0, timer2500(h), 'aucun timer de 2500 ms')

    eq(0,#h.setModeCalls,'pas de départ en solo si la file est illisible')
    local found = false
    for _, msg in ipairs(messages) do
        if msg == 'File du lobby indisponible.' then found = true end
    end
    eq(true, found, 'panne expliquée')
end)

-- ---------------------------------------------------------------------------
--  Scénarios 4 (suite) : exports GetMapChoices / SetNextMap (partie F.2).
--  Sans maps gf_maps, mapList() retombe sur les 3 zones de Config.Zones,
--  dans l'ordre, sous les identifiants secours_1, secours_2, secours_3.
-- ---------------------------------------------------------------------------

check('4d2. CountPlayersInMode compte sans liste (lobby, audit PS-01)', function()
    local h = newHarness(true)
    local compter = h.exportsByName.CountPlayersInMode
    eq('function', type(compter), 'export présent')
    eq(0, compter('attack'), 'personne au départ')
    h.exportsByName.RegisterMode('attack', { label = 'Attaque', bucket = 1 })
    h.exportsByName.RegisterMode('redzone', { label = 'Redzone', bucket = 2 })
    h.exportsByName.SetMode(5, 'attack')
    h.exportsByName.SetMode(6, 'attack')
    h.exportsByName.SetMode(7, 'redzone')
    eq(2, compter('attack'), 'deux joueurs en attaque')
    eq(1, compter('redzone'), 'un joueur en redzone')
    eq(0, compter('inconnu'), 'mode inconnu')
    eq(#h.exportsByName.GetPlayersInMode('attack'), compter('attack'), 'même nombre que la liste')
end)

check('4e. GetMapChoices sans maps gf_maps renvoie les 3 zones de secours', function()
    local h = newHarness(false)
    local choices = h.exportsByName.GetMapChoices()

    eq('table', type(choices), 'GetMapChoices renvoie une table')
    eq(3, #choices, 'trois choix de secours')

    for i = 1, 3 do
        local choice = choices[i]
        eq('table', type(choice), ('choix %d est une table'):format(i))
        eq('secours_' .. i, choice.id, ('identifiant du choix %d'):format(i))
        eq(h.attackEnv.Config.Zones[i].name, choice.name, ('nom du choix %d (ordre de Config.Zones)'):format(i))
        eq('string', type(choice.name), ('nom du choix %d est une chaîne'):format(i))
        eq(true, choice.name ~= '', ('nom du choix %d n est pas vide'):format(i))
        local fields = 0
        for key in pairs(choice) do
            if key ~= 'id' and key ~= 'name' then
                error(('champ inattendu %s dans le choix %d'):format(tostring(key), i), 2)
            end
            fields = fields + 1
        end
        eq(2, fields, ('le choix %d ne contient que id et name'):format(i))
    end
end)

check('4f. SetNextMap secours_2 puis /nextzone passe à la zone 3', function()
    local h = newHarness(true)
    h.resetRecords()

    eq(true, h.exportsByName.SetNextMap('secours_2'), 'SetNextMap accepte secours_2')

    h.resetRecords()
    h.call('nextzone', 5)

    expectList(h.noticesMessages(), { 'Zone : Aérodrome Sandy Shores' },
        'message de zone exact après secours_2')
    eq(false, hasMessage(h.noticesMessages(), 'Utilise /endmatch'), 'aucune erreur de phase')
end)

check('4g. SetNextMap refuse un id inconnu et un id non chaîne', function()
    local h = newHarness(true)
    h.resetRecords()

    eq(false, h.exportsByName.SetNextMap('inconnu'), 'id inconnu')
    eq(false, h.exportsByName.SetNextMap(42), 'id non chaîne')

    -- La rotation reste intacte : depuis la zone 1 initiale, /nextzone donne la zone 2.
    h.resetRecords()
    h.call('nextzone', 5)

    expectList(h.noticesMessages(), { 'Zone : Grove Street' },
        'message de zone exact : la carte n a pas changé')
end)

-- ---------------------------------------------------------------------------
--  Scénarios 5 : normalisation BOOL des natifs par le VRAI export IsAdmin.
--  Un natif BOOL rend 1 pour vrai : h.aceValue force la valeur exacte rendue
--  par IsPlayerAceAllowed, et on vérifie le booléen de l'export capté.
-- ---------------------------------------------------------------------------

local ACE_CAS = {
    { nom = '5a', valeur = 1,     attendu = true,  label = '1 (natif BOOL)' },
    { nom = '5b', valeur = true,  attendu = true,  label = 'true' },
    { nom = '5c', valeur = false, attendu = false, label = 'false' },
    { nom = '5d', valeur = 0,     attendu = false, label = '0' },
    { nom = '5e', valeur = nil,   attendu = false, label = 'nil' },
}

for _, cas in ipairs(ACE_CAS) do
    check(cas.nom .. '. export Peut avec IsPlayerAceAllowed = ' .. cas.label
        .. ' : booléen exact ' .. tostring(cas.attendu), function()
        local h = newHarness(true)
        h.aceValue = cas.valeur

        local resultat = h.exportsByName.Peut(5, 'setmode')
        eq('boolean', type(resultat), 'Peut renvoie un booléen Lua')
        eq(cas.attendu, resultat, 'valeur exacte renvoyée par Peut')
    end)
end

check('5f. export Peut : la console (src 0) reste fondateur même avec Ace false', function()
    local h = newHarness(false)
    h.aceValue = false

    local resultat = h.exportsByName.Peut(0, 'setmode')
    eq('boolean', type(resultat), 'Peut renvoie un booléen Lua')
    eq(true, resultat, 'la console a tous les droits')
end)

for _, nom in ipairs({ 'startround', 'setteam', 'endmatch', 'nextzone' }) do
    check(nom .. ' ne répond pas au joueur qui vient de se reconnecter', function()
        local h = newHarness(true)
        h.resetRecords()
        h.reconnexion = true
        h.call(nom, 5)
        expectList(h.noticesMessages(), {}, 'aucune notification après reconnexion')
    end)
end

check('startround : un droit confirmé après un départ est sans effet', function()
    local h = newHarness(true)
    h.setModeCalls = {}
    h.reconnexion = 'accord'
    h.call('startround', 5)
    eq(0, #h.setModeCalls, 'pas de lancement après changement de visite')
end)

check('startround : l’adresse réutilisée ne suit pas le lancement différé', function()
    local h = newHarness(true)
    h.setModeCalls = {}
    h.forceLaunchQueue = function() return 2 end
    h.call('startround', 5)
    assert(h.inscrire({{11},{12}},true,h.cle))
    h.entree(11,'attack')
    h.jeton = 'nouvelle visite'
    eq(1, timer2500(h), 'un seul délai de lancement')
    for _, t in ipairs(h.setTimeouts) do if t.ms == 2500 then t.fn() end end
    eq(0, #h.setModeCalls, 'aucune entrée pour le remplaçant')
end)

check('une ancienne demande ne force pas la partie suivante', function()
    local h = newHarness(true)
    h.forceLaunchQueue = function() return 2 end
    h.call('startround', 5)
    h.call('endmatch', 5)
    eq(false,h.inscrire({{11}},true,h.cle),'transfert différé refusé')
    h.setModeCalls = {}
    for _, t in ipairs(h.setTimeouts) do if t.ms == 2500 then t.fn() end end
    eq(0, #h.setModeCalls, 'annulation du rappel par endmatch')
end)

for _, inscrit in ipairs({true,false}) do
    check('un transfert annulé ne force aucun départ solo, inscription ' .. tostring(inscrit), function()
        local h = newHarness(true)
        h.forceLaunchQueue = function() return 2 end
        h.call('startround',5)
        if inscrit then assert(h.inscrire({{11},{12}},true,h.cle)) end
        for _,t in ipairs(h.setTimeouts) do if t.ms==2500 then t.fn() end end
        eq(0,#h.setModeCalls,'aucune entrée sans membre transféré')
        eq(false,h.inscrire({{11},{12}},true,h.cle),'ancienne demande refusée')
        eq(true,h.inscrire({{20}},false),'nouvelle inscription publique')
    end)
end

check('une partie forcée reste un essai si le chef quitte après transfert', function()
    local h=newHarness(true)
    h.forceLaunchQueue=function() return 2 end
    h.call('startround',5)
    assert(h.inscrire({{5,11}},true,h.cle))
    h.entree(5,'attack')
    h.entree(11,'attack')
    h.tuer(11,nil,0,'attack')
    local forced
    for _,e in ipairs(h.events) do
        if e.name=='gf:modeKill' then forced=e.args[1].forced end
    end
    eq(true,forced,'la mort avant la sélection ne compte pas')
    h.depart(5,'attack')
    h.jeton='réutilisée'
    for _,t in ipairs(h.setTimeouts) do if t.ms==2500 then t.fn() end end
    eq(0,#h.setModeCalls,'ne pas réinscrire le chef sortant')
    local debuts = 0
    for _,e in ipairs(h.events) do
        if e.name=='gf:matchStarted' and e.args[1].forced then debuts=debuts+1 end
    end
    eq(1,debuts,'un départ pour les membres restants')
    eq(false,h.inscrire({{20}},false),'le match est déjà en cours')
end)

check('à la demande suivante, les réservations précédentes sont retirées', function()
    local h=newHarness(true)
    h.forceLaunchQueue=function() return 2 end
    h.call('startround',5)
    local ancienne=h.cle
    assert(h.inscrire({{11},{12}},true,ancienne))
    h.entree(11,'attack')
    h.depart(11,'attack')
    h.call('startround',5)
    eq(false,h.inscrire({{12}},true,ancienne),'la première demande a expiré')
    eq(true,h.inscrire({{11},{12}},true,h.cle),'la nouvelle prend sa place')
end)

check('StartTestRound utilise l’UID public', function()
    local h = newHarness(true)
    h.attackEnv.exports.gf_db = dofile('tests/lua/lib/visites.lua')({
        uid = function(src) return src == 5 and 90005 or src end,
        route = function(uid) return uid == 90005 and 5 or uid end,
    })
    h.setModeCalls = {}
    h.exportsByName.StartTestRound(5)
    eq(0, #h.setModeCalls, 'adresse seule refusée')
    h.exportsByName.StartTestRound(90005)
    eq(5, h.setModeCalls[1].src, 'lancement pour le titulaire de cet UID')
    eq(90005, h.dernierUid, 'le lobby retrouve la visite depuis l’UID')
end)

check('setteam ne consulte pas une base arrêtée', function()
    local h = newHarness(true)
    h.attackEnv.GetResourceState = function() return 'stopped' end
    h.attackEnv.exports.gf_db.Route = function() error('base arrêtée') end
    h.resetRecords()
    h.call('setteam', 5)
    expectList(h.eventNames(), {}, 'aucun changement de partie')
end)

check('5g. setmode avec IsPlayerAceAllowed = 1 : aucun message ADMIN_REQUIS', function()
    local h = newHarness(true)
    h.aceValue = 1
    h.resetRecords()
    h.call('setmode', 5)

    for _, msg in ipairs(h.noticesMessages()) do
        if msg == ADMIN_REQUIS then error('ADMIN_REQUIS dans un Notify', 2) end
    end
    for _, msg in ipairs(h.notifyMessages(5)) do
        if msg == ADMIN_REQUIS then error('ADMIN_REQUIS dans une notification client', 2) end
    end
    eq(false, hasMessage(h.noticesMessages(), 'Réservé aux administrateurs'),
        'aucun refus dans les Notify')
    eq(false, hasMessage(h.notifyMessages(5), 'Réservé aux administrateurs'),
        'aucun refus dans les notifications client')
end)

check('5h. whoami avec IsPlayerAceAllowed = 1 : rôle Fondateur, sans aide', function()
    local h = newHarness(true)
    h.aceValue = 1
    h.resetRecords()
    h.call('whoami', 5)

    local messages = h.notifyMessages(5)
    local trouve = false
    for _, msg in ipairs(messages) do
        if msg == 'Rôle : Fondateur' then trouve = true end
        if msg == AIDE_ADMIN then error('AIDE_ADMIN envoyé à un admin', 2) end
    end
    eq(true, trouve, 'Rôle : Fondateur affiché')
    eq(false, hasMessage(messages, 'Rôle : Joueur'), 'pas de rôle Joueur dans whoami')
end)

print(('%d passed, %d failed'):format(passed, failed))
if failed > 0 then os.exit(1) end
