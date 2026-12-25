-- =============================================================================
--  Places de la redzone : 100 joueurs au plus (ADR 0016).
--
--  Partie 1 : règle pure (gf_core/modes.lua, refusPlaces), avec des suites
--  d'entrées et de sorties au hasard (graine fixe).
--  Partie 2 : les VRAIS serveurs de gf_core, gf_redzone et gf_lobby reliés par
--  un même bus d'événements ; toutes les entrées passent par eux (commande
--  redzone, setmode admin, lancement d'escouade, reconnexion).
--  Lancement : lua5.4 tests/lua/redzone_places_test.lua
-- =============================================================================
package.path = (os.getenv('GF_ROOT') or '.') .. '/tests/lua/lib/?.lua;' .. package.path
local T = require('assert')
local B = require('lobby_base')
local F = require('fivem')

local BASE = 'server-data/resources/[sol]/'

-- ================================================================= 1. Règle pure
local pur = F.sandbox({})
pur:load(BASE .. 'gf_core/modes.lua')
local M = pur.env.GfModes

local function registre(max)
    local r = M.new()
    M.register(r, 'redzone', { label = 'Redzone', bucket = 2, maxPlayers = max }, 'gf_redzone')
    return r
end

-- n joueurs dans la redzone (ids à partir de 1001), plus du monde ailleurs.
local function occupation(n)
    local modes = { [1] = 'lobby', [2] = 'lobby', [3] = 'lobby', [4] = 'lobby', [5] = 'attack' }
    for i = 1, n do modes[1000 + i] = 'redzone' end
    return modes
end

do -- contrat du mode : maxPlayers facultatif, entier positif sinon
    local r = M.new()
    local function contrat(max) return { label = 'X', bucket = 3, maxPlayers = max } end
    T.equal(M.register(r, 'libre', contrat(nil)), true, 'maxPlayers absent : accepté')
    T.equal(M.register(r, 'cent', contrat(100)), true, 'maxPlayers 100 : accepté')
    T.equal(M.register(r, 'un', contrat(1)), true, 'maxPlayers 1 : accepté')
    for _, invalide in ipairs({ 0, -1, 1.5, '100', math.huge, true }) do
        local ok, raison = M.register(r, 'faux', contrat(invalide))
        T.equal(ok, false, 'maxPlayers ' .. tostring(invalide) .. ' refusé')
        T.equal(raison, 'maxPlayers invalide', 'raison pour ' .. tostring(invalide))
    end
end

do -- un joueur seul
    local r = registre(100)
    T.equal(M.refusPlaces(r, 'redzone', occupation(0), { 1 }), nil, 'vide : entrée libre')
    T.equal(M.refusPlaces(r, 'redzone', occupation(99), { 1 }), nil, 'dernière place : libre')
    T.equal(M.refusPlaces(r, 'redzone', occupation(100), { 1 }), 'Redzone pleine (100/100).', 'pleine')
    T.equal(M.refusPlaces(r, 'redzone', occupation(120), { 1 }), 'Redzone pleine (120/100).',
        'au-dessus du plafond (plafond baissé entre-temps)')
end

do -- escouade : entière ou pas du tout
    local r = registre(100)
    T.equal(M.refusPlaces(r, 'redzone', occupation(96), { 1, 2, 3, 4 }), nil, '4 places pour 4')
    T.equal(M.refusPlaces(r, 'redzone', occupation(97), { 1, 2, 3, 4 }),
        'Redzone : pas assez de places pour ton escouade (97/100, il en faut 4).', '3 places pour 4')
    T.equal(M.refusPlaces(r, 'redzone', occupation(99), { 1, 2 }),
        'Redzone : pas assez de places pour ton escouade (99/100, il en faut 2).', '1 place pour 2')
    T.equal(M.refusPlaces(r, 'redzone', occupation(100), { 1, 2 }), 'Redzone pleine (100/100).',
        'pleine : même message pour une escouade')
end

