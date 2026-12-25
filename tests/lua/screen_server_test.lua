-- =============================================================================
--  Tests du serveur gf_screen : commande screen, préréglages, relais d'images
--  avec métadonnées et suivi du débit.
--  Lancement (depuis la racine du dépôt) : lua5.4 tests/lua/screen_server_test.lua
--  Les chunks Lua sont chargés avec loadfile(path, 't', env) dans un environnement
--  simulé : ni FiveM, ni base de données, ni dépendance externe. Aucune règle
--  métier n'est recopiée ici : les vrais handlers et la vraie commande enregistrés
--  par server.lua sont appelés, et seul le contrat observable est vérifié.
-- =============================================================================

local function repoRoot()
    local override = os.getenv('GF_ROOT')
    if override and override ~= '' then return override end
    local info = debug.getinfo(1, 'S')
    local path = info and info.source and info.source:sub(1, 1) == '@'
        and info.source:sub(2) or ''
    path = path:gsub('\\', '/')
    local prefix = path:match('^(.*)/tests/lua/[^/]+%.lua$')
    if prefix and prefix ~= '' then return prefix end
    return '.'
end

local base = repoRoot() .. '/server-data/resources/[sol]/gf_screen/'

local ok = 0

local function check(condition, message)
    if not condition then
        io.stderr:write(('ECHEC : %s\n'):format(tostring(message)))
        os.exit(1)
    end
    ok = ok + 1
end

-- ---------------------------------------------------------------------------
-- Constantes du contrat : valeurs attendues, jamais réimplémentées.
-- ---------------------------------------------------------------------------
local USAGE = 'Usage : screen <uid> (ex. screen 12) ; screen seul pour arrêter.'
local REFUS = 'Réservé aux administrateurs.'
local CONSOLE = '[gf_screen] Commande à utiliser en jeu.'
local QUALITE_INCONNUE = 'Qualité inconnue : basse, moyenne, haute ou ultra.'
local DEFAUT = 'haute'
local PRESETS = {
    basse = { width = 640, fps = 15, bitrate = 500000 },
    moyenne = { width = 960, fps = 24, bitrate = 1000000 },
    haute = { width = 1280, fps = 30, bitrate = 1400000 },
    ultra = { width = 1280, fps = 30, bitrate = 2000000 },
}
local UPLOAD_BPS = 409400
local LATENT_OCTETS = 1500000
local MAX_BYTES = 130496
local CLE = '\16\0\0\157\1\42\0\5\208\2'
local DELTA = '\17\0\0'
local MAX_SECONDS = 600

-- Ids distincts pour éviter tout état résiduel : 1 et 2 administrateurs,
-- 3 à 5 cibles ; 6 est un joueur non administrateur.
local admins = { [1] = true, [2] = true }
local names = {
    [1] = 'AdminUn',
    [2] = 'AdminDeux',
    [3] = 'CibleTrois',
    [4] = 'CibleQuatre',
    [5] = 'CibleCinq',
}

-- Un seul journal pour les événements locaux, client et latents : l'ordre
-- relatif des envois, notifications et audits reste observable.
local journal = {}       -- { { kind, name, target, data, bytes, ordre }, ... }
local notices = {}       -- { { src, message, ordre }, ... }
local prints = {}        -- lignes du print simulé
local audits = {}        -- { { src, action, cible, details, ordre }, ... }
local threads = {}       -- CreateThread : capturées, jamais lancées automatiquement
local commands = {}      -- RegisterCommand : commands[nom] = handler
local handlers = {}      -- RegisterNetEvent
local eventHandlers = {} -- AddEventHandler

local captures, attendus, limiteServeur = {}, {}, '600'
local now = 1000
local sequence = 0
local function prochainOrdre()
    sequence = sequence + 1
    return sequence
end

-- Pilote : permet de vérifier que l'audit est protégé (pcall).
local logActionErreur = false

local function journaliser(kind, name, target, data, bytes)
    journal[#journal + 1] = {
        kind = kind, name = name, target = target, data = data,
        bytes = bytes, ordre = prochainOrdre(),
    }
end

