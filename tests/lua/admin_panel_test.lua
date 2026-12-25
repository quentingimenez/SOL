-- =============================================================================
--  Tests du panneau admin gf_admin : liste blanche des commandes et event serveur.
--  Lancement (depuis la racine du dépôt) : lua5.4 tests/lua/admin_panel_test.lua
--  Les chunks Lua sont chargés avec loadfile(path, 't', env) dans un environnement
--  simulé : ni FiveM, ni base de données, ni dépendance externe. Aucune règle
--  métier n'est recopiée ici : seul le contrat exposé est vérifié.
-- =============================================================================

local root = os.getenv('GF_ROOT') or '.'

local ok = 0

local function check(condition, message)
    if not condition then
        io.stderr:write(('ECHEC : %s\n'):format(tostring(message)))
        os.exit(1)
    end
    ok = ok + 1
end

-- ---------------------------------------------------------------------------
-- Données de fonctionnement et enregistrements du harnais.
-- ---------------------------------------------------------------------------
local jetons = {}
local admins = { [1] = true, [2] = false }
local modes = { [1] = 'staff', [2] = 'lobby', [3] = 'redzone' }
local teams = { [1] = 'A', [2] = 'B', [3] = 'A' }
local names = { [1] = 'Alpha', [2] = 'Bravo', [3] = 'Charlie' }
local pings = { [1] = 11, [2] = 22, [3] = 33 }

local notices = {}       -- { { src, message }, ... }
local prints = {}        -- lignes produites par le print de env
local events = {}        -- { { name, target, data }, ... }
local handlers = {}      -- RegisterNetEvent
local eventHandlers = {} -- AddEventHandler
local commands = {}      -- RegisterCommand : commands[nom] = handler

local now = 0

local catalogue = {
    { id = 'carbine', name = 'WEAPON_CARBINE', label = 'Carbine', category = 'rifle' },
    { id = 'pistol', name = 'WEAPON_PISTOL', label = 'Pistolet', category = 'pistol' },
}