do -- un joueur déjà dans le mode garde sa place et n'en demande pas
    local r = registre(100)
    T.equal(M.refusPlaces(r, 'redzone', occupation(100), { 1001 }), nil, 'déjà dedans, pleine')
    T.equal(M.refusPlaces(r, 'redzone', occupation(120), { 1001, 1002 }), nil, 'déjà dedans, au-dessus du plafond')
    T.equal(M.refusPlaces(r, 'redzone', occupation(99), { 1001, 1 }), nil, 'un dedans, un dehors : une place suffit')
    T.equal(M.refusPlaces(r, 'redzone', occupation(98), { 1, 1, 2 }), nil, 'un joueur cité deux fois compte une fois')
    T.equal(M.refusPlaces(r, 'redzone', occupation(100), {}), nil, 'personne à faire entrer')
end

do -- modes sans plafond
    local r = registre(nil)
    T.equal(M.refusPlaces(r, 'redzone', occupation(500), { 1 }), nil, 'mode sans plafond')
    T.equal(M.refusPlaces(r, 'lobby', occupation(500), { 1001 }), nil, 'mode inconnu du registre (lobby)')
end

-- Suites au hasard : jamais plus de `max` joueurs, une escouade entre entière
-- ou pas du tout, et un refus veut toujours dire qu'il manquait des places.
for graine = 1, 40 do
    math.randomseed(graine)
    local max = math.random(1, 12)
    local r, modes, n = registre(max), {}, 0
    local function compter()
        local total = 0
        for _, mode in pairs(modes) do if mode == 'redzone' then total = total + 1 end end
        return total
    end
    local ok, pourquoi = true, nil
    for _ = 1, 400 do
        local tirage = math.random(3)
        if tirage == 1 then -- sortie ou déconnexion d'un joueur présent
            local src = next(modes)
            if src then modes[src] = math.random(2) == 1 and 'lobby' or nil end
        else
            local escouade = {}
            for _ = 1, math.random(1, 4) do
                n = n + 1
                escouade[#escouade + 1] = n
                modes[n] = 'lobby'
            end
            local avant = compter()
            local refus = M.refusPlaces(r, 'redzone', modes, escouade)
            if refus == nil then
                for _, src in ipairs(escouade) do modes[src] = 'redzone' end
            elseif avant + #escouade <= max then
                ok, pourquoi = false, 'refus alors que la place suffisait : ' .. refus
            end
        end
        if compter() > max then ok, pourquoi = false, 'plafond dépassé' end
        if not ok then break end
    end
    T.check(ok, ('graine %d, plafond %d : %s'):format(graine, max, tostring(pourquoi)))
end

-- ============================================================ 2. Vrais serveurs
local function vecteur(x, y, z)
    return setmetatable({ x = x, y = y, z = z or 0.0 }, {
        __sub = function(a, b) return vecteur(a.x - b.x, a.y - b.y, 0.0) end,
        __len = function(a) return math.sqrt(a.x * a.x + a.y * a.y) end,
    })
end

local function nouveauServeur()
    local s = { en_ligne = {}, admins = {}, buckets = {}, journal = {}, bus = {}, arretees = {},
        attaqueOuverte = true }
    local bacs, commandes = {}, {}
    local invoquant = nil
    local horloge = 1000

    -- Bus commun : un TriggerEvent atteint les trois ressources, dans l'ordre
    -- de démarrage de server.cfg (gf_core, gf_lobby, gf_redzone).
    local function diffuser(nom, ...)
        if nom == 'gf:modeJoined' or nom == 'gf:modeLeft' then
            s.bus[#s.bus + 1] = ('%s %s %s'):format(nom, tostring((...)), tostring((select(2, ...))))
        end
        for _, bac in ipairs(bacs) do
            for _, fn in ipairs(bac.events[nom] or {}) do fn(...) end
        end
    end

    local exportsCore = setmetatable({}, { __index = function(_, nom)
        return function(_, ...)
            local fn = assert(bacs[1].provided[nom], 'export gf_core absent : ' .. nom)
            return fn(...)
        end
    end })

    local function bac(ressource, exportsVus)
        local rien = function() end
        local sb = F.sandbox({ resource = ressource, exports = exportsVus, globals = {
            TriggerEvent = diffuser,
            print = function(texte) s.journal[#s.journal + 1] = tostring(texte) end,
            os = setmetatable({ time = function() return horloge end }, { __index = os }),
            json = B.json,
            promise = { new = function() return { resolve = function() end } end },
            MySQL = { query = B.nouvelleBase().query, single = { await = function() return nil end } },
            vector2 = vecteur, vector3 = vecteur,
            GetResourceState = function(nom)
                if s.arretees[nom] then return 'stopped' end
                if nom == 'gf_db' or nom == 'gf_redzone' or nom == 'gf_attack' or nom == 'gf_lobby' then return 'started' end
                return 'missing'
            end,
            GetInvokingResource = function() return invoquant end,
            GetConvar = function(_, defaut) return defaut end,
            GetPlayerName = function(src) return s.en_ligne[src] and ('Joueur' .. src) or nil end,
            GetNumPlayerIndices = function() return 0 end,
            GetPlayers = function()
                local liste = {}
                for src in pairs(s.en_ligne) do liste[#liste + 1] = tostring(src) end
                return liste
            end,
            GetPlayerIdentifiers = function(src) return { 'license:' .. src } end,
            IsPlayerAceAllowed = function(src) return s.admins[src] == true end,
            RegisterCommand = function(nom, fn) commandes[nom] = fn end,
            SetPlayerRoutingBucket = function(src, b) s.buckets[src] = b end,
            SetRoutingBucketPopulationEnabled = rien,
            AddStateBagChangeHandler = rien,
            GetPlayerPed = function() return 0 end,
        } })
        sb.env._G = sb.env -- gf_core lit ses modules par _G.Validation, _G.RateLimit…
        bacs[#bacs + 1] = sb
        return sb
    end

    s.core = bac('gf_core', { gf_db = B.gf_db, gf_attack = { CanJoin = function() return s.attaqueOuverte end } })
    s.core:load(BASE .. 'gf_db/visites.lua')
    for _, f in ipairs({ 'config', 'config_serveur', 'config_degats', 'validation', 'rate_limit', 'shot_validation', 'state_guard',
        'droits', 'bans_pur', 'roles', 'joueurs', 'modes', 'server_modes', 'apparition', 'server_apparition', 'server_armes', 'depart_combat', 'server' }) do
        s.core:load(BASE .. 'gf_core/' .. f .. '.lua')
    end

    s.lobby = bac('gf_lobby', { gf_core = exportsCore, gf_db = B.gf_db, gf_attack = {
        CanJoin = function() return s.attaqueOuverte end,
        GetMapChoices = function() return { { id = 'a', name = 'Alpha' } } end,
    } })
    s.lobby:load(BASE .. 'gf_db/visites.lua')
    for _, f in ipairs({ 'config', 'config_serveur', 'queue', 'diffusion', 'etat', 'character_store', 'characters', 'fichier',
        'escouade', 'lancement', 'server' }) do
        B.charger(s.lobby, BASE .. 'gf_lobby/' .. f .. '.lua')
    end

    s.lobby.env.Config.Matchmaking.readySeconds = 0
    s.redzone = bac('gf_redzone', { gf_core = exportsCore, gf_db = B.gf_db })
    s.redzone:load(BASE .. 'gf_db/participants.lua')
    s.redzone:load(BASE .. 'gf_db/visites.lua')
    invoquant = 'gf_redzone'
    s.redzone:load(BASE .. 'gf_core/rate_limit.lua')
    for _, f in ipairs({ 'config', 'config_serveur', 'regles', 'tableau', 'apparitions', 'server', 'mode' }) do
        s.redzone:load(BASE .. 'gf_redzone/' .. f .. '.lua')
    end

    invoquant = 'gf_attack'
    exportsCore:RegisterMode('attack', { label = 'Attaque de zone', bucket = 1, canJoinExport = 'CanJoin' })

    function s.reseau(bacCible, nom, src, ...)
        bacCible.env.source = src
        for _, fn in ipairs(bacCible.events[nom] or {}) do fn(...) end
    end

    function s.connecter(src)
        s.en_ligne[src] = true
        s.reseau(s.core, 'gf_core:ready', src)
    end

    function s.deconnecter(src)
        for _, b in ipairs(bacs) do s.reseau(b, 'playerDropped', src, 'quit') end
        s.en_ligne[src] = nil
    end

    function s.commande(nom, src, ...) commandes[nom](src, { ... }) end
    function s.mode(src) return exportsCore:GetMode(src) end
    function s.places(joueurs) return exportsCore:CheckModePlaces('redzone', joueurs) end

    function s.presents()
        local liste = exportsCore:GetPlayersInMode('redzone')
        return #liste
    end

    -- Messages vus par un joueur : notifications de gf_ui et du lobby.
    function s.messages(src)
        local liste = {}
        for _, b in ipairs(bacs) do
            for _, e in ipairs(b.sent) do
                if e.cible == src and e.nom == 'gf_ui:notify' then liste[#liste + 1] = e.args[1].text end
                if e.cible == src and e.nom == 'gf_lobby:notice' then liste[#liste + 1] = e.args[1].message end
            end
        end
        return liste
    end

    function s.oublier()
        for _, b in ipairs(bacs) do b.sent = {} end
        s.journal, s.bus = {}, {}
    end

    -- Remplit la redzone jusqu'à n joueurs (ids à partir de 1001), par la commande.
    function s.remplir(n)
        for i = 1, n do
            s.connecter(1000 + i)
            s.commande('redzone', 1000 + i)
        end
        s.oublier()
    end

    function s.avancer(ms)
        horloge = horloge + math.ceil(ms / 1000)
        for _, b in ipairs(bacs) do b:advance(ms) end
    end

    -- Dernier état du lobby vu par un joueur : état complet, puis petits messages de file.
    function s.etat(src)
        s.avancer(0) -- les états complets partent au prochain tick
        local vu = nil
        for _, e in ipairs(s.lobby.sent) do
            if e.cible == src and e.nom == 'gf_lobby:state' then
                vu = {}
                for cle, valeur in pairs(e.args[1]) do vu[cle] = valeur end
            elseif e.cible == src and e.nom == 'gf_lobby:queue' then
                vu = vu or {}
                vu.queue = e.args[1].queue or nil
            end
        end
        return vu
    end

    function s.habiller(src) -- personnage créé, requis pour lancer une partie
        s.avancer(3000)
        s.reseau(s.lobby, 'gf_lobby:createCharacter', src, { gender = 'male', seed = 123, skin = 0 })
        s.avancer(2000)
    end

    function s.escouade(ids) -- le premier est le chef
        for _, src in ipairs(ids) do
            s.connecter(src)
            s.habiller(src)
        end
        for i = 2, #ids do
            s.avancer(5000)
            s.reseau(s.lobby, 'gf_lobby:invite', ids[1], { id = ids[i] })
            s.reseau(s.lobby, 'gf_lobby:respondInvite', ids[i],
                { partyId = s.etat(ids[1]).party.id, accept = true,
                    inviteId = s.lobby.env.GfLobbyEtat.Invites[ids[i]].inviteId })
        end
        T.equal(s.etat(ids[1]).party.size, #ids, 'préparation : escouade formée')
        s.oublier()
    end

    function s.jouer(src, mode) -- clic sur JOUER, sans attendre les 700 ms
        s.avancer(2000)
        s.reseau(s.lobby, 'gf_lobby:play', src, { mode = mode })
    end

    return s
end

local PLEINE = 'Redzone pleine (100/100).'

local function contient(liste, texte)
    for _, message in ipairs(liste) do
        if message == texte then return true end
    end
    return false
end

local function journalContient(s, texte)
    for _, ligne in ipairs(s.journal) do
        if ligne:find(texte, 1, true) then return true end
    end
    return false
end

-- --------------------------------------------------- commande redzone et plafond
do
    local s = nouveauServeur()
    T.equal(s.redzone.env.Config.MaxPlayers, 100, 'plafond réglé dans gf_redzone/config_serveur.lua')
    s.remplir(99)
    T.equal(s.presents(), 99, '99 joueurs entrés par la commande')

    -- Deux joueurs pour la dernière place : le premier l'a, le second attend.
    s.connecter(1)
    s.connecter(2)
    s.oublier()
    s.commande('redzone', 1)
    s.commande('redzone', 2)
    T.equal(s.mode(1), 'redzone', 'dernière place : le premier entre')
    T.equal(s.mode(2), 'lobby', 'dernière place : le second reste au lobby')
    T.equal(s.presents(), 100, 'jamais plus de 100')
    T.equal(contient(s.messages(1), PLEINE), false, 'le premier ne reçoit aucun refus')
    T.deepEqual(s.messages(2), { PLEINE }, 'le second reçoit le refus, avec les places')
    T.equal(journalContient(s, 'SetMode refusé pour Joueur2 (UID 2) : ' .. PLEINE), true, 'refus journalisé')
    T.deepEqual(s.bus, { 'gf:modeLeft 1 lobby', 'gf:modeJoined 1 redzone' },
        'le refus ne déclenche ni départ ni arrivée')

    -- Un joueur déjà dedans garde sa place, sans message de refus.
    s.oublier()
    s.commande('redzone', 1)
    T.equal(s.mode(1), 'redzone', 'redemander la redzone ne fait pas sortir')
    T.deepEqual(s.messages(1), {}, 'ni message')
    T.deepEqual(s.bus, {}, 'ni événement')
end

-- -------------------------------------- refusé depuis un autre mode : rien ne bouge
do
    local s = nouveauServeur()
    s.remplir(100)
    s.connecter(1)
    s.core.provided.SetMode(1, 'attack')
    s.oublier()
    s.commande('redzone', 1)
    T.equal(s.mode(1), 'attack', 'refusé : le joueur reste dans son mode')
    T.equal(s.buckets[1], 1, 'refusé : le monde du joueur ne change pas')
    T.deepEqual(s.bus, {}, 'refusé : il ne quitte pas sa partie d\'Attaque')
    T.deepEqual(s.messages(1), { PLEINE }, 'refusé : message')
end

-- ------------------------------------------ mort, réapparition et fin de partie
do
    local s = nouveauServeur()
    s.remplir(100)
    s.connecter(1)
    s.oublier()
    for _ = 1, 3 do
        for i = 1, 100 do s.redzone.env.TriggerEvent('gf:playerKilled', 1000 + i, nil, 0, 'redzone') end
        s.commande('redzone', 1) -- essaie d'entrer pendant les morts
        s.avancer(5000)
        s.commande('redzone', 1) -- et après les réapparitions
    end
    T.equal(s.presents(), 100, 'mort et réapparition : tous gardent leur place')
    T.equal(s.mode(1), 'lobby', 'une mort ne libère pas de place')

    s.admins[1001] = true
    s.commande('endgame', 1001)
    s.commande('redzone', 1)
    T.equal(s.presents(), 100, 'fin de partie : tous gardent leur place')
    s.commande('nextmap', 1001)
    s.commande('redzone', 1)
    T.equal(s.presents(), 100, 'nouvelle partie : tous gardent leur place')
    T.equal(s.mode(1), 'lobby', 'la fin de partie ne libère pas de place')
end

-- ----------------------------------------------------------- places libérées
do
    local s = nouveauServeur()
    s.remplir(100)
    for src = 1, 5 do s.connecter(src) end

    local function entreEnfin(src, cause)
        s.oublier()
        s.commande('redzone', src)
        T.equal(s.mode(src), 'redzone', 'place libérée par ' .. cause)
        T.equal(s.presents(), 100, 'une seule place libérée par ' .. cause)
        s.commande('redzone', 5)
        T.equal(s.mode(5), 'lobby', 'et pas deux par ' .. cause)
    end

    s.commande('lobby', 1001)
    entreEnfin(1, 'la commande lobby')
    s.deconnecter(1002)
    entreEnfin(2, 'une déconnexion')
    s.core.provided.SetMode(1003, 'attack')
    entreEnfin(3, 'un changement de mode')
    s.admins[5] = true
    s.commande('setmode', 5, '1004', 'lobby')
    entreEnfin(4, 'setmode lobby')

    -- Reconnexion : le joueur revient au lobby, il ne récupère pas sa place.
    s.connecter(1002)
    T.equal(s.mode(1002), 'lobby', 'reconnexion : retour au lobby')
    T.equal(s.presents(), 100, 'reconnexion : toujours 100')
    -- Son client se relance alors qu'il est en redzone : il y reste.
    s.avancer(10000)
    s.reseau(s.core, 'gf_core:ready', 1010)
    T.equal(s.mode(1010), 'redzone', 'client relancé en redzone : place gardée')
    T.equal(s.presents(), 100, 'client relancé : toujours 100')
end

-- --------------------------------------------------------------- setmode admin
do
    local s = nouveauServeur()
    s.remplir(100)
    s.connecter(1)
    s.connecter(9)
    s.admins[9] = true
    s.oublier()

    s.commande('setmode', 9, '1', 'redzone')
    T.equal(s.mode(1), 'lobby', 'setmode : le plafond vaut aussi pour un admin')
    T.equal(s.presents(), 100, 'setmode : toujours 100')
    T.deepEqual(s.messages(9), { PLEINE }, 'setmode : l\'admin sait pourquoi')
    T.deepEqual(s.messages(1), {}, 'setmode : le joueur visé n\'est pas dérangé')

    s.oublier()
    s.commande('setmode', 9, '9', 'redzone')
    T.equal(s.mode(9), 'lobby', 'setmode sur soi-même : refusé aussi')

    s.oublier()
    s.commande('setmode', 0, '1', 'redzone')
    T.equal(s.mode(1), 'lobby', 'setmode depuis la console : refusé aussi')
    T.deepEqual(s.journal, { PLEINE }, 'setmode depuis la console : raison affichée')

    s.oublier()
    s.commande('setmode', 9, '1001', 'redzone')
    T.equal(s.mode(1001), 'redzone', 'setmode sur un joueur déjà dedans : il y reste')
    T.deepEqual(s.messages(9), {}, 'setmode sur un joueur déjà dedans : aucun refus')

    s.commande('setmode', 9, '1001', 'lobby')
    s.commande('setmode', 9, '1', 'redzone')
    T.equal(s.mode(1), 'redzone', 'setmode : entre dès qu\'une place est libre')

    -- L'Attaque garde sa propre règle et son message.
    s.oublier()
    s.attaqueOuverte = false
    s.commande('setmode', 9, '1001', 'attack')
    T.equal(s.mode(1001), 'lobby', 'setmode attack : match fermé, refusé')
    T.deepEqual(s.messages(9), { 'Le match est déjà en cours ou complet.' }, 'setmode attack : message inchangé')
    s.attaqueOuverte = true
    s.commande('setmode', 9, '1001', 'attack')
    T.equal(s.mode(1001), 'attack', 'setmode attack : match ouvert, accepté')
end

-- ------------------------------------------------------------ escouade du lobby
do -- pas assez de places : personne n'entre
    local s = nouveauServeur()
    s.remplir(97)
    s.escouade({ 1, 2, 3, 4 })
    s.jouer(1, 'redzone')
    s.avancer(700)
    local message = 'Redzone : pas assez de places pour ton escouade (97/100, il en faut 4).'
    for src = 1, 4 do
        T.equal(s.mode(src), 'lobby', 'escouade de 4, 3 places : le membre ' .. src .. ' reste au lobby')
        T.deepEqual(s.messages(src), { message }, 'escouade de 4, 3 places : message au membre ' .. src)
    end
    T.equal(s.presents(), 97, 'escouade de 4, 3 places : aucune place prise')
    T.equal(s.etat(1) and s.etat(1).party.launching, false, 'le bouton JOUER est rendu au chef')
    T.equal(journalContient(s, message), true, 'refus d\'escouade journalisé')

    -- Une place se libère : l'escouade entre entière.
    s.commande('lobby', 1001)
    s.oublier()
    s.jouer(1, 'redzone')
    s.avancer(700)
    for src = 1, 4 do
        T.equal(s.mode(src), 'redzone', '4 places pour 4 : le membre ' .. src .. ' entre')
        T.deepEqual(contient(s.messages(src), message), false, '4 places pour 4 : aucun refus')
    end
    T.equal(s.presents(), 100, '4 places pour 4 : redzone pleine')
end

do -- pleine : un joueur seul passe par le même chemin
    local s = nouveauServeur()
    s.remplir(100)
    s.escouade({ 1 })
    s.jouer(1, 'redzone')
    s.avancer(700)
    T.equal(s.mode(1), 'lobby', 'joueur seul, pleine : reste au lobby')
    T.deepEqual(s.messages(1), { PLEINE }, 'joueur seul, pleine : message')
end

do -- deux escouades pour les mêmes places : la première entre, la seconde reste entière au lobby
    local s = nouveauServeur()
    s.remplir(97)
    s.escouade({ 1, 2 })
    s.escouade({ 3, 4 })
    s.jouer(1, 'redzone')
    s.reseau(s.lobby, 'gf_lobby:play', 3, { mode = 'redzone' })
    s.avancer(700)
    T.equal(s.mode(1), 'redzone', 'première escouade : entre')
    T.equal(s.mode(2), 'redzone', 'première escouade : entière')
    T.equal(s.mode(3), 'lobby', 'seconde escouade : reste')
    T.equal(s.mode(4), 'lobby', 'seconde escouade : entière')
    T.equal(s.presents(), 99, 'deux escouades : 99')
end

do -- place prise pendant les 700 ms du lancement
    local s = nouveauServeur()
    s.remplir(98)
    s.escouade({ 1, 2 })
    s.connecter(7)
    s.jouer(1, 'redzone')
    s.commande('redzone', 7)
    s.avancer(700)
    T.equal(s.mode(7), 'redzone', 'le joueur plus rapide a la place')
    T.equal(s.mode(1), 'lobby', 'l\'escouade reste')
    T.equal(s.mode(2), 'lobby', 'l\'escouade reste entière')
    T.equal(s.presents(), 99, 'aucune place prise par l\'escouade')
end

do -- un membre entré tout seul, ou parti, ne demande plus de place
    local s = nouveauServeur()
    s.remplir(97)
    s.escouade({ 1, 2, 3, 4 })
    s.jouer(1, 'redzone')
    s.commande('redzone', 2)
    s.deconnecter(4)
    s.avancer(700)
    T.equal(s.mode(1), 'redzone', 'chef : entre')
    T.equal(s.mode(2), 'redzone', 'membre entré seul : garde sa place')
    T.equal(s.mode(3), 'redzone', 'membre restant : entre')
    T.equal(s.mode(4), nil, 'membre déconnecté : absent')
    T.equal(s.presents(), 100, 'trois places pour trois')
end

for _, enLecture in ipairs({ false, true }) do -- même siège pendant la transition
    local s = nouveauServeur()
    s.escouade({ 1, 2 })
    s.jouer(1, 'redzone')
    local state = s.lobby.env.GfLobbyEtat
    local joueur = state.Players[2]
    local copie = {}
    for cle, valeur in pairs(joueur) do copie[cle] = valeur end
    if enLecture then copie.inLobby, copie.characterReady = false, false end
    state.Players[2] = copie
    s.avancer(700)
    T.equal(s.mode(2), 'lobby', 'aucun transfert de la nouvelle visite')
    T.equal(s.mode(1), 'lobby', 'escouade encore groupée')
    T.equal(s.etat(1).party.launching, false, 'nouvel essai autorisé')
end

do -- un membre qui n'est plus dans l'escouade, ou plus au lobby, ne compte pas
    local s = nouveauServeur()
    s.remplir(99)
    s.escouade({ 1, 2 })
    s.jouer(1, 'redzone')
    s.reseau(s.lobby, 'gf_lobby:leaveParty', 2)
    s.avancer(700)
    T.equal(s.mode(1), 'redzone', 'membre sorti de l\'escouade : le chef entre seul')
    T.equal(s.mode(2), 'lobby', 'membre sorti de l\'escouade : reste au lobby')

    s = nouveauServeur()
    s.remplir(99)
    s.escouade({ 1, 2 })
    s.jouer(1, 'redzone')
    s.core.provided.SetMode(2, 'attack')
    s.avancer(700)
    T.equal(s.mode(1), 'redzone', 'membre parti en Attaque : le chef entre seul')
    T.equal(s.mode(2), 'attack', 'membre parti en Attaque : y reste')

    s = nouveauServeur()
    s.remplir(100)
    s.escouade({ 1, 2 })
    s.jouer(1, 'redzone')
    s.reseau(s.lobby, 'gf_lobby:leaveParty', 2)
    s.oublier()
    s.avancer(700)
    T.deepEqual(s.messages(1), { PLEINE }, 'refus : message au membre restant')
    T.deepEqual(s.messages(2), {}, 'refus : rien pour le membre sorti')
end

do -- refusée, l'escouade garde sa place dans la file d'Attaque ; acceptée, elle en sort
    local s = nouveauServeur()
    s.remplir(100)
    s.escouade({ 1, 2 })
    s.jouer(1, 'attack')
    T.equal(s.etat(1).queue.joined, true, 'préparation : inscrite en Attaque')
    s.avancer(1000)
    s.reseau(s.lobby, 'gf_lobby:voteMap', 2, { id = 'a' })
    T.equal(s.etat(2).queue.myVote, 'a', 'préparation : vote enregistré')
    s.jouer(1, 'redzone')
    s.avancer(700)
    T.equal(s.etat(1).queue.joined, true, 'refusée : toujours inscrite en Attaque')
    T.equal(s.etat(2).queue.myVote, 'a', 'refusée : vote gardé')
    s.commande('lobby', 1001)
    s.commande('lobby', 1002)
    s.jouer(1, 'redzone')
    s.avancer(700)
    T.equal(s.mode(2), 'redzone', 'acceptée : entre')
    s.commande('lobby', 1)
    s.commande('lobby', 2)
    T.equal(s.etat(1).queue.joined, false, 'acceptée : sortie de la file d\'Attaque')
    s.jouer(1, 'attack')
    T.equal(s.etat(1).queue.joined, true, 'de retour : réinscrite')
    T.equal(s.etat(2).queue.myVote, nil, 'de retour : l\'ancien vote est oublié')
end

do -- gf_redzone s'arrête pendant le lancement : la file est à jour pour tout le lobby
    local s = nouveauServeur()
    s.escouade({ 1, 2 })
    s.connecter(8)
    s.jouer(1, 'attack')
    s.avancer(600) -- diffusion regroupée (Config.QueueBroadcastMs)
    T.equal(s.etat(8).queue.size, 2, 'préparation : file de deux, vue par un autre joueur')
    s.jouer(1, 'redzone')
    s.arretees.gf_redzone = true
    s.avancer(700)
    T.equal(s.mode(1), 'lobby', 'redzone arrêtée : reste au lobby')
    s.avancer(600)
    T.equal(s.etat(8).queue.size, 0, 'redzone arrêtée : sortie de file vue par les autres')
    T.equal(s.etat(1).party.launching, false, 'redzone arrêtée : bouton JOUER rendu')
end

do -- gf_core ne répond pas à la vérification : l'escouade ne part pas à moitié
    local s = nouveauServeur()
    s.remplir(99)
    s.escouade({ 1, 2 })
    local vrai = s.core.provided.CheckModePlaces
    s.core.provided.CheckModePlaces = function() error('panne simulée') end
    s.oublier()
    s.jouer(1, 'redzone')
    s.avancer(700)
    s.core.provided.CheckModePlaces = vrai
    T.equal(s.presents(), 99, 'panne : personne n\'entre, pas même le premier')
    T.equal(s.mode(1), 'lobby', 'panne : le chef reste au lobby')
    T.equal(s.mode(2), 'lobby', 'panne : le membre reste au lobby')
    T.equal(journalContient(s, 'panne simulée'), true, 'panne : erreur journalisée')
    T.deepEqual(s.messages(1), { 'Redzone indisponible pour le moment.' }, 'panne : message au chef')
end

-- -------------------------------------------------------- affichage du lobby
do
    local s = nouveauServeur()
    s.remplir(100)
    s.connecter(1)
    s.habiller(1)
    local vus = {}
    for _, mode in ipairs(s.etat(1).modes) do vus[mode.id] = mode end
    T.equal(vus.redzone.players, 100, 'lobby : joueurs en redzone')
    T.equal(vus.redzone.maxPlayers, 100, 'lobby : places de la redzone')
    T.equal(vus.redzone.available, true, 'lobby : pleine mais toujours disponible')
    T.equal(vus.attack.players, 0, 'lobby : joueurs en Attaque')
    T.equal(vus.attack.maxPlayers, nil, 'lobby : l\'Attaque n\'a pas de plafond ici')
    T.equal(vus.gungame.players, 0, 'lobby : mode à venir')
    T.equal(vus.gungame.maxPlayers, nil, 'lobby : mode à venir sans plafond')

    -- Mode inconnu (ressource arrêtée) : liste vide, sans plafond.
    T.equal(#s.core.provided.GetPlayersInMode('absent'), 0, 'GetPlayersInMode : mode inconnu, personne')
    local nombre, places = s.core.provided.CountPlayersInMode('absent')
    T.equal(nombre, 0, 'CountPlayersInMode : mode inconnu, personne')
    T.equal(places, nil, 'CountPlayersInMode : mode inconnu, pas de plafond')

    T.equal(s.places({ 1001, 1002 }), nil, 'CheckModePlaces : déjà dedans')
    T.equal(s.places({ 1 }), PLEINE, 'CheckModePlaces : pleine')
    T.equal(s.mode(1), 'lobby', 'CheckModePlaces ne déplace personne')
end

T.finish('Places de la redzone')