local core = {
    Peut = function(_, src) return admins[src] == true end,
    Notify = function(_, src, message)
        notices[#notices + 1] = { src = src, message = message, ordre = prochainOrdre() }
    end,
}

local suivant
local env = setmetatable({
    source = 1,
    exports = {
        gf_db = dofile('tests/lua/lib/visites.lua')(),
        gf_core = core,
        gf_admin = {
            LogAction = function(_, src, action, cible, details)
                if logActionErreur then error('panne simulée LogAction') end
                audits[#audits + 1] = {
                    src = src, action = action, cible = cible, details = details,
                    ordre = prochainOrdre(),
                }
            end,
        },
    },
    print = function(...)
        local parts = {}
        for i = 1, select('#', ...) do parts[i] = tostring((select(i, ...))) end
        prints[#prints + 1] = table.concat(parts, ' ')
    end,
    GetPlayerName = function(id) return names[id] end,
    GetPlayers = function() return { '1', '2', '3', '4', '5', '6' } end,
    GetGameTimer = function() return now end,
    GetConvar = function(nom, defaut)
        assert(nom == 'rateLimiter_latentEventFlood_rate' and defaut == '150')
        return limiteServeur
    end,
    GetResourceState = function() return 'started' end,
    TriggerClientEvent = function(name, target, data)
        if name == 'gf_screen:captureStart' then captures[target] = { params = data, seq = 0 } end
        journaliser('client', name, target, data)
    end,
    -- Signature du contrat : name, target, bytes, data.
    TriggerLatentClientEvent = function(name, target, bytes, data)
        journaliser('latent', name, target, data, bytes)
    end,
    TriggerEvent = function(name, ...)
        journaliser('local', name, nil, { ... })
    end,
    RegisterCommand = function(name, handler) commands[name] = handler end,
    RegisterNetEvent = function(name, handler) handlers[name] = handler end,
    AddEventHandler = function(name, handler) eventHandlers[name] = handler end,
    -- On capture la boucle de suivi : chaque test décide du nombre de passes.
    CreateThread = function(fn) threads[#threads + 1] = fn end,
    Wait = function(ms) coroutine.yield(ms) end,
    SetTimeout = function(ms, fn) assert(ms == 0) suivant = fn end,
}, { __index = _G })
env._G = env

local chunkConfig = assert(loadfile(base .. 'config.lua', 't', env),
    'gf_screen/config.lua introuvable')
chunkConfig()
assert(loadfile(base .. 'config_serveur.lua', 't', env))()
check(env.Config.Presets.haute.fps >= 30, 'la qualité de départ doit pouvoir relayer 30 images/s')
assert(loadfile(base .. 'flux.lua', 't', env))()
assert(loadfile(base .. '../gf_db/visites.lua', 't', env))()
local chunkServer = assert(loadfile(base .. 'server.lua', 't', env),
    'gf_screen/server.lua introuvable')
chunkServer()
local Config = env.Config

-- ---------------------------------------------------------------------------
-- Utilitaires du harnais.
-- ---------------------------------------------------------------------------
-- reinitialiser() vide les journaux et écarte toute fenêtre de débit, mais ne
-- touche ni à Watching ni à Viewer : chaque cas arrête explicitement sa vue.
local function reinitialiser()
    journal, notices, prints, audits = {}, {}, {}, {}
    now = now + 2000
    env.source = 1
end

local function appeler(src, args)
    assert(type(args) == 'table', 'les arguments doivent toujours être une table')
    env.source = src
    local handler = assert(commands.screen, 'commande screen absente')
    handler(src, args)
end

-- L'événement client lit `source` dans env et reçoit un lot horodaté identifié.
local function envoyerPayload(src, payload)
    env.source = src
    local handler = assert(handlers['gf_screen:frame'], 'event gf_screen:frame absent')
    handler(payload)
end

local function envoyerImage(src, image, meta, delta, brut)
    local octets = brut and image or (delta and DELTA or CLE) .. image
    local c = captures[src]
    c.seq = c.seq + 1
    local charge = {
        session = c.params.session, revision = c.params.revision, seq = c.seq,
        frames = { { ts = c.seq * 33, key = not delta, data = octets } }, meta = meta,
    }
    attendus[image] = {
        session = c.params.session, revision = c.params.revision, seq = c.seq,
        frames = { { ts = c.seq * 33, key = not delta, data = octets } }, meta = meta,
    }
    envoyerPayload(src, charge)
end

local function depart(src)
    env.source = src
    local handler = assert(eventHandlers.playerDropped, 'handler playerDropped absent')
    handler()
end

local function entries(kind, name)
    local resultat = {}
    for _, e in ipairs(journal) do
        if e.kind == kind and (name == nil or e.name == name) then
            resultat[#resultat + 1] = e
        end
    end
    return resultat
end

local function entry(kind, name)
    return entries(kind, name)[1]
end

local function entriesVers(kind, name, target)
    local resultat = {}
    for _, e in ipairs(journal) do
        if e.kind == kind and (name == nil or e.name == name) and e.target == target then
            resultat[#resultat + 1] = e
        end
    end
    return resultat
end

local function notice(src, message)
    for _, n in ipairs(notices) do
        if n.src == src and n.message == message then return n end
    end
    return nil
end

-- Arrêt explicite d'une vue : défini APRÈS notice, dont il dépend.
local function arret(admin, label)
    appeler(admin, {})
    check(notice(admin, 'Écran arrêté.') ~= nil,
        ('%s : vue arrêtée explicitement'):format(label or 'arrêt'))
end

-- `aucunAutreEffet` ignore les notifications (le cas en attend souvent une).
local function aucunAutreEffet()
    return #journal == 0 and #prints == 0 and #audits == 0
end

local function aucunEffet()
    return aucunAutreEffet() and #notices == 0
end

local function dataExact(e, nombreDeClefs, valeurs)
    if type(e) ~= 'table' or type(e.data) ~= 'table' then return false end
    local compte = 0
    for cle, valeur in pairs(e.data) do
        compte = compte + 1
        if valeurs[cle] == nil or valeur ~= valeurs[cle] then return false end
    end
    return compte == nombreDeClefs
end

-- Métadonnées valides : exactement dix champs, modifiables pour les cas invalides.
local function metaValide(changes)
    local meta = {
        hp = 82, armour = 35, weapon = 'WEAPON_CARBINE', clip = 12, ammo = 90,
        mode = 'attack', vehicle = false, speed = 42.5, w = 640, h = 360,
    }
    if changes then
        for cle, valeur in pairs(changes) do meta[cle] = valeur end
    end
    return meta
end

-- Comparaison profonde exacte d'une meta relayée (dix clés, aucune en trop).
local function metaExact(meta, attendu)
    if type(meta) ~= 'table' or type(attendu) ~= 'table' then return false end
    local compte = 0
    for cle, valeur in pairs(meta) do
        compte = compte + 1
        if attendu[cle] == nil or valeur ~= attendu[cle] then return false end
    end
    return compte == 10
end

-- Aucune donnée arbitraire transmise. Le serveur fixe le préréglage.
local function frameDataExact(e, image, preset, meta)
    local attendu = attendus[image]
    if not attendu or not e or not e.data or type(e.data.frames) ~= 'table' then return false end
    local d = e.data
    if not dataExact(e, meta and 6 or 5, {
        session = attendu.session, revision = attendu.revision, seq = attendu.seq,
        frames = d.frames, preset = preset, meta = d.meta,
    }) then return false end
    return #d.frames == 1 and dataExact({ data = d.frames[1] }, 3, attendu.frames[1])
        and ((meta == nil and d.meta == nil) or metaExact(d.meta, meta))
end

-- Suite ordonnée des seuls effets observables (envois, notifications, audits).
local function suiteObservable()
    local constate = {}
    local liste = {}
    for _, e in ipairs(journal) do
        liste[#liste + 1] = {
            ordre = e.ordre,
            -- Affichage court : on retire le préfixe d'événement pour les
            -- libellés des suites, sans toucher aux assertions sur e.name.
            texte = ('%s %s -> %s'):format(
                e.kind, (e.name:gsub('^gf_screen:', '')), tostring(e.target)),
        }
    end
    for _, n in ipairs(notices) do
        liste[#liste + 1] = {
            ordre = n.ordre,
            texte = ('notice %d %s'):format(n.src, n.message),
        }
    end
    for _, a in ipairs(audits) do
        liste[#liste + 1] = {
            ordre = a.ordre,
            texte = ('audit %d %s %s'):format(a.src, a.action, tostring(a.cible)),
        }
    end
    table.sort(liste, function(a, b) return a.ordre < b.ordre end)
    for i, item in ipairs(liste) do constate[i] = item.texte end
    return constate
end

local function verifierSuite(attendu, label)
    local obtenu = suiteObservable()
    check(#obtenu == #attendu,
        ('%s : suite exacte (%d attendus, %d obtenus)')
            :format(label, #attendu, #obtenu))
    for i = 1, math.min(#obtenu, #attendu) do
        check(obtenu[i] == attendu[i],
            ('%s : élément %d = « %s » (attendu « %s »)')
                :format(label, i, tostring(obtenu[i]), tostring(attendu[i])))
    end
end

-- Une passe de la boucle de suivi = travail puis Wait(1000).
local function unePasse(label)
    local fonction = assert(threads[1], 'thread de suivi absent')
    local suivi = coroutine.create(fonction)
    local okPasse, attendu = coroutine.resume(suivi)
    check(okPasse and attendu == 1000,
        ('%s : une passe puis Wait(1000) sans erreur (yield=%s)')
            :format(label, tostring(attendu)))
end

-- Le départ peut être traité par playerDropped ou par la boucle de suivi :
-- on admet l'un ou l'autre, mais exige l'effet observable prescrit.
local function departCible(src, label)
    names[src] = nil
    depart(src)
    if entry('client', 'gf_screen:viewStop') == nil then unePasse(label) end
end

local function departAdmin(src, label)
    names[src] = nil
    depart(src)
    if entry('client', 'gf_screen:captureStop') == nil then unePasse(label) end
end

-- ---------------------------------------------------------------------------
-- 1. Configuration exacte chargée depuis config.lua.
-- ---------------------------------------------------------------------------
check(type(Config) == 'table', 'Config chargé depuis config.lua')
check(type(Config.Presets) == 'table', 'Config.Presets présent')
local comptePresets = 0
for _ in pairs(Config.Presets or {}) do comptePresets = comptePresets + 1 end
check(comptePresets == 4, 'Config.Presets : exactement quatre préréglages')
for _, nom in ipairs({ 'basse', 'moyenne', 'haute', 'ultra' }) do
    local preset = Config.Presets[nom]
    local attendu = PRESETS[nom]
    local compte = 0
    if type(preset) == 'table' then
        for cle in pairs(preset) do compte = compte + 1 end
    end
    check(type(preset) == 'table' and compte == 3
        and preset.width == attendu.width and preset.fps == attendu.fps
        and preset.bitrate == attendu.bitrate,
        ('Config.Presets.%s exact (3 clés : width, fps, bitrate)'):format(nom))
end
check(Config.DefaultPreset == DEFAUT, 'Config.DefaultPreset = haute')
check(Config.UploadBps == UPLOAD_BPS, 'Config.UploadBps exact')
check(Config.ForwardBps == LATENT_OCTETS, 'Config.ForwardBps exact')
check(Config.MaxFrameBytes == MAX_BYTES, 'Config.MaxFrameBytes exact')
check(Config.MaxSeconds == MAX_SECONDS, 'Config.MaxSeconds exact')

-- ---------------------------------------------------------------------------
-- 2. Enregistrements attendus.
-- ---------------------------------------------------------------------------
check(type(commands.screen) == 'function', "RegisterCommand('screen') enregistré")
check(type(handlers['gf_screen:frame']) == 'function',
    "RegisterNetEvent('gf_screen:frame') enregistré")
check(type(eventHandlers.playerDropped) == 'function',
    "AddEventHandler('playerDropped') enregistré")
check(#threads >= 1, 'CreateThread de suivi enregistré')

-- ---------------------------------------------------------------------------
-- 3. Refus non-admin : une notification exacte, aucun événement.
-- ---------------------------------------------------------------------------
reinitialiser()
appeler(6, { '3' })
check(#notices == 1 and notices[1] ~= nil and notices[1].src == 6
    and notices[1].message == REFUS,
    'non-admin : notification exacte')
check(aucunAutreEffet(), 'non-admin : aucun événement, print ni audit')

-- ---------------------------------------------------------------------------
-- 4. Console : un print exact, aucun événement ni notification.
-- ---------------------------------------------------------------------------
reinitialiser()
appeler(0, { '3' })
check(#prints == 1 and prints[1] == CONSOLE, 'console : print exact')
check(#journal == 0 and #notices == 0 and #audits == 0,
    'console : aucun événement, notification ni audit')

-- ---------------------------------------------------------------------------
-- 5. Usage sans vue en cours.
-- ---------------------------------------------------------------------------
reinitialiser()
appeler(1, {})
check(#notices == 1 and notice(1, USAGE) ~= nil, 'usage sans vue : message exact')
check(aucunAutreEffet(), 'usage sans vue : aucun événement, print ni audit')

-- ---------------------------------------------------------------------------
for _, invalide in ipairs({ '0', '-1', '3.2', 'inconnu', '2147483648' }) do
    reinitialiser()
    appeler(1, { invalide })
    check(aucunAutreEffet() and notice(1, 'Joueur ' .. invalide .. ' introuvable.'), 'identifiant refusé ' .. invalide)
end

-- 6. Cible introuvable : l'id demandé apparaît dans le message.
-- ---------------------------------------------------------------------------
reinitialiser()
appeler(1, { '999' })
check(#notices == 1 and notice(1, 'Joueur 999 introuvable.') ~= nil,
    'cible introuvable : message exact avec l’id demandé')
check(aucunAutreEffet(), 'cible introuvable : aucun événement, print ni audit')

-- ---------------------------------------------------------------------------
-- 7. Refus de regarder son propre écran.
-- ---------------------------------------------------------------------------
reinitialiser()
appeler(1, { '1' })
check(#notices == 1 and notice(1, 'Tu ne peux pas regarder ton propre écran.') ~= nil,
    'soi-même : message exact')
check(aucunAutreEffet(), 'soi-même : aucun événement, print ni audit')

-- ---------------------------------------------------------------------------
-- 8. Préréglage inconnu : message exact, aucun autre effet.
-- ---------------------------------------------------------------------------
reinitialiser()
appeler(1, { '3', 'turbo' })
check(#notices == 1 and notice(1, QUALITE_INCONNUE) ~= nil,
    'préréglage inconnu : message exact')
check(aucunAutreEffet(), 'préréglage inconnu : aucun événement, print ni audit')

-- ---------------------------------------------------------------------------
-- 9. Départ réussi : préréglage par défaut, ordre exact, charges utiles exactes.
-- ---------------------------------------------------------------------------
reinitialiser()
appeler(1, { '3' })
verifierSuite({
    'client captureStart -> 3',
    'client viewStart -> 1',
    ('notice 1 Écran de %s (%s). Tape screen pour arrêter.'):format(names[3], DEFAUT),
    'audit 1 screen 3',
}, 'départ réussi : préréglage par défaut')

local capture = entry('client', 'gf_screen:captureStart')
check(capture ~= nil and capture.target == 3
    and dataExact(capture, 4, {
        session = capture.data.session, revision = 1, preset = DEFAUT, bps = UPLOAD_BPS,
    }),
    'départ réussi : captureStart exact (4 clés, session et budget) vers la cible')
check(math.type(capture.data.session) == 'integer' and capture.data.session > 0, 'session entière positive')
local vue = entry('client', 'gf_screen:viewStart')
check(vue ~= nil and vue.target == 1
    and dataExact(vue, 4, { session = capture.data.session, target = 3, name = names[3], preset = DEFAUT }),
    'départ réussi : viewStart exact (4 clés) vers l’admin')
check(#audits == 1 and audits[1] ~= nil and audits[1].src == 1
    and audits[1].action == 'screen' and audits[1].cible == 3
    and audits[1].details == ('qualite=%s'):format(DEFAUT),
    'départ réussi : un seul LogAction avec details qualite=haute')
local versCible = #entriesVers('client', nil, 3)
check(versCible == 1, 'départ réussi : un seul événement vers la cible')
local cibleNotifiee = false
for _, n in ipairs(notices) do
    if n.src == 3 then cibleNotifiee = true end
end
check(not cibleNotifiee, 'départ réussi : aucune notification à la cible')

-- ---------------------------------------------------------------------------
-- 10. Cible déjà regardée par un autre admin : refus, vue initiale intacte.
-- ---------------------------------------------------------------------------
reinitialiser()
appeler(2, { '3', 'basse' })
check(#notices == 1 and notice(2,
        ('%s est déjà regardé par un administrateur.'):format(names[3])) ~= nil,
    'cible déjà regardée : message exact au second admin')
check(aucunAutreEffet(), 'cible déjà regardée : aucun événement ni audit')

reinitialiser()
local imageH = 'AAAABBBB'
envoyerImage(3, imageH)
local transH = entries('latent', 'gf_screen:frame')
check(#transH == 1 and transH[1] ~= nil and transH[1].target == 1
    and transH[1].bytes == LATENT_OCTETS
    and frameDataExact(transH[1], imageH, DEFAUT, nil),
    'cible déjà regardée : la vue du premier admin reste active avec son preset')
reinitialiser()
arret(1, 'cible déjà regardée')

-- ---------------------------------------------------------------------------
-- 11. Préréglage inconnu pendant une vue : vue intacte, frame relayée.
-- ---------------------------------------------------------------------------
reinitialiser()
appeler(1, { '3', 'haute' })
reinitialiser()
appeler(1, { '3', 'turbo' })
check(#notices == 1 and notice(1, QUALITE_INCONNUE) ~= nil,
    'préréglage inconnu pendant une vue : message exact')
check(aucunAutreEffet(), 'préréglage inconnu pendant une vue : aucun autre effet')
local imageInconnue = 'VUEINTACTEXX'
envoyerImage(3, imageInconnue)
local transInconnue = entries('latent', 'gf_screen:frame')
check(#transInconnue == 1
    and frameDataExact(transInconnue[1], imageInconnue, 'haute', nil),
    'préréglage inconnu pendant une vue : la vue et son préréglage restent actifs')
reinitialiser()
arret(1, 'préréglage inconnu pendant une vue')

-- ---------------------------------------------------------------------------
-- 12. Même cible sans préréglage : arrêt dans l'ordre, sans audit.
-- ---------------------------------------------------------------------------
reinitialiser()
appeler(1, { '3', 'haute' })
check(entry('client', 'gf_screen:captureStart') ~= nil,
    'même cible sans préréglage : vue active sur 3 avant l’arrêt')
reinitialiser()
appeler(1, { '3' })
verifierSuite({
    'client captureStop -> 3',
    'client viewStop -> 1',
    'notice 1 Écran arrêté.',
}, 'même cible sans préréglage : arrêt')
check(#audits == 0, 'même cible sans préréglage : aucun LogAction')
check(entry('client', 'gf_screen:captureStart') == nil
    and entry('client', 'gf_screen:viewStart') == nil,
    'même cible sans préréglage : aucun nouveau départ')

reinitialiser()
appeler(1, {})
check(#notices == 1 and notice(1, USAGE) ~= nil,
    'arrêt : la vue est oubliée (usage au prochain appel)')
check(aucunAutreEffet(), 'arrêt : aucun événement ni audit résiduel')

-- ---------------------------------------------------------------------------
-- 13. Préréglages choisis : charges utiles, notification et audit exacts.
-- ---------------------------------------------------------------------------
local function verifierPreset(preset, admin, cible)
    reinitialiser()
    appeler(admin, { tostring(cible), preset })
    local capturePreset = entry('client', 'gf_screen:captureStart')
    check(capturePreset ~= nil and capturePreset.target == cible
        and dataExact(capturePreset, 4, {
            session = capturePreset.data.session, revision = 1, preset = preset, bps = UPLOAD_BPS,
        }),
        ('préréglage %s : captureStart exact (4 clés)'):format(preset))
    local vuePreset = entry('client', 'gf_screen:viewStart')
    check(vuePreset ~= nil and vuePreset.target == admin
        and dataExact(vuePreset, 4, {
            session = capturePreset.data.session, target = cible, name = names[cible], preset = preset,
        }),
        ('préréglage %s : viewStart exact (4 clés)'):format(preset))
    check(notice(admin,
            ('Écran de %s (%s). Tape screen pour arrêter.'):format(names[cible], preset)) ~= nil,
        ('préréglage %s : notification exacte avec le préréglage'):format(preset))
    check(#audits == 1 and audits[1].details == ('qualite=%s'):format(preset),
        ('préréglage %s : audit avec details'):format(preset))
    reinitialiser()
    local imagePreset = 'QUJDREVGRw=='
    envoyerImage(cible, imagePreset)
    local transPreset = entries('latent', 'gf_screen:frame')
    check(#transPreset == 1 and transPreset[1].target == admin
        and transPreset[1].bytes == LATENT_OCTETS
        and frameDataExact(transPreset[1], imagePreset, preset, nil),
        ('préréglage %s : frame relayée avec le bon preset'):format(preset))
    reinitialiser()
    arret(admin, ('préréglage %s'):format(preset))
end
verifierPreset('basse', 1, 3)
verifierPreset('moyenne', 2, 4)
verifierPreset('ultra', 1, 5)

-- ---------------------------------------------------------------------------
-- 14. Même cible avec préréglage : nouveau captureStart, aucun arrêt,
--     fenêtre de débit remise à zéro, durée initiale conservée.
-- ---------------------------------------------------------------------------
reinitialiser()
appeler(1, { '3', 'basse' })
check(entry('client', 'gf_screen:captureStart') ~= nil,
    'changement de préréglage : vue initiale basse')
reinitialiser()
for i = 1, PRESETS.basse.fps + 1 do
    envoyerImage(3, ('VIEUXX%02d'):format(i))
end
check(#entries('latent', 'gf_screen:frame') == PRESETS.basse.fps + 1,
    'changement de préréglage : quota basse consommé')
appeler(1, { '3', 'haute' })
check(#entries('client', 'gf_screen:captureStop') == 0
    and #entries('client', 'gf_screen:viewStop') == 0
    and #entries('client', 'gf_screen:viewStart') == 0
    and #notices == 0 and #audits == 0 and #prints == 0,
    'changement de préréglage : aucun arrêt, notification ni audit')
local transInitial = entries('latent', 'gf_screen:frame')
local nouveaux = entries('client', 'gf_screen:captureStart')
check(#nouveaux == 1 and dataExact(nouveaux[1], 4, {
        session = transInitial[1].data.session, revision = 2, preset = 'haute', bps = UPLOAD_BPS,
    }),
    'changement de préréglage : un seul nouveau captureStart aux valeurs haute')
for i = 1, PRESETS.haute.fps + 1 do
    envoyerImage(3, ('NEUFXX%02d'):format(i))
end
local transChangement = entries('latent', 'gf_screen:frame')
local totalAttendu = (PRESETS.basse.fps + 1) + (PRESETS.haute.fps + 1)
check(#transChangement == totalAttendu,
    ('changement de préréglage : fenêtre remise à zéro (%d images attendues, %d obtenues)')
        :format(totalAttendu, #transChangement))
for i = PRESETS.basse.fps + 2, totalAttendu do
    check(transChangement[i] ~= nil
        and frameDataExact(transChangement[i],
            ('NEUFXX%02d'):format(i - PRESETS.basse.fps - 1), 'haute', nil),
        ('changement de préréglage : image %d relayée avec le nouveau preset'):format(i))
end
envoyerImage(3, 'AUDELAXX')
check(#entries('latent', 'gf_screen:frame') == totalAttendu,
    'changement de préréglage : image au-delà du nouveau quota ignorée')
reinitialiser()
arret(1, 'changement de préréglage')

reinitialiser()
appeler(1, { '3', 'basse' })
local departInitial = now
reinitialiser()
now = departInitial + MAX_SECONDS * 1000 - 1000
appeler(1, { '3', 'moyenne' })
check(entry('client', 'gf_screen:captureStop') == nil,
    'durée conservée : pas d’arrêt au changement de préréglage')
unePasse('durée conservée')
check(entry('client', 'gf_screen:viewStop') == nil,
    'durée conservée : aucune expiration avant MaxSeconds depuis le départ')
now = departInitial + MAX_SECONDS * 1000 + 1
unePasse('durée conservée : expiration')
check(entry('client', 'gf_screen:viewStop') ~= nil
    and notice(1, 'Durée maximale atteinte : écran arrêté.') ~= nil,
    'durée conservée : expiration après MaxSeconds depuis le départ initial')
reinitialiser()
appeler(1, {})
check(notice(1, USAGE) ~= nil, 'durée conservée : nettoyage complet')

-- ---------------------------------------------------------------------------
-- 15. Image reçue sans vue en cours : aucun envoi.
-- ---------------------------------------------------------------------------
reinitialiser()
envoyerImage(3, 'SANSVIEWERXX', metaValide())
check(aucunEffet(), 'frame sans viewer : aucun événement, notification ni audit')

-- ---------------------------------------------------------------------------
-- 16. Formats et charges utiles acceptées / refusées.
-- ---------------------------------------------------------------------------
reinitialiser()
appeler(1, { '4', 'moyenne' })
check(entry('client', 'gf_screen:captureStart') ~= nil,
    'formats : vue démarrée sur la cible 4 en moyenne')
reinitialiser()

local imageCle = 'AQABAQ=='
envoyerImage(4, imageCle)
local transCle = entries('latent', 'gf_screen:frame')
check(#transCle == 1 and transCle[1].target == 1
    and transCle[1].bytes == LATENT_OCTETS
    and frameDataExact(transCle[1], imageCle, 'moyenne', nil),
    'image clé VP8 : acceptée et relayée')

local imageDelta = 'AwQFAwQF'
envoyerImage(4, imageDelta, nil, true)
local transDelta = entries('latent', 'gf_screen:frame')
check(#transDelta == 2 and frameDataExact(transDelta[2], imageDelta, 'moyenne', nil),
    'image différentielle VP8 : acceptée et relayée')

local avantRefus = #entries('latent', 'gf_screen:frame')
for _, invalide in ipairs({ 'data:image/png;base64,AAAA', 'data:image/webp;base64,AAAA', 'data:image/jpeg;base64,AAAA' }) do
    envoyerImage(4, invalide, nil, false, true)
end
check(#entries('latent', 'gf_screen:frame') == avantRefus,
    'autre préfixe : aucun envoi')
envoyerPayload(4, 'CHAINESEULE')
check(#entries('latent', 'gf_screen:frame') == avantRefus,
    'payload chaîne seule : aucun envoi')
local imageGrande = string.rep('A', MAX_BYTES + 4)
check(#imageGrande > MAX_BYTES,
    'image trop grande : charge utile construite au-delà de la limite')
envoyerImage(4, CLE .. imageGrande, nil, false, true)
check(#entries('latent', 'gf_screen:frame') == avantRefus,
    'image trop longue : aucun envoi')

-- Les images invalides ne consomment pas de quota : les images valides suivantes
-- passent encore après les refus, puis la suivante est bien bloquée.
local quota = PRESETS.moyenne.fps + 1
for i = 3, quota do envoyerImage(4, ('VALIDE%02d'):format(i)) end
check(#entries('latent', 'gf_screen:frame') == quota,
    'images invalides : aucun quota consommé')
envoyerImage(4, 'EXCEDENT')
check(#entries('latent', 'gf_screen:frame') == quota,
    'images invalides : image suivante ignorée après épuisement du quota')
reinitialiser()
arret(1, 'formats et charges utiles')

-- ---------------------------------------------------------------------------
-- 17. Métadonnées valides : transmises champ par champ avec l'image.
-- ---------------------------------------------------------------------------
reinitialiser()
appeler(1, { '5', 'haute' })
reinitialiser()
local metaComplete = metaValide({
    hp = 100, armour = 0, weapon = 'WEAPON_SNSPISTOL', clip = 7, ammo = 1234,
    mode = 'lobby', vehicle = true, speed = 999, w = 4096, h = 1,
})
local imageMeta = 'METACOMPLETE'
envoyerImage(5, imageMeta, metaComplete)
local transMeta = entries('latent', 'gf_screen:frame')
check(#transMeta == 1 and transMeta[1].target == 1
    and transMeta[1].bytes == LATENT_OCTETS
    and frameDataExact(transMeta[1], imageMeta, 'haute', metaComplete),
    'meta valide : dix champs transmis exactement avec l’image')
check(metaExact(transMeta[1] and transMeta[1].data.meta, metaComplete),
    'meta valide : comparaison profonde exacte')
reinitialiser()
arret(1, 'meta valide')

-- ---------------------------------------------------------------------------
-- 18. Métadonnées invalides : l'image est relayée, meta absente du data.
-- ---------------------------------------------------------------------------
local metaSansHp = metaValide()
metaSansHp.hp = nil
local casMetaInvalides = {
    { 'meta non table', 'pas une table' },
    { 'clé manquante', metaSansHp },
    { 'clé en trop', metaValide({ extra = 1 }) },
    { 'hp hors borne', metaValide({ hp = 101 }) },
    { 'hp non entier', metaValide({ hp = 50.5 }) },
    { 'weapon non chaîne', metaValide({ weapon = 42 }) },
    { 'clip hors borne', metaValide({ clip = 10000 }) },
    { 'ammo non entier', metaValide({ ammo = 12.5 }) },
    { 'mode non chaîne', metaValide({ mode = true }) },
    { 'vehicle non booléen', metaValide({ vehicle = 1 }) },
    { 'speed hors borne', metaValide({ speed = 1000 }) },
    { 'w hors borne', metaValide({ w = 4097 }) },
    { 'h non entier', metaValide({ h = 720.25 }) },
}
for _, cas in ipairs(casMetaInvalides) do
    reinitialiser()
    appeler(1, { '3', 'basse' })
    reinitialiser()
    local imageCas = 'METAINVALIDE'
    envoyerImage(3, imageCas, cas[2])
    local transCas = entries('latent', 'gf_screen:frame')
    check(#transCas == 1 and transCas[1].bytes == LATENT_OCTETS
        and transCas[1].target == 1
        and frameDataExact(transCas[1], imageCas, 'basse', nil),
        ('meta invalide (%s) : image relayée sans meta'):format(cas[1]))
    check(transCas[1] == nil or transCas[1].data.meta == nil,
        ('meta invalide (%s) : clé meta absente'):format(cas[1]))
    reinitialiser()
    arret(1, ('meta invalide (%s)'):format(cas[1]))
end

-- ---------------------------------------------------------------------------
-- 19. Troncature des textes libres de la meta.
-- ---------------------------------------------------------------------------
reinitialiser()
appeler(1, { '3', 'haute' })
reinitialiser()
local imageLongue = 'TRONCATUREXX'
envoyerImage(3, imageLongue, metaValide({
    weapon = string.rep('w', 40), mode = string.rep('m', 20),
}))
local transLongue = entries('latent', 'gf_screen:frame')
check(#transLongue == 1
    and frameDataExact(transLongue[1], imageLongue, 'haute', metaValide({
        weapon = string.rep('w', 32), mode = string.rep('m', 16),
    })),
    'troncature : weapon à 32 et mode à 16 caractères, meta conservée')
reinitialiser()
arret(1, 'troncature')

-- ---------------------------------------------------------------------------
-- 20. Débit : nombre exact d'images par fenêtre pour chaque préréglage.
-- ---------------------------------------------------------------------------
local function verifierDebit(preset, admin, cible)
    local label = preset
    reinitialiser()
    appeler(admin, { tostring(cible), preset })
    check(entry('client', 'gf_screen:captureStart') ~= nil,
        ('débit %s : vue démarrée'):format(label))
    reinitialiser()
    local limite = PRESETS[preset].fps + 1
    local images = {}
    for i = 1, limite do
        images[i] = ('TEST%04d'):format(i)
        envoyerImage(cible, images[i])
    end
    local trans = entries('latent', 'gf_screen:frame')
    check(#trans == limite,
        ('débit %s : %d images transmises dans la fenêtre (obtenu %d)')
            :format(label, limite, #trans))
    for i = 1, math.min(#trans, limite) do
        check(trans[i].target == admin and trans[i].bytes == LATENT_OCTETS
            and frameDataExact(trans[i], images[i], preset, nil),
            ('débit %s : image %d exacte vers le seul admin'):format(label, i))
    end
    envoyerImage(cible, 'REFUSEEX')
    check(#entries('latent', 'gf_screen:frame') == limite,
        ('débit %s : image suivante ignorée'):format(label))
    now = now + 1000
    local imagePlus = 'PLUS'
    envoyerImage(cible, imagePlus)
    local transPlus = entries('latent', 'gf_screen:frame')
    check(#transPlus == limite + 1 and transPlus[limite + 1] ~= nil
        and frameDataExact(transPlus[limite + 1], imagePlus, preset, nil),
        ('débit %s : image acceptée à GetGameTimer() + 1000'):format(label))
    check(#entries('client', 'gf_screen:frame') == 0,
        ('débit %s : aucun envoi non latent de frame'):format(label))
    reinitialiser()
    arret(admin, ('débit %s'):format(label))
end
verifierDebit('basse', 1, 3)
verifierDebit('moyenne', 2, 4)
verifierDebit('haute', 1, 5)
verifierDebit('ultra', 2, 3)
check(PRESETS.ultra.fps + 1 == 31, 'débit ultra : plafond explicite de 31 images/s')

-- ---------------------------------------------------------------------------
-- 21. Transmission au seul admin qui regarde.
-- ---------------------------------------------------------------------------
reinitialiser()
appeler(2, { '5', 'basse' })
check(entry('client', 'gf_screen:captureStart') ~= nil,
    'transmission : vue démarrée sur 5 par l’admin 2')
reinitialiser()
local imageN = 'NSEULXXX'
envoyerImage(5, imageN, metaValide())
local transN = entries('latent', 'gf_screen:frame')
check(#transN == 1 and transN[1] ~= nil and transN[1].target == 2
    and transN[1].bytes == LATENT_OCTETS
    and frameDataExact(transN[1], imageN, 'basse', metaValide()),
    'transmission : image envoyée au seul admin 2')
check(#entriesVers('latent', 'gf_screen:frame', 1) == 0,
    'transmission : aucun envoi à l’admin 1')
local ack = entriesVers('client', 'gf_screen:ack', 5)
check(#entriesVers('client', nil, 5) == 1 and #ack == 1
    and dataExact(ack[1], 3, { session = transN[1].data.session, revision = 1, seq = 1 }),
    'transmission : seul un accusé sans image revient à la cible')
reinitialiser()
arret(2, 'transmission')

-- ---------------------------------------------------------------------------
-- 22. Changement de cible avec préréglage : arrêt muet puis nouveau départ.
-- ---------------------------------------------------------------------------
reinitialiser()
appeler(1, { '3', 'basse' })
check(entry('client', 'gf_screen:captureStart') ~= nil,
    'changement de cible : vue initiale sur 3 en basse')
reinitialiser()
appeler(1, { '4', 'moyenne' })
verifierSuite({
    'client captureStop -> 3',
    'client viewStop -> 1',
    'client captureStart -> 4',
    'client viewStart -> 1',
    ('notice 1 Écran de %s (%s). Tape screen pour arrêter.'):format(names[4], 'moyenne'),
    'audit 1 screen 4',
}, 'changement de cible avec préréglage')
check(notice(1, 'Écran arrêté.') == nil,
    'changement de cible : aucun message intermédiaire')
check(#notices == 1, 'changement de cible : une seule notification')
check(#audits == 1 and audits[1].cible == 4
    and audits[1].details == 'qualite=moyenne',
    'changement de cible : un seul LogAction avec qualite=moyenne')
local captureChangement = entry('client', 'gf_screen:captureStart')
check(captureChangement ~= nil
    and dataExact(captureChangement, 4, {
        session = entry('client', 'gf_screen:viewStart').data.session,
        revision = 1, preset = 'moyenne', bps = UPLOAD_BPS,
    }),
    'changement de cible : captureStart aux valeurs du nouveau préréglage')
reinitialiser()
arret(1, 'changement de cible avec préréglage')

-- ---------------------------------------------------------------------------
-- 23. Départ de la cible : viewStop, message exact, nettoyage complet.
-- ---------------------------------------------------------------------------
reinitialiser()
appeler(1, { '3', 'haute' })
check(entry('client', 'gf_screen:captureStart') ~= nil,
    'départ de la cible : vue démarrée sur 3')
reinitialiser()
departCible(3, 'départ de la cible : repli sur la boucle de suivi')
local stopO = entry('client', 'gf_screen:viewStop')
check(stopO ~= nil and stopO.target == 1,
    'départ de la cible : viewStop vers l’admin')
check(notice(1, 'Le joueur a quitté le serveur : écran arrêté.') ~= nil,
    'départ de la cible : message exact')
check(#audits == 0, 'départ de la cible : aucun LogAction')
reinitialiser()
appeler(1, {})
check(#notices == 1 and notice(1, USAGE) ~= nil,
    'départ de la cible : nettoyage complet (usage au prochain appel)')
names[3] = 'CibleTrois'

-- ---------------------------------------------------------------------------
-- 24. Départ de l'admin : captureStop vers la cible, aucun message à l'admin.
-- ---------------------------------------------------------------------------
reinitialiser()
appeler(2, { '4', 'basse' })
check(entry('client', 'gf_screen:captureStart') ~= nil,
    'départ de l’admin : vue démarrée sur 4')
reinitialiser()
departAdmin(2, 'départ de l’admin : repli sur la boucle de suivi')
local stopP = entry('client', 'gf_screen:captureStop')
check(stopP ~= nil and stopP.target == 4,
    'départ de l’admin : captureStop vers la cible')
local adminNotifie = false
for _, n in ipairs(notices) do
    if n.src == 2 then adminNotifie = true end
end
check(not adminNotifie, 'départ de l’admin : aucune notification à l’admin parti')
check(#audits == 0, 'départ de l’admin : aucun LogAction')
names[2] = 'AdminDeux'
reinitialiser()
appeler(2, {})
check(notice(2, USAGE) ~= nil, 'départ de l’admin : nettoyage complet')

-- ---------------------------------------------------------------------------
-- 25. screen sans argument avec une vue en cours : arrêt explicite.
-- ---------------------------------------------------------------------------
reinitialiser()
appeler(1, { '5', 'moyenne' })
reinitialiser()
appeler(1, {})
verifierSuite({
    'client captureStop -> 5',
    'client viewStop -> 1',
    'notice 1 Écran arrêté.',
}, 'screen sans argument avec vue')
check(#audits == 0, 'screen sans argument avec vue : aucun LogAction')

-- ---------------------------------------------------------------------------
-- 26. Durée maximale : une passe après MaxSeconds*1000 ms depuis le départ.
-- ---------------------------------------------------------------------------
reinitialiser()
appeler(1, { '5', 'haute' })
check(entry('client', 'gf_screen:captureStart') ~= nil,
    'MaxSeconds : vue démarrée sur 5 en haute')
check(notice(1, ('Écran de %s (%s). Tape screen pour arrêter.'):format(names[5], 'haute')) ~= nil,
    'MaxSeconds : message de départ avec le préréglage')
reinitialiser()
now = now + MAX_SECONDS * 1000
unePasse('MaxSeconds')
verifierSuite({
    'client captureStop -> 5',
    'client viewStop -> 1',
    'notice 1 Durée maximale atteinte : écran arrêté.',
}, 'MaxSeconds')
check(#audits == 0, 'MaxSeconds : aucun LogAction')
reinitialiser()
appeler(1, {})
check(notice(1, USAGE) ~= nil, 'MaxSeconds : nettoyage complet')

-- ---------------------------------------------------------------------------
-- 27. LogAction protégé : une panne d'audit ne casse pas le départ.
-- ---------------------------------------------------------------------------
reinitialiser()
logActionErreur = true
local okAppel, err = pcall(appeler, 1, { '3', 'moyenne' })
check(okAppel, ('LogAction protégé : aucune erreur propagée (%s)'):format(tostring(err)))
check(entry('client', 'gf_screen:captureStart') ~= nil
    and entry('client', 'gf_screen:viewStart') ~= nil
    and notice(1, ('Écran de %s (%s). Tape screen pour arrêter.'):format(names[3], 'moyenne')) ~= nil,
    'LogAction protégé : départ effectif malgré la panne d’audit')
logActionErreur = false
reinitialiser()
arret(1, 'LogAction protégé')

-- Nettoyage immédiat par playerDropped, même si le nom figure encore
-- dans les données du serveur au moment où le handler s'exécute.
reinitialiser()
appeler(1, { '3' })
depart(1)
reinitialiser()
appeler(2, { '3' })
check(#entriesVers('client', 'gf_screen:captureStart', 3) == 1, 'cible reprise dès le départ de l’admin')
reinitialiser()
envoyerPayload(3, false)
envoyerPayload(3, nil)
check(aucunEffet(), 'paquets invalides sur une vraie vue')
depart(3)
check(#entriesVers('client', 'gf_screen:viewStop', 2) == 1, 'départ de la cible traité sans attendre la boucle')

-- Des transferts latents peuvent finir après un changement, même sur la même cible.
reinitialiser()
appeler(1, { '3' })
envoyerImage(3, 'YWJj')
local ancien = attendus.YWJj
appeler(1, { '3', 'ultra' })
reinitialiser()
envoyerPayload(3, ancien)
check(aucunEffet(), 'rejet du transfert de la qualité précédente')
envoyerImage(3, 'ZGVm')
local reste = attendus.ZGVm
arret(1, 'ancienne session')
appeler(2, { '3', 'ultra' })
reinitialiser()
envoyerPayload(3, ancien)
envoyerPayload(3, reste)
envoyerPayload(4, reste)
check(aucunEffet(), 'aucune fuite après passage à un autre admin')
local id = captures[3].params.session
check(id ~= ancien.session, 'une vue rouverte possède un nouvel identifiant')
local lot = { session = id, revision = 1, seq = 1, preset = 'basse', admin = 1,
    frames = { { data = CLE .. 'YWJj', key = true, ts = 0 }, { data = DELTA .. 'YQ==', key = false, ts = 33 },
        { data = DELTA .. 'Yg==', key = false, ts = 67 } } }
for _, invalide in ipairs({ 0, -1, 0.1, '1', 0/0, math.huge, 999999999 }) do
    lot.seq = invalide
    envoyerPayload(3, lot)
end
check(aucunEffet(), 'les numéros invalides sont refusés')
for i = 1, 11 do
    lot.seq = i
    envoyerPayload(3, lot)
end
local lots = entries('latent', 'gf_screen:frame')
check(#lots == 10, 'quota de 31 images : dix lots de trois passent, le onzième est refusé')
check(lots[1].target == 2 and lots[1].data.preset == 'ultra'
    and lots[1].data.admin == nil and #lots[1].data.frames == 3, 'destinataire et qualité imposés par le serveur')
arret(2, 'vérification des lots')

-- Le complément du trajet montant reste facultatif et disparaît au relais.
do
    appeler(1, { '3' })
    reinitialiser()
    local image = CLE .. ('A'):rep(17001 - #CLE)
    local taille = 8 * 2047 + 1280 - #image
    local paquet = { session = captures[3].params.session, revision = 1, seq = 1,
        frames = { { data = image, key = true, ts = 33 } } }
    for _, mauvais in ipairs({ 1, {}, false, ('\0'):rep(taille + 1), ('\0'):rep(taille - 1) }) do
        paquet.complement = mauvais
        envoyerPayload(3, paquet)
    end
    check(aucunEffet(), 'complément invalide refusé avant tout accusé ou relais')
    paquet.complement = ('\0'):rep(taille)
    envoyerPayload(3, paquet)
    local recus = entries('latent', 'gf_screen:frame')
    check(#entriesVers('client', 'gf_screen:ack', 3) == 1, 'un seul accusé pour le lot complété')
    check(#recus == 1 and recus[1].data.complement == nil and recus[1].data.frames[1].data == image,
        'VP8 intact et complément absent du trajet descendant')
    paquet.complement, paquet.seq = nil, 2
    envoyerPayload(3, paquet)
    check(#entries('latent', 'gf_screen:frame') == 2, 'compatibilité des lots sans complément')
    arret(1, 'complément montant')
end

-- Le plafond en fragments s'applique aussi aux gros lots, avant le relais.
reinitialiser()
limiteServeur = '150'
appeler(1, { '3' })
check(captures[3].params.bps == 102350, 'limite par défaut lue sous forme de chaîne')
reinitialiser()
local gros = ('A'):rep(MAX_BYTES - #CLE)
envoyerImage(3, gros)
envoyerImage(3, gros)
check(#entries('latent', 'gf_screen:frame') == 1, 'pas de double rafale de gros lots')
local retours = entriesVers('client', 'gf_screen:ack', 3)
check(#retours == 2 and retours[2].data.seq == 2, 'même un lot freiné libère son crédit chez la cible')
now = now + 1300
envoyerImage(3, gros)
check(#entries('latent', 'gf_screen:frame') == 2, 'les crédits de relais se reconstituent')
for _ = 1, 200 do envoyerImage(3, 'YWJj') end
check(#entriesVers('client', 'gf_screen:ack', 3) <= 66, 'réponses bornées sous une rafale anormale')
arret(1, 'vérification du plafond réseau')

-- Peut peut attendre la base. Le résultat de la vérification d'une
-- ancienne vue ne doit jamais fermer celle qui l'a remplacée.
reinitialiser()
limiteServeur = '600'
appeler(1, { '3' })
local droitsAvant = core.Peut
core.Peut = function(_, src, cmd, cible)
    if src == 1 and cmd == 'screen' and cible == 3 then
        core.Peut = droitsAvant
        appeler(1, { '4' })
        return false
    end
    return droitsAvant(nil, src, cmd, cible)
end
reinitialiser()
unePasse('changement pendant la lecture du rôle')
check(#entriesVers('client', 'gf_screen:captureStop', 4) == 0, 'le refus sur 3 ne ferme pas la nouvelle vue de 4')
envoyerImage(4, 'test')
check(#entriesVers('latent', 'gf_screen:frame', 1) == 1, 'nouvelle vue toujours utilisable')
arret(1, 'changement pendant la vérification des droits')

-- Refus de la hiérarchie, retrait à chaud et échéance entre deux contrôles.
limiteServeur = '600'
reinitialiser()
local peut = core.Peut
core.Peut = function(_, src, cmd, cible)
    return src == 1 and cmd == 'screen' and cible ~= 3
end
appeler(1, { '3' })
check(aucunAutreEffet() and notice(1, 'Tu ne peux pas agir sur ce joueur.'), 'un rôle protégé reste inaccessible')
core.Peut = peut
appeler(1, { '3' })
reinitialiser()
admins[1] = nil
unePasse('perte des droits')
check(entry('client', 'gf_screen:captureStop').target == 3 and entry('client', 'gf_screen:viewStop').target == 1,
    'le retrait des droits ferme les deux côtés')
admins[1] = true
appeler(1, { '3' })
reinitialiser()
now = now + MAX_SECONDS * 1000
envoyerImage(3, 'YWJj')
check(aucunEffet(), 'aucun relais ni accusé après expiration, même avant le prochain contrôle')

do
    local quitter = assert(handlers['gf_screen:quitter'], 'le bouton doit arrêter la seule vue de son auteur')
    arret(1, 'avant le test du bouton')
    appeler(1, { '3' })
    local numero = captures[3].params.session
    reinitialiser()
    env.source = 3
    quitter(numero)
    env.source = 2
    quitter(numero)
    env.source = 1
    quitter(tostring(numero))
    quitter(numero + 1)
    quitter({})
    quitter(nil)
    check(aucunEffet(), 'tiers, cible et requêtes obsolètes ignorés')
    quitter(numero)
    quitter(numero)
    check(#entriesVers('client', 'gf_screen:captureStop', 3) == 1, 'la cible cesse une seule fois de capturer')
    check(#entriesVers('client', 'gf_screen:viewStop', 1) == 1, 'le clic ferme uniquement sa vue')
    appeler(1, { '4', 'ultra' })
    reinitialiser()
    quitter(numero)
    check(aucunEffet(), 'ancienne fermeture reçue après un changement de cible')
    envoyerImage(4, 'test')
    check(#entriesVers('latent', 'gf_screen:frame', 1) == 1, 'nouvelle cible toujours visible')
    arret(1, 'après le test du bouton')
end

do
    local cle = assert(handlers['gf_screen:cle'], 'demande de nouvelle image clé après perte')
    appeler(1, { '3', 'ultra' })
    local numero = captures[3].params.session
    reinitialiser()
    env.source = 3
    cle(numero, 1)
    env.source = 2
    cle(numero, 1)
    env.source = 1
    cle(numero + 1, 1)
    cle(numero, 0)
    cle(numero, '1')
    cle(nil, nil)
    check(aucunEffet(), 'reprise interdite pour une autre vue ou une révision absente')
    for _ = 1, 100 do cle(numero, 1) end
    now = now + 999
    cle(numero, 1)
    local ordres = entriesVers('client', 'gf_screen:cle', 3)
    check(#ordres == 1 and #journal == 1, 'au plus une demande par seconde, uniquement vers la cible')
    check(dataExact(ordres[1], 2, { session = numero, revision = 1 }), 'aucune donnée administrateur transmise')
    now = now + 1
    cle(numero, 1)
    check(#entriesVers('client', 'gf_screen:cle', 3) == 2, 'nouvel essai autorisé à une seconde')
    appeler(1, { '3', 'haute' })
    reinitialiser()
    cle(numero, 1)
    check(aucunEffet(), 'ancienne qualité écartée')
    cle(numero, 2)
    check(#entriesVers('client', 'gf_screen:cle', 3) == 1, 'la nouvelle qualité peut reprendre')
    reinitialiser()
    now = now + MAX_SECONDS * 1000
    cle(numero, 2)
    check(aucunEffet(), 'vue expirée, même avant le contrôle périodique')
    arret(1, 'après reprise')
    reinitialiser()
    cle(numero, 2)
    check(aucunEffet(), 'une vue arrêtée ne commande plus la cible')
end

for _, phase in ipairs({ 1, 2 }) do
    appeler(1, { '3', 'haute' })
    local numero = captures[3].params.session
    reinitialiser()
    local appels, peut = 0, core.Peut
    core.Peut = function()
        appels = appels + 1
        if appels == phase then handlers['gf_screen:quitter'](numero) end
        return true
    end
    appeler(1, { '3', 'ultra' })
    core.Peut = peut
    check(#entriesVers('client', 'gf_screen:captureStop', 3) == 1, 'arrêt pendant la lecture du rôle')
    check(#entries('client', 'gf_screen:captureStart') == 0,
        'une commande de qualité en attente ne doit jamais rouvrir le direct après Quitter')
end

-- La dernière qualité demandée doit gagner, quel que soit l'ordre dans
-- lequel la base répond. Interrompre la commande à chacune de ses attentes.
for _, phase in ipairs({ 1, 2 }) do
    for _, premiereFinit in ipairs({ true, false }) do
        appeler(1, { '3', 'moyenne' })
        reinitialiser()
        local appels, peut = 0, core.Peut
        core.Peut = function()
            appels = appels + 1
            if appels == phase or appels == phase + 1 then coroutine.yield() end
            return true
        end
        local function reglage(preset)
            local co = coroutine.create(function() appeler(1, { '3', preset }) end)
            assert(coroutine.resume(co))
            assert(coroutine.status(co) == 'suspended')
            return co
        end
        local ultra, haute = reglage('ultra'), reglage('haute')
        local a, b = ultra, haute
        if not premiereFinit then a, b = b, a end
        assert(coroutine.resume(a))
        assert(coroutine.resume(b))
        core.Peut = peut
        local ordres = entriesVers('client', 'gf_screen:captureStart', 3)
        check(#ordres == 1 and ordres[1].data.preset == 'haute', 'seule la dernière qualité demandée repart')
        arret(1, 'après deux changements de qualité concurrents')
    end
end

do
    local jetons = {}
    env.exports.gf_db = dofile('tests/lua/lib/visites.lua')({
        uid = function(i) return 80000 + i end,
        route = function(uid) return uid - 80000 end,
        jeton = function(i) return jetons[i] end,
    })
    for _, i in ipairs({ 1, 3 }) do
        for _, phase in ipairs({ 1, 2 }) do
            reinitialiser()
            local appels, peut = 0, core.Peut
            core.Peut = function()
                appels = appels + 1
                if appels == phase then jetons[i] = 'nouvelle-' .. now end
                return true
            end
            appeler(1, { '80003' })
            core.Peut = peut
            check(appels >= phase and aucunEffet(),
                ('la visite %d change pendant le contrôle %d des droits'):format(i, phase))
        end
        for _, premier in ipairs({ 'image', 'cle', 'quitter', 'suivi' }) do
            reinitialiser()
            appeler(1, { '80003' })
            check(#entriesVers('client', 'gf_screen:captureStart', 3) == 1, 'nouvelle visite admise')
            local numero = captures[3].params.session
            reinitialiser()
            jetons[i] = 'suivante-' .. now
            env.source = 1
            if premier == 'image' then envoyerImage(3, 'sol')
            elseif premier == 'cle' then handlers['gf_screen:cle'](numero, 1)
            elseif premier == 'quitter' then handlers['gf_screen:quitter'](numero) end
            unePasse('changement de visite avant ' .. premier)
            check(#entries('latent', 'gf_screen:frame') + #entries('client', 'gf_screen:ack')
                + #entries('client', 'gf_screen:cle') == 0, 'aucune image, clé ou confirmation pendant le changement')
            check(#entriesVers('client', 'gf_screen:viewStop', 1) == (i == 1 and 0 or 1)
                and #entriesVers('client', 'gf_screen:captureStop', 3) == (i == 3 and 0 or 1),
                'seule la visite d’origine est prévenue de la fermeture')
            if i == 1 then check(#notices == 0, 'aucune notification à la visite suivante') end
        end
    end
    reinitialiser()
    appeler(1, { '80003' })
    local ancien = captures[3].params.session
    jetons[3] = 'retour'
    reinitialiser()
    appeler(2, { '80003' })
    check(captures[3].params.session ~= ancien, 'une vue obsolète ne réserve pas le compte suivant')
    check(#entriesVers('client', 'gf_screen:captureStop', 3) == 0, 'aucune fermeture adressée au nouvel arrivant')
    arret(2, 'après remplacement de visite sans playerDropped')
    -- Un départ ambigu doit être confirmé avant de détruire la vue
    -- qui vient de s'ouvrir ou de supprimer le relais de l'encodeur.
    for _, i in ipairs({ 1, 3 }) do
        jetons[i] = 'debut-' .. now
        reinitialiser()
        appeler(1, { '80003' })
        local numero = captures[3].params.session
        reinitialiser()
        depart(i)
        if suivant then suivant() end
        check(aucunEffet(), 'un départ tardif laisse le direct actif pour la visite ' .. i)
        envoyerImage(3, 'sol')
        check(#entriesVers('latent', 'gf_screen:frame', 1) == 1, 'direct encore acheminé')
        reinitialiser()
        depart(i)
        jetons[i] = 'fin-' .. now
        if suivant then suivant() end
        local arrets = entries('client', i == 1 and 'gf_screen:captureStop' or 'gf_screen:viewStop')
        check(#arrets == 1 and arrets[1].data == numero, 'arrêt de la seule vue concernée après vrai départ ' .. i)
        reinitialiser()
        unePasse('vérification après vrai départ ' .. i)
        check(aucunEffet(), 'aucun second arrêt après confirmation')
    end
    for _, suite in ipairs({ 'retour', 'remplacement' }) do
        appeler(1, { '80003' })
        local numero = captures[3].params.session
        reinitialiser()
        local meme = env.exports.gf_db.MemeSession
        env.exports.gf_db.MemeSession = function() error('coupure brève') end
        unePasse('présences momentanément indisponibles')
        check(aucunEffet(), 'aucun envoi sans confirmation des deux présences')
        env.exports.gf_db.MemeSession = meme
        if suite == 'remplacement' then jetons[3] = 'suivant' end
        envoyerImage(3, 'sol')
        check(aucunEffet(), 'aucune image en attente de fermeture')
        unePasse('fin de coupure sans redémarrage de ressource')
        local vues = entriesVers('client', 'gf_screen:viewStop', 1)
        local fins = entriesVers('client', 'gf_screen:captureStop', 3)
        check(#vues == 1 and vues[1].data == numero, 'fermeture de la vue initiale après coupure')
        check(#fins == (suite == 'retour' and 1 or 0) and (not fins[1] or fins[1].data == numero),
            'arrêt différé de la seule capture initiale')
        reinitialiser()
        unePasse('pas de seconde fermeture')
        check(aucunEffet(), 'aucun arrêt supplémentaire')
    end
    appeler(1, { '80003' })
    reinitialiser()
    local meme = env.exports.gf_db.MemeSession
    env.exports.gf_db.MemeSession = function() error('registre inaccessible') end
    unePasse('registre inaccessible avant l’arrêt')
    if eventHandlers.onResourceStop then eventHandlers.onResourceStop('gf_db') end
    env.exports.gf_db.MemeSession = meme
    check(#entriesVers('client', 'gf_screen:fermerVues', -1) == 1, 'fermeture générale sans identifiant')
    reinitialiser()
    envoyerImage(3, 'sol')
    check(aucunEffet(), 'les échanges ne reprennent pas avant une nouvelle commande')
end

do
    reinitialiser()
    env.exports.gf_db = dofile('tests/lua/lib/visites.lua')({
        uid = function(src) return src == 2 and 90002 or src end,
        route = function(uid) return uid == 90002 and 2 or uid end,
    })
    appeler(1, { '2' })
    check(#entriesVers('client', 'gf_screen:captureStart', 2) == 0, 'adresse seule refusée')
    reinitialiser()
    appeler(1, { '90002' })
    check(#entriesVers('client', 'gf_screen:captureStart', 2) == 1, 'capture adressée au moteur')
    local vue = entriesVers('client', 'gf_screen:viewStart', 1)
    check(#vue == 1 and vue[1].data.target == 90002, 'UID public pour la vue')
    arret(1, 'après une vue par UID')
    reinitialiser()
    env.GetResourceState = function() return 'stopped' end
    appeler(1, { '90002' })
    check(#entriesVers('client', 'gf_screen:captureStart', 2) == 0, 'aucune capture sans annuaire actif')
end

print(('%d test(s) réussi(s), 0 échec(s)'):format(ok))