-- Compteurs : l'ouverture du panneau lit les rôles en une seule fois (Roles), jamais par joueur (Role).
local rolesAppels, roleAppels = 0, 0
local core = {
    Peut = function(_, src) return admins[src] == true end,
    Role = function() roleAppels = roleAppels + 1 return 'joueur' end,
    Roles = function() rolesAppels = rolesAppels + 1 return {} end,
    Notify = function(_, src, message)
        notices[#notices + 1] = { src = src, message = message }
    end,
    GetMode = function(_, src) return modes[src] end,
    GetTeam = function(_, src) return teams[src] end,
    GetWeaponCatalog = function() return catalogue end,
}

-- gf_inventory : GiveWeaponToLocker(cible, arme, origine) -> ok, statut.
local dons = {}
local statutDon = 'granted'
local donsVoiture = {}
local statutVoiture = 'granted'
local inventaire = {
    GiveWeaponToLocker = function(_, cible, arme, origine)
        dons[#dons + 1] = { cible = cible, arme = arme, origine = origine }
        return statutDon == 'granted' or statutDon == 'already', statutDon
    end,
    GiveVehicleToLocker = function(_, cible, modele, origine)
        donsVoiture[#donsVoiture + 1] = { cible = cible, modele = modele, origine = origine }
        return statutVoiture == 'granted' or statutVoiture == 'already', statutVoiture
    end,
}

-- gf_vehicles : GetVehicles() -> liste déclarée (dépôt et pack carspack).
local vehicules = {
    GetVehicles = function()
        return {
            { model = 'gbbisonhf', label = 'Bison HF' },
            { model = 'senna', label = 'McLaren SENNA', marque = 'McLaren', rarete = 'epique', caisse = true },
        }
    end,
}

-- gf_stats : OffrirTrefles(cibles, montant, suite) -> suite(nbCredites).
local offres = {}
local stats = {
    OffrirTrefles = function(_, cibles, montant, suite)
        offres[#offres + 1] = { cibles = cibles, montant = montant }
        suite(#cibles)
    end,
}

local env = setmetatable({
    Service = { actif = function(id) return id == 1 end },
    source = 1,
    exports = { gf_db = dofile('tests/lua/lib/visites.lua')({
        uid = function(src) return src + 70000 end,
        route = function(uid) return uid - 70000 end,
        nom = function(src) return names[src] end,
        jeton = function(src) return jetons[src] end,
    }), gf_core = core, gf_inventory = inventaire, gf_stats = stats, gf_vehicles = vehicules },
    GetResourceState = function() return 'started' end,
    GetPlayers = function() return { '3', '1', '2' } end,
    GetPlayerName = function(id) return names[id] end,
    GetPlayerPing = function(id) return pings[id] end,
    GetGameTimer = function() return now end,
    SetTimeout = function(delai) assert(delai > 0 and delai <= 500) end,
    -- Journal des refus (audit.lua, chargé avant server.lua dans le manifeste).
    GfAudit = { preparer = function() return function() end end, refus = function() return false end },
    TriggerClientEvent = function(name, target, data, numero)
        events[#events + 1] = { name = name, target = target, data = data, numero = numero }
    end,
    RegisterNetEvent = function(name, handler) handlers[name] = handler end,
    AddEventHandler = function(name, handler) eventHandlers[name] = handler end,
    RegisterCommand = function(name, handler) commands[name] = handler end,
    print = function(...)
        local parts = {}
        for i = 1, select('#', ...) do parts[i] = tostring((select(i, ...))) end
        prints[#prints + 1] = table.concat(parts, ' ')
    end,
    CreateThread = function() end,
}, { __index = _G })

local base = root .. '/server-data/resources/[sol]/gf_admin/'
assert(loadfile(base .. 'commands.lua', 't', env))()
assert(loadfile(base .. '../gf_db/visites.lua', 't', env))()
assert(loadfile(base .. 'droits.lua', 't', env))()
assert(loadfile(base .. 'dons.lua', 't', env))()
assert(loadfile(base .. 'server.lua', 't', env))()

local build = assert(env.GFAdminCommands and env.GFAdminCommands.build, 'GFAdminCommands.build absent')
local opensUi = assert(env.GFAdminCommands.opensUi, 'GFAdminCommands.opensUi absent')
local demander = assert(handlers['gf_admin:requestData'], 'event gf_admin:requestData absent')
local numero = 0
local function requestData()
    numero = numero + 1
    demander(numero)
end
local onDrop = assert(eventHandlers.playerDropped, 'handler playerDropped absent')

for _, nom in ipairs({ 'kick', 'goto', 'bring', 'heal', 'freeze', 'announce', 'spectate' }) do
    check(type(commands[nom]) == 'function', ('RegisterCommand(%s) enregistré'):format(nom))
end

local function reinitialiser()
    notices = {}
    prints = {}
    events = {}
end

local function ligne(command, args, attendu)
    check(build(command, args) == attendu,
        ('build(%s) doit renvoyer « %s »'):format(tostring(command), tostring(attendu)))
end

local function refuse(command, args, label)
    check(build(command, args) == nil, ('build(%s) doit refuser : %s'):format(tostring(command), label))
end

local function sansIdentifiant(texte)
    return type(texte) ~= 'string' or not (
        texte:find('license:', 1, true) or texte:find('ip:', 1, true) or texte:find('discord:', 1, true))
end

local function tableSansIdentifiant(valeur, vu)
    if type(valeur) ~= 'table' then return sansIdentifiant(valeur) end
    vu = vu or {}
    if vu[valeur] then return true end
    vu[valeur] = true
    for cle, item in pairs(valeur) do
        if not tableSansIdentifiant(cle, vu) or not tableSansIdentifiant(item, vu) then return false end
    end
    return true
end

local function evenement(nom, cible)
    for _, e in ipairs(events) do
        if e.name == nom and e.target == cible then return e end
    end
    return nil
end

-- ---------------------------------------------------------------------------
-- A. Commandes valides : lignes exactes.
-- ---------------------------------------------------------------------------
ligne('setmode', { '3', 'attack' }, 'setmode 3 attack')
ligne('setmode', { '12', 'lobby' }, 'setmode 12 lobby')
ligne('setmode', { '7', 'redzone' }, 'setmode 7 redzone')
ligne('setteam', { '3', 'A' }, 'setteam 3 A')
ligne('setteam', { '12', 'B' }, 'setteam 12 B')
ligne('resetchar', { '3' }, 'resetchar 3')
ligne('give', { '3', 'carbine' }, 'give 3 carbine')
ligne('startround', {}, 'startround')
ligne('endmatch', {}, 'endmatch')
ligne('nextzone', {}, 'nextzone')
ligne('endgame', {}, 'endgame')
ligne('nextmap', {}, 'nextmap')
ligne('editor', {}, 'editor')
ligne('maps', {}, 'maps')
ligne('armes', {}, 'armes')

-- ---------------------------------------------------------------------------
-- A2. Nouvelles commandes : lignes exactes (liste blanche).
-- ---------------------------------------------------------------------------
ligne('kick', { '3' }, 'kick 3')
ligne('kick', { '3', 'triche' }, 'kick 3 triche')
ligne('goto', { '3' }, 'goto 3')
ligne('bring', { '3' }, 'bring 3')
ligne('heal', { '3' }, 'heal 3')
ligne('freeze', { '3' }, 'freeze 3')
ligne('announce', { 'Bonjour' }, 'announce Bonjour')
ligne('announce', { 'Redémarrage dans 5 minutes' }, 'announce Redémarrage dans 5 minutes')
ligne('announce', { string.rep('a', 120) }, 'announce ' .. string.rep('a', 120))
ligne('spectate', {}, 'spectate')
ligne('spectate', { '12' }, 'spectate 12')
ligne('screen', {}, 'screen')
ligne('screen', { '12' }, 'screen 12')
ligne('screen', { '12', 'haute' }, 'screen 12 haute')
ligne('screen', { '12', 'basse' }, 'screen 12 basse')
ligne('screen', { '12', 'moyenne' }, 'screen 12 moyenne')
ligne('screen', { '12', 'ultra' }, 'screen 12 ultra')
ligne('killcams', {}, 'killcams')

-- ---------------------------------------------------------------------------
-- B. Refus de la liste blanche.
-- ---------------------------------------------------------------------------
refuse('inconnue', {}, 'commande inconnue')
refuse('customveh', {}, 'menu du véhicule de base retiré de F10 (don de voiture à la place)')
refuse('setmode', { '3' }, 'argument manquant')
refuse('give', { '3' }, 'argument manquant')
refuse('resetchar', {}, 'argument manquant')
refuse('setteam', { '3' }, 'argument manquant')
refuse('setmode', { '3', 'attack', 'x' }, 'argument en trop')
refuse('startround', { 'x' }, 'argument en trop')
refuse('resetchar', { '3', 'x' }, 'argument en trop')
refuse('resetchar', { '0' }, 'id zéro')
refuse('resetchar', { '-1' }, 'id négatif')
refuse('resetchar', { '3a' }, 'id non numérique')
refuse('give', { '0', 'carbine' }, 'id zéro')
refuse('give', { '-1', 'carbine' }, 'id négatif')
refuse('give', { '3a', 'carbine' }, 'id non numérique')
refuse('setmode', { '3', 'zombie' }, 'mode inconnu')
refuse('setteam', { '3', 'C' }, 'équipe inconnue')
refuse('give', { '3', 'carb ine' }, 'espace dans l’arme')
refuse('give', { '3', 'carbine;' }, 'point-virgule dans l’arme')
refuse('setmode', { 3, 'attack' }, 'id non chaîne')
refuse('give', { '3', 42 }, 'arme non chaîne')
refuse('resetchar', { true }, 'id booléen')
refuse('setmode', '3 attack', 'args non table')

-- ---------------------------------------------------------------------------
-- B2. Refus des nouvelles commandes.
-- ---------------------------------------------------------------------------
refuse('kick', {}, 'kick sans id')
refuse('kick', { '0' }, 'kick id zéro')
refuse('kick', { '-1' }, 'kick id négatif')
refuse('kick', { '3a' }, 'kick id non numérique')
refuse('kick', { '3', 'triche', 'en plus' }, 'kick trois arguments')
refuse('kick', { '3', true }, 'kick raison non chaîne')
refuse('kick', { 3, 'triche' }, 'kick id non chaîne')
refuse('goto', {}, 'goto sans argument')
refuse('goto', { '3', 'x' }, 'goto argument en trop')
refuse('goto', { 3 }, 'goto id non chaîne')
refuse('bring', {}, 'bring sans argument')
refuse('bring', { '3', 'x' }, 'bring argument en trop')
refuse('heal', {}, 'heal sans argument')
refuse('heal', { '3', 'x' }, 'heal argument en trop')
refuse('freeze', {}, 'freeze sans argument')
refuse('freeze', { '3', 'x' }, 'freeze argument en trop')
refuse('announce', {}, 'announce sans argument')
refuse('announce', { string.rep('a', 121) }, 'announce 121 caractères')
refuse('spectate', { '0' }, 'spectate id zéro')
refuse('spectate', { '-1' }, 'spectate id négatif')
refuse('spectate', { '3a' }, 'spectate id non numérique')
refuse('spectate', { 3 }, 'spectate id non chaîne')
refuse('spectate', { true }, 'spectate id booléen')
refuse('spectate', { '3', 'x' }, 'spectate deux arguments')
refuse('spectate', { [2] = '12' }, 'spectate table trouée (index 1 absent)')
refuse('spectate', { [1] = '12', [3] = 'x' }, 'spectate table trouée (index 2 absent)')
refuse('spectate', { id = '12' }, 'spectate table non positionnelle')
refuse('spectate', '12', 'spectate args non table')
refuse('screen', { '0' }, 'screen id zéro')
refuse('screen', { '-1' }, 'screen id négatif')
refuse('screen', { '3a' }, 'screen id non numérique')
refuse('screen', { 3 }, 'screen id non chaîne')
refuse('screen', { true }, 'screen id booléen')
refuse('screen', { '12', 'turbo' }, 'préréglage inconnu')
refuse('screen', { '12', 'haute', 'x' }, 'screen trois arguments')
refuse('screen', { [2] = '12' }, 'screen table trouée (index 1 absent)')
refuse('screen', { [1] = '12', [3] = 'x' }, 'screen table trouée (index 2 absent)')
refuse('screen', { id = '12' }, 'screen table non positionnelle')
refuse('screen', '12', 'screen args non table')
refuse('killcams', { '12' }, 'killcams avec un identifiant')
refuse('killcams', { 'x' }, 'killcams avec un texte')

-- ---------------------------------------------------------------------------
-- C. Normalisation de l'arme (mise en minuscules avant contrôle).
-- ---------------------------------------------------------------------------
ligne('give', { '3', 'CARBINE' }, 'give 3 carbine')
ligne('give', { '3', 'Weapon_Carbine' }, 'give 3 weapon_carbine')

-- ---------------------------------------------------------------------------
-- C2. Nettoyage du texte libre : séparateurs, espaces, troncature à 80.
-- ---------------------------------------------------------------------------
ligne('kick', { '3', '   ' }, 'kick 3')
ligne('kick', { '3', ' ; | \\ ` " ' }, 'kick 3')
local ligneKickPropre = assert(build('kick', { '3', 'Triche ; | \\ ` " \n' }))
ligne('kick', { '3', 'Triche ; | \\ ` " \n' }, 'kick 3 Triche')
check(ligneKickPropre:find('[;|\\`"\r\n]') == nil,
    'kick : la ligne ne contient ni séparateur ni saut de ligne')
ligne('kick', { '3', string.rep('a', 100) }, 'kick 3 ' .. string.rep('a', 80))
check(#(assert(build('kick', { '3', string.rep('a', 100) }))) == 7 + 80,
    'kick : raison tronquée à exactement 80 caractères')
ligne('announce', { 'Salut ; | \\ ` " monde' }, 'announce Salut monde')
refuse('announce', { string.rep('a', 121) .. ' ' }, 'announce 121 caractères après normalisation')
refuse('announce', { string.rep('a', 120) .. '\na' }, 'announce 121 caractères avec saut de ligne')

-- ---------------------------------------------------------------------------
-- C3. Injection : aucune ligne produite ne contient ';' ni saut de ligne.
-- ---------------------------------------------------------------------------
local casInjection = {
    { 'kick', { '3', 'Triche;|\\`"\r\nnext' } },
    { 'kick', { '3', 'a\nb\rc;d|e\\f`g"h' } },
    { 'announce', { 'A;B|C\\D`E"F\r\nG' } },
    { 'announce', { '\n ; \r' } },
    { 'goto', { '3\n' } },
    { 'setmode', { '3', 'attack\n' } },
}
local injectionPropre = true
local lignesInspectees = 0
for _, cas in ipairs(casInjection) do
    local ligne = build(cas[1], cas[2])
    if ligne ~= nil then
        lignesInspectees = lignesInspectees + 1
        if ligne:find(';', 1, true) or ligne:find('[\r\n]') then
            injectionPropre = false
        end
    end
end
check(lignesInspectees > 0, 'injection : au moins une ligne produite à inspecter')
check(injectionPropre, 'injection : aucune ligne ne contient ; \\r ou \\n')

-- ---------------------------------------------------------------------------
-- D. Commandes qui ouvrent une autre interface.
-- ---------------------------------------------------------------------------
check(opensUi('editor') == true, 'opensUi(editor) vrai')
check(opensUi('maps') == true, 'opensUi(maps) vrai')
check(opensUi('customveh') == false, 'opensUi(customveh) faux : commande retirée')
check(opensUi('armes') == true, 'opensUi(armes) vrai')
check(opensUi('spectate') == true, 'opensUi(spectate) vrai')
check(opensUi('screen') == true, 'opensUi(screen) vrai')
check(opensUi('killcams') == true, 'opensUi(killcams) vrai')
check(opensUi('setmode') == false, 'opensUi(setmode) faux')
check(opensUi('give') == false, 'opensUi(give) faux')
check(opensUi('startround') == true, 'startround libère le focus pour la confirmation')
check(opensUi('inconnue') == false, 'opensUi(commande inconnue) faux')

-- ---------------------------------------------------------------------------
-- E. F10 reste silencieux sans rôle, y compris si le joueur insiste.
reinitialiser()
local peut = core.Peut
local controles = 0
core.Peut = function(self, id, action)
    controles = controles + 1
    return peut(self, id, action)
end
now = 1000
env.source = 2
requestData()
requestData()
check(controles == 1, 'F10 : une seule vérification en 500 ms')
now = 1500
requestData()
check(controles == 2, 'F10 : droit revérifié après le délai')
check(#notices == 0 and #events == 0 and #prints == 0, 'sans rôle : aucun message, aucune ouverture')
core.Peut = peut

-- Le même joueur devenu staff reçoit uniquement la confirmation à l’accueil.
admins[2] = true
now = 2000
env.source = '2'
requestData()
check(#events == 1 and evenement('gf_admin:proposerService', 2) ~= nil, 'staff : demande de prise de service')
check(#notices == 0 and evenement('gf_admin:data', 2) == nil, 'pas de panneau avant la prise de service')
for _, mode in ipairs({ 'attack', 'redzone', 'domination' }) do
    modes[2] = mode
    now = now + 1000
    local avant = #events
    requestData()
    check(#events == avant + 1 and evenement('gf_admin:proposerService', 2) ~= nil, 'F10 depuis ' .. mode)
end
local actifInitial = env.Service.actif
env.Service.actif = function(id) return id == 2 end
requestData()
check(evenement('gf_admin:data', 2) ~= nil, 'second F10 immédiat après confirmation')
env.Service.actif = actifInitial
modes[2] = 'lobby'
reinitialiser()
admins[2] = false
env.source = 2
now = 2500
requestData()
check(#events == 0 and #notices == 0, 'retrait du rôle : F10 redevient silencieux')

-- ---------------------------------------------------------------------------
-- F. Admin : données triées, champs exacts, catalogue d'armes, aucun denied.
-- ---------------------------------------------------------------------------
reinitialiser()
now = 2100
env.source = 1
requestData()

check(#events == 1, 'admin : un seul événement')
local dataEvent = events[1]
check(dataEvent and dataEvent.numero == numero, 'la réponse du panneau vise la demande en cours')
check(dataEvent ~= nil and dataEvent.name == 'gf_admin:data' and dataEvent.target == 1,
    'admin : gf_admin:data vers 1')
check(evenement('gf_admin:denied', 1) == nil, 'admin : aucun gf_admin:denied')
check(#notices == 0, 'admin : aucune notification')

local data = dataEvent and dataEvent.data
check(type(data) == 'table' and type(data.players) == 'table', 'admin : structure data.players')
check(#data.players == 3, 'admin : trois joueurs')
check(type(data.vehicles) == 'table' and #data.vehicles == 2 and data.vehicles[2].model == 'senna'
    and data.vehicles[2].label == 'McLaren SENNA' and data.vehicles[2].marque == 'McLaren',
    'admin : voitures déclarées envoyées au panneau (modèle, nom, marque)')

local attendus = {
    { uid = 70001, name = 'Alpha', mode = 'service', team = 'A', ping = 11 },
    { uid = 70002, name = 'Bravo', mode = 'lobby', team = 'B', ping = 22 },
    { uid = 70003, name = 'Charlie', mode = 'redzone', team = 'A', ping = 33 },
}
-- « role » est un libellé de rôle affiché dans la liste : ce n'est pas un identifiant.
local champsAttendus = { uid = true, name = true, mode = true, team = true, ping = true, role = true }

local function joueurExact(p, attendu)
    if type(p) ~= 'table' then return false end
    local compte = 0
    for cle in pairs(p) do
        compte = compte + 1
        if not champsAttendus[cle] then return false end
    end
    if compte ~= 6 then return false end
    return p.uid == attendu.uid and p.name == attendu.name and p.mode == attendu.mode
        and p.team == attendu.team and p.ping == attendu.ping and p.role == 'joueur'
end

for i = 1, 3 do
    check(joueurExact(data.players[i], attendus[i]), ('admin : joueur %d exact et trié'):format(i))
end

check(data.weapons == catalogue, 'admin : catalogue d’armes attendu')
check(#data.weapons == 2, 'admin : catalogue non vide')

local clesPropres = true
for _, p in ipairs(data.players) do
    for cle in pairs(p) do
        if not sansIdentifiant(cle) then clesPropres = false end
    end
end
check(clesPropres, 'admin : aucun identifiant parmi les clés des joueurs')

-- ---------------------------------------------------------------------------
-- G. Rate-limit : une requête / 500 ms, oubliée à la déconnexion.
-- ---------------------------------------------------------------------------
reinitialiser()
now = 2100
env.source = 1
requestData()
check(#events == 0, 'rate-limit : second appel immédiat ignoré')

now = 2600
requestData()
check(#events == 1 and events[1].name == 'gf_admin:data' and events[1].target == 1,
    'rate-limit : nouvel data après 500 ms')

reinitialiser()
env.source = 1
onDrop()
requestData()
check(#events == 1 and events[1].name == 'gf_admin:data' and events[1].target == 1,
    'rate-limit : data immédiat après playerDropped')

-- ---------------------------------------------------------------------------
-- H. Aucun identifiant ne fuit dans les notices, prints ou événements.
-- ---------------------------------------------------------------------------
local propres = true
for _, notice in ipairs(notices) do
    if not sansIdentifiant(notice.message) then propres = false end
end
check(propres, 'aucun identifiant dans les notifications')

propres = true
for _, line in ipairs(prints) do
    if not sansIdentifiant(line) then propres = false end
end
check(propres, 'aucun identifiant dans les prints')

propres = true
for _, e in ipairs(events) do
    if not sansIdentifiant(e.name) or not tableSansIdentifiant(e.data) then propres = false end
end
check(propres, 'aucun identifiant dans les événements')

-- ---------------------------------------------------------------------------
-- Don d'arme du panneau : événement serveur, résultat renvoyé au panneau.
-- ---------------------------------------------------------------------------
local donner = assert(handlers['gf_admin:give'], 'event gf_admin:give absent')
local function resultatDon()
    local e = evenement('gf_admin:giveResult', 1)
    return e and e.data or {}
end

reinitialiser(); dons = {}; statutDon = 'granted'
env.source = 1
donner(70003, 'carbine')
check(#dons == 1 and dons[1].cible == 70003 and dons[1].arme == 'carbine' and dons[1].origine == 'admin',
    'don : arme donnée au joueur choisi, origine admin')
check(resultatDon().ok == true and resultatDon().message:find('Carbine', 1, true)
    and resultatDon().message:find('Charlie', 1, true), 'don : réussite affichée au panneau')
local prevenu = false
for _, n in ipairs(notices) do if n.src == 3 then prevenu = true end end
check(prevenu, 'don : le joueur est prévenu')

reinitialiser(); statutDon = 'already'
donner(70003, 'carbine')
check(resultatDon().ok == false and resultatDon().message:find('déjà', 1, true), 'don : arme déjà possédée signalée')

reinitialiser(); dons = {}
donner(70003, 'inconnue')
check(#dons == 0 and resultatDon().ok == false, 'don : arme hors catalogue refusée sans appel')
reinitialiser(); dons = {}
donner(99, 'carbine')
check(#dons == 0 and resultatDon().ok == false, 'don : joueur absent refusé sans appel')

reinitialiser(); dons = {}
env.source = 2
donner(70003, 'carbine')
check(#dons == 0 and evenement('gf_admin:giveResult', 2) == nil, 'don : non-admin ignoré')
env.source = 1

-- ---------------------------------------------------------------------------
-- Trèfles offerts depuis le panneau : un joueur ou tous les joueurs connectés.
-- ---------------------------------------------------------------------------
local offrirTrefles = assert(handlers['gf_admin:trefles'], 'event gf_admin:trefles absent')
local function resultatTrefles()
    local e = evenement('gf_admin:trefleResult', 1)
    return e and e.data or {}
end

reinitialiser(); offres = {}
env.source = 1
offrirTrefles(70003, 500)
check(#offres == 1 and #offres[1].cibles == 1 and offres[1].cibles[1] == 70003 and offres[1].montant == 500,
    'trèfles : 500 offerts au joueur choisi')
check(resultatTrefles().ok == true and resultatTrefles().message:find('Charlie', 1, true), 'trèfles : réussite affichée')

reinitialiser(); offres = {}
offrirTrefles('tous', 250)
check(#offres == 1 and #offres[1].cibles == 3, 'trèfles : offerts à tous les joueurs connectés')
check(offres[1].cibles[1] == 70003 and offres[1].cibles[2] == 70001 and offres[1].cibles[3] == 70002,
    'trèfles : tout le monde est désigné par UID')
check(resultatTrefles().message:find('3 joueurs', 1, true), 'trèfles : nombre de joueurs crédités affiché')

reinitialiser(); offres = {}
offrirTrefles(70003, 0)
offrirTrefles(70003, 2000000)
offrirTrefles(99, 100)
check(#offres == 0 and resultatTrefles().ok == false, 'trèfles : montant ou joueur invalide refusé sans appel')

reinitialiser(); offres = {}
env.source = 2
offrirTrefles('tous', 100)
check(#offres == 0 and evenement('gf_admin:trefleResult', 2) == nil, 'trèfles : non-admin ignoré')
env.source = 1

-- ---------------------------------------------------------------------------
-- Don de voiture (onglet OUTILS, ex-« véhicule de base ») : à un joueur ou à soi.
-- ---------------------------------------------------------------------------
local donnerVoiture = assert(handlers['gf_admin:giveVehicle'], 'event gf_admin:giveVehicle absent')
local function resultatVoiture()
    local e = evenement('gf_admin:vehicleResult', 1)
    return e and e.data or {}
end

reinitialiser(); donsVoiture = {}; statutVoiture = 'granted'
env.source = 1
donnerVoiture(70003, 'senna')
check(#donsVoiture == 1 and donsVoiture[1].cible == 70003 and donsVoiture[1].modele == 'senna'
    and donsVoiture[1].origine == 'admin', 'voiture : donnée au joueur choisi, origine admin')
check(resultatVoiture().ok == true and resultatVoiture().message:find('McLaren SENNA', 1, true)
    and resultatVoiture().message:find('Charlie', 1, true), 'voiture : réussite affichée au panneau')
local voiturePrevenu = false
for _, n in ipairs(notices) do if n.src == 3 and n.message:find('SENNA', 1, true) then voiturePrevenu = true end end
check(voiturePrevenu, 'voiture : le joueur est prévenu')

reinitialiser(); donsVoiture = {}
donnerVoiture('moi', 'senna')
check(#donsVoiture == 1 and donsVoiture[1].cible == 70001, 'voiture : « moi » vise l’admin lui-même')

reinitialiser(); statutVoiture = 'already'
donnerVoiture(70003, 'senna')
check(resultatVoiture().ok == false and resultatVoiture().message:find('déjà', 1, true), 'voiture : déjà possédée signalée')
statutVoiture = 'granted'

reinitialiser(); donsVoiture = {}
donnerVoiture(70003, 'inconnue')
donnerVoiture(99, 'senna')
check(#donsVoiture == 0 and resultatVoiture().ok == false, 'voiture : modèle inconnu ou joueur absent refusé sans appel')

reinitialiser(); donsVoiture = {}
env.source = 2
donnerVoiture(70003, 'senna')
check(#donsVoiture == 0 and evenement('gf_admin:vehicleResult', 2) == nil, 'voiture : non-admin ignoré')
env.source = 1

-- ---------------------------------------------------------------------------
-- F. Ouverture du panneau : un seul appel groupé des rôles, aucun appel par joueur.
-- ---------------------------------------------------------------------------
reinitialiser()
now = 900000
env.source = 1
rolesAppels, roleAppels = 0, 0
requestData()
check(rolesAppels == 1, 'ouverture : une seule lecture groupée des rôles (Roles)')
check(roleAppels == 0, 'ouverture : aucun appel de rôle par joueur (Role)')
env.source = 1

reinitialiser(); dons = {}; offres = {}
donner(3, 'carbine')
offrirTrefles(3, 5)
check(#dons == 0 and #offres == 0, 'un numéro de connexion ne remplace jamais un UID')

do
    local avantArme, avantVoiture = core.GetWeaponCatalog, vehicules.GetVehicles
    local preparer = env.GfAudit.preparer
    for _, acteur in ipairs({ 1, 3 }) do
        reinitialiser()
        dons, donsVoiture, offres = {}, {}, {}
        core.GetWeaponCatalog = function() jetons[acteur] = 'arme' return avantArme() end
        donner(70003, 'carbine')
        check(#dons == 0, 'aucun don si une visite change pendant le catalogue des armes')
        core.GetWeaponCatalog = avantArme
        vehicules.GetVehicles = function() jetons[acteur] = 'voiture' return avantVoiture() end
        donnerVoiture(70003, 'senna')
        check(#donsVoiture == 0, 'aucun don si une visite change pendant le catalogue des voitures')
        vehicules.GetVehicles = avantVoiture
        env.GfAudit.preparer = function(_, action) jetons[acteur] = action return preparer() end
        donner(70003, 'carbine')
        donnerVoiture(70003, 'senna')
        offrirTrefles(70003, 7)
        check(#dons == 0 and #donsVoiture == 0 and #offres == 0, 'aucun don après changement au journal')
        env.GfAudit.preparer = preparer
    end
    local arme, voiture = inventaire.GiveWeaponToLocker, inventaire.GiveVehicleToLocker
    local gardes = {}
    local function recevoir(_, _, _, _, present)
        gardes[#gardes + 1] = present
        return false, 'unavailable'
    end
    inventaire.GiveWeaponToLocker, inventaire.GiveVehicleToLocker = recevoir, recevoir
    donner(70003, 'carbine')
    donnerVoiture(70003, 'senna')
    check(#gardes == 2 and gardes[1]() and gardes[2](), 'chaque remise F10 vérifie la présence de l’auteur')
    jetons[1] = 'retour'
    check(not gardes[1]() and not gardes[2](), 'garde périmée après retour de l’auteur')
    inventaire.GiveWeaponToLocker, inventaire.GiveVehicleToLocker = arme, voiture
    local db = env.exports.gf_db
    local route, session, encore = db.Route, db.Session, db.MemeSession
    db.Route = function() return 2 end
    donner(70003, 'carbine')
    check(#dons == 0, 'refus en cas de divergence entre UID et visite')
    db.Route = function() error('redémarrage') end
    donnerVoiture(70003, 'senna')
    check(#donsVoiture == 0, 'annuaire arrêté au moment du don')
    db.Route = route
    db.MemeSession = function() error('redémarrage') end
    donner(70003, 'carbine')
    db.Session = function() error('redémarrage') end
    donner(70003, 'carbine')
    check(#dons == 0, 'registre arrêté, aucune remise')
    db.Session, db.MemeSession = session, encore
end

reinitialiser()
local suiteDon
stats.OffrirTrefles = function(_, _, _, suite) suiteDon = suite end
offrirTrefles(70003, 10)
jetons[1] = 'nouvelle visite'
suiteDon(1)
check(#events == 0, 'pas de réponse à la prochaine visite du staff')

now = now + 5000
core.Roles = function() jetons[1] = 'autre visite' return {} end
requestData()
check(#events == 0, 'la lecture groupée ne livre pas le panneau à la prochaine visite')
core.Roles = function() return {} end
local avantPermission = core.Peut
for _, moment in ipairs({'proposition', 'ouverture', 'validation', 'véhicules'}) do
    reinitialiser()
    local appels = 0
    now = now + 5000
    env.source = moment == 'proposition' and 2 or 1
    admins[2] = true
    local function reloger() jetons[env.source] = moment end
    core.Peut = function(_, _, droit)
        if droit == 'panneau' then
            appels = appels + 1
            if appels == (moment == 'validation' and 2 or 1) and moment ~= 'véhicules' then reloger() end
        end
        return true
    end
    if moment == 'véhicules' then vehicules.GetVehicles = function() reloger() return {} end end
    requestData()
    check(#events == 0, 'réponse F10 supprimée au changement de visite pendant ' .. moment)
end
core.Peut = avantPermission
print(('%d test(s) réussi(s), 0 échec(s)'):format(ok))
