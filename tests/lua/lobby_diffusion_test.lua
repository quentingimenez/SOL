-- =============================================================================
--  gf_lobby - diffusions du lobby (audit PS-01) : regroupées, petites, sans perte.
--
--  Lancement (depuis la racine du dépôt) : lua5.4 tests/lua/lobby_diffusion_test.lua
--
--  Les scripts serveur sont ceux du fxmanifest, chargés TELS QUELS. Le test
--  compte les envois et les appels, jamais le temps : il échoue si l'état
--  complet repart à tout le lobby à chaque changement.
-- =============================================================================

package.path = (os.getenv('GF_ROOT') or '.') .. '/tests/lua/lib/?.lua;' .. package.path
local T = require('assert')
local B = require('lobby_base')
local F = require('fivem')

local RESOURCE = 'server-data/resources/[sol]/gf_lobby/'

-- ---------------------------------------------------------------------------
--  Module pur : quand envoyer.
-- ---------------------------------------------------------------------------

do
    local fichier = io.open(F.root() .. '/' .. RESOURCE .. 'diffusion.lua', 'r')
    T.check(fichier ~= nil, 'diffusion.lua existe')
    if fichier then
        fichier:close()
        local sb = F.sandbox({})
        sb:load(RESOURCE .. 'diffusion.lua')
        local D = sb.env.LobbyDiffusion

        local d = D.nouveau(500)
        T.equal(D.demander(d, 1000), 0, 'première demande : envoi au tick suivant')
        T.equal(D.demander(d, 1000), nil, 'demande groupée avec la précédente')
        T.equal(D.demander(d, 1400), nil, 'toujours groupée tant que rien n est parti')
        D.partir(d, 1400)
        T.equal(D.demander(d, 1400), 500, 'juste après un envoi : un intervalle plein')
        T.equal(D.demander(d, 1500), nil, 'déjà programmé')
        D.partir(d, 1900)
        T.equal(D.demander(d, 2100), 300, 'le reste de l intervalle')
        D.partir(d, 2400)
        T.equal(D.demander(d, 2900), 0, 'intervalle écoulé : tout de suite')
        D.partir(d, 2900)
        T.equal(D.demander(d, 9000), 0, 'longtemps après : tout de suite')
        D.partir(d, 9000)
        -- GetGameTimer peut repasser par des valeurs négatives : jamais d'attente sans fin.
        T.equal(D.demander(d, -2147483000), 0, 'horloge qui recule : pas d attente')

        local zero = D.nouveau(0)
        D.partir(zero, 10)
        T.equal(D.demander(zero, 10), 0, 'intervalle nul : au tick suivant')
        local independant = D.nouveau(500)
        T.equal(D.demander(independant, 10), 0, 'deux regroupements indépendants')
    end
end

-- ---------------------------------------------------------------------------
--  Serveur : les scripts du fxmanifest dans un bac à sable.
-- ---------------------------------------------------------------------------

local function scriptsServeur()
    local f = assert(io.open(F.root() .. '/' .. RESOURCE .. 'fxmanifest.lua', 'r'))
    local texte = f:read('a')
    f:close()
    local liste = {}
    for nom in assert(texte:match('server_scripts%s*(%b{})')):gmatch("'([^']+)'") do
        liste[#liste + 1] = nom
    end
    return liste
end

local CARTES = {}
for i = 1, 8 do CARTES[i] = { id = 'carte' .. i, name = 'Carte ' .. i } end

local function copie(valeur)
    if type(valeur) ~= 'table' then return valeur end
    local c = {}
    for k, v in pairs(valeur) do c[k] = copie(v) end
    return c
end

local function nouveauServeur(intervalle)
    local s = { appels = {}, enLigne = {}, modes = {}, refus = {} }
    local options

    local function compter(nom)
        s.appels[nom] = (s.appels[nom] or 0) + 1
    end

    local function joueurs()
        local liste = {}
        for src in pairs(s.enLigne) do liste[#liste + 1] = tostring(src) end
        return liste
    end

    local env
    local core = {
        GetMode = function(_, src) return s.modes[src] end,
        -- Même ordre que gf_core : modeLeft, nouveau mode, modeJoined.
        SetMode = function(_, src, mode)
            if s.refus[src] then return false end
            local ancien = s.modes[src]
            if ancien then env.TriggerEvent('gf:modeLeft', src, ancien) end
            s.modes[src] = mode
            env.TriggerEvent('gf:modeJoined', src, mode)
            return true
        end,
        GetPlayersInMode = function(_, mode)
            compter('GetPlayersInMode')
            local liste = {}
            for src, m in pairs(s.modes) do if m == mode then liste[#liste + 1] = src end end
            return liste
        end,
        CountPlayersInMode = function(_, mode)
            compter('CountPlayersInMode')
            local n = 0
            for _, m in pairs(s.modes) do if m == mode then n = n + 1 end end
            return n
        end,
        Peut = function() return true end,
        CheckModePlaces = function() return nil end, -- jamais plein ici (redzone_places_test.lua)
    }
    local attack = {
        CanJoin = function() return true end,
        RegisterSquads = function() return true end,
        SetNextMap = function() return true end,
        GetMapChoices = function() compter('GetMapChoices') return CARTES end,
    }

    options = {
        resource = 'gf_lobby',
        exports = { gf_core = core, gf_attack = attack, gf_db = B.gf_db },
        globals = {
            MySQL = B.nouvelleBase(),
            print = function() end,
            GetConvar = function(_, defaut) return defaut end,
            GetResourceState = function(nom)
                if s.arretee == nom then return 'stopped' end
                return 'started'
            end,
            GetPlayers = function() compter('GetPlayers') return joueurs() end,
            GetNumPlayerIndices = function() compter('GetNumPlayerIndices') return #joueurs() end,
            GetPlayerName = function(src) return s.enLigne[src] and ('Joueur%d'):format(src) or nil end,
            GetPlayerIdentifiers = function(src) return { ('license:%d'):format(src) } end,
            IsPlayerAceAllowed = function() return true end,
            SetPlayerRoutingBucket = function() end,
            PerformHttpRequest = function() end,
            RegisterCommand = function(nom, fn) s.commandes = s.commandes or {} s.commandes[nom] = fn end,
            json = B.json,
        },
    }
    local sb = F.sandbox(options)
    env = sb.env
    s.sb = sb
    -- Les messages sont copiés à l'envoi, comme msgpack : une table réutilisée
    -- plus tard ne doit pas changer un message déjà parti. `brut` garde la table.
    env.TriggerClientEvent = function(nom, cible, data)
        if s.panne then s.panne = nil error('panne simulée') end
        sb.sent[#sb.sent + 1] = { nom = nom, cible = cible, data = copie(data), brut = data }
    end

    sb:load(RESOURCE .. 'config.lua')
    sb:load('server-data/resources/[sol]/gf_db/visites.lua')
    sb:load(RESOURCE .. 'appearance_schema.lua')
    for _, nom in ipairs(scriptsServeur()) do
        if nom:sub(1, 1) ~= '@' then B.charger(sb, RESOURCE .. nom) end
        if nom == 'config_serveur.lua' then
            env.Config.Matchmaking.readySeconds = 0
            if intervalle then env.Config.QueueBroadcastMs = intervalle end
        end
    end
    local Etat = env.GfLobbyEtat
    s.Etat = Etat
    s.config = env.Config

    -- Nombre de parcours complets de la file.
    for _, nom in ipairs({ 'ready', 'summary' }) do
        local vraie = env.LobbyQueue[nom]
        env.LobbyQueue[nom] = function(...) compter('parcours') return vraie(...) end
    end

    function s.net(nom, src, payload)
        options.source = src
        sb:emit(nom, payload)
    end

    -- Arrivée d'un joueur au lobby, avec un personnage.
    function s.arriver(src, sansPersonnage)
        s.enLigne[src] = true
        s.modes[src] = 'lobby'
        Etat.ensurePlayer(src)
        if not sansPersonnage then
            Etat.Players[src].character = { name = 'J', gender = 'male', seed = 1, skin = 0 }
        end
        sb:emit('gf:modeJoined', src, 'lobby')
    end

    function s.tomber(src)
        s.enLigne[src] = nil
        s.modes[src] = nil
        options.source = src
        sb:emit('playerDropped', 'quit')
    end

    -- Escouade formée directement : les invitations sont testées ailleurs.
    function s.escouade(...)
        local membres = { ... }
        local party = Etat.findParty(membres[1])
        for i = 2, #membres do
            local src = membres[i]
            Etat.Parties[Etat.Players[src].partyId] = nil
            party.members[#party.members + 1] = src
            Etat.Players[src].partyId = party.id
        end
        return party
    end

    function s.avancer(ms)
        local fin = sb.now + ms
        while sb.now < fin do sb:advance(math.min(10, fin - sb.now)) end
    end

    -- Le calme : toutes les diffusions en attente sont parties, compteurs à zéro.
    function s.calme()
        s.avancer(5000)
        s.raz()
    end

    function s.raz()
        sb.sent = {}
        s.appels = {}
    end

    function s.envois(nom, cible)
        local liste = {}
        for _, e in ipairs(sb.sent) do
            if e.nom == nom and (cible == nil or e.cible == cible) then liste[#liste + 1] = e end
        end
        return liste
    end

    function s.dernier(nom, cible)
        local liste = s.envois(nom, cible)
        local e = liste[#liste]
        return e and e.data
    end

    -- Nombre de diffusions vues par un joueur donné.
    function s.diffusions(temoin) return #s.envois('gf_lobby:queue', temoin) end

    function s.jouer(src)
        sb.now = sb.now + 2000 -- anti-spam du choix de mode
        s.net('gf_lobby:play', src, { mode = 'attack' })
    end

    function s.voter(src, id)
        s.net('gf_lobby:voteMap', src, { id = id })
    end

    sb.now = 10000
    return s
end

-- n joueurs seuls au lobby, les `inscrits` premiers dans la file.
local function lobby(n, inscrits, intervalle)
    local s = nouveauServeur(intervalle)
    for src = 1, n do s.arriver(src) end
    for src = 1, inscrits or 0 do
        s.sb.env.LobbyQueue.join(s.Etat.Queue, s.Etat.Players[src].partyId, 'attack')
    end
    s.calme()
    return s
end

-- ---------------------------------------------------------------------------
--  Lancement d'un match de 30 joueurs, 300 au lobby.
-- ---------------------------------------------------------------------------

do
    local s = lobby(300, 300)
    T.equal(s.sb.provided.ForceLaunchQueue(30), 30, 'lancement : 30 joueurs retenus')
    s.raz()
    s.avancer(2000)

    T.equal(s.modes[30], 'attack', 'lancement : les 30 joueurs sont en match')
    T.equal(#s.envois('gf_lobby:state'), 0, 'lancement : aucun état complet, personne n a changé d escouade')
    T.equal(s.diffusions(300), 1, 'lancement : une seule diffusion pour 31 changements')
    T.equal(#s.envois('gf_lobby:queue'), 270, 'lancement : un petit message par joueur resté au lobby')
    T.equal(#s.envois('gf_lobby:queue', 1), 0, 'lancement : rien pour un joueur parti en match')
    T.equal(s.appels.GetPlayers or 0, 0, 'lancement : la liste des joueurs n est jamais copiée')
    T.equal(s.appels.GetPlayersInMode or 0, 0, 'lancement : la liste des joueurs par mode non plus')
    T.check((s.appels.CountPlayersInMode or 99) <= 3, 'lancement : un comptage par mode')
    T.check((s.appels.parcours or 99) <= 1, 'lancement : la file est parcourue une seule fois')

    local message = s.dernier('gf_lobby:queue', 300) or { queue = {}, modes = {} }
    T.equal(message.queue.size, 270, 'lancement : le dernier état de la file est envoyé')
    T.equal(message.modes.attack, 30, 'lancement : joueurs en match à jour')
    T.equal(message.online, 300, 'lancement : nombre en ligne')

    -- Fin de match : les 30 reviennent dans le même tick.
    s.calme()
    for src = 1, 30 do s.sb.env.exports.gf_core:SetMode(src, 'lobby') end
    T.equal(#s.sb.timeouts, 2, 'fin de match : deux minuteries, pas une par changement')
    s.avancer(2000)
    T.equal(#s.envois('gf_lobby:state'), 30, 'fin de match : un état complet par joueur qui revient')
    for src = 1, 30 do
        T.equal(#s.envois('gf_lobby:state', src), 1, 'fin de match : un seul état pour ' .. src)
    end
    T.check(s.diffusions(300) >= 1 and s.diffusions(300) <= 2, 'fin de match : retours groupés')
    T.equal(s.dernier('gf_lobby:queue', 300).queue.size, 270, 'fin de match : file à jour')
    T.equal(s.dernier('gf_lobby:state', 1).queue.size, 270, 'fin de match : l état complet porte la file à jour')
    T.check((s.appels.parcours or 99) <= 3, 'fin de match : file parcourue au plus trois fois')
end

-- Escouades de 4 : départ et retour groupés.
do
    local s = nouveauServeur()
    for src = 1, 40 do s.arriver(src) end
    for tete = 1, 37, 4 do
        local party = s.escouade(tete, tete + 1, tete + 2, tete + 3)
        s.sb.env.LobbyQueue.join(s.Etat.Queue, party.id, 'attack')
    end
    s.calme()
    s.sb.provided.ForceLaunchQueue(28)
    s.raz()
    s.avancer(2000)
    T.equal(#s.envois('gf_lobby:state'), 0, 'escouades de 4 : aucun état complet, toutes parties ensemble')
    s.calme()
    for src = 1, 28 do s.sb.env.exports.gf_core:SetMode(src, 'lobby') end
    s.avancer(2000)
    for src = 1, 28 do
        T.equal(#s.envois('gf_lobby:state', src), 1, 'escouades de 4 : un seul état au retour pour ' .. src)
    end
    T.equal(s.dernier('gf_lobby:state', 1).party.size, 4, 'escouades de 4 : escouade complète dans cet état')
    T.equal(s.dernier('gf_lobby:state', 4).party.size, 4, 'escouades de 4 : escouade complète pour le dernier')
    T.equal(#s.envois('gf_lobby:state', 40), 0, 'escouades de 4 : rien pour les autres')
end

-- ---------------------------------------------------------------------------
--  Déconnexion massive.
-- ---------------------------------------------------------------------------

do
    local s = lobby(300, 300)
    local party = s.escouade(299, 300)
    s.calme()
    for src = 1, 100 do s.tomber(src) end
    s.tomber(299)
    s.avancer(2000)
    T.equal(s.diffusions(200), 1, 'déconnexion massive : une seule diffusion')
    T.equal(s.dernier('gf_lobby:queue', 200).online, 199, 'déconnexion massive : nombre en ligne')
    T.equal(s.dernier('gf_lobby:queue', 200).queue.size, 199, 'déconnexion massive : file à jour')
    T.equal(#s.envois('gf_lobby:state'), 1, 'déconnexion massive : seul le coéquipier reçoit un état')
    T.equal(#s.envois('gf_lobby:state', 300), 1, 'déconnexion massive : le coéquipier')
    T.equal(s.dernier('gf_lobby:state', 300).party.size, 1, 'déconnexion massive : escouade à jour')
    T.equal(party.leader, 300, 'déconnexion massive : nouveau chef')
    T.equal(#s.envois('gf_lobby:queue', 50), 0, 'déconnexion massive : rien pour un joueur parti')
    T.equal(s.appels.GetPlayers or 0, 0, 'déconnexion massive : aucune liste de joueurs copiée')
end

-- ---------------------------------------------------------------------------
--  Regroupement : au plus une diffusion par intervalle, jamais de perte.
-- ---------------------------------------------------------------------------

do
    local s = lobby(20, 20)
    T.equal(s.config.QueueBroadcastMs, 500, 'intervalle réglable dans config_serveur.lua')

    -- Un changement toutes les 10 ms pendant 10 s.
    for i = 1, 1000 do
        s.voter(1 + i % 10, 'carte' .. (1 + i % 8))
        s.avancer(10)
    end
    local pendant = s.diffusions(20)
    T.check(pendant >= 15 and pendant <= 21, 'au plus une diffusion par 500 ms (obtenu ' .. pendant .. ')')

    -- Le dernier changement arrive toujours, même juste après une diffusion.
    s.calme()
    s.voter(1, false)
    s.avancer(20)
    T.equal(s.diffusions(20), 1, 'après un calme : diffusion tout de suite')
    s.avancer(600)
    s.raz()
    s.voter(1, 'carte3')
    s.avancer(10)
    local avant = s.diffusions(20)
    s.voter(2, 'carte3')
    s.voter(3, 'carte3')
    s.avancer(460)
    T.equal(s.diffusions(20), avant, 'pas de seconde diffusion avant l intervalle')
    s.avancer(60)
    T.equal(s.diffusions(20), avant + 1, 'la diffusion suivante part à la fin de l intervalle')
    local cartes = s.dernier('gf_lobby:queue', 20).queue.maps
    local voix = 0
    for _, carte in ipairs(cartes) do if carte.id == 'carte3' then voix = carte.votes end end
    local attendu = 0
    for _, vote in pairs(s.Etat.Votes) do if vote == 'carte3' then attendu = attendu + 1 end end
    T.check(attendu >= 3, 'trois voix au moins pour carte3')
    T.equal(voix, attendu, 'le dernier état est envoyé, aucun vote perdu')
    s.raz()
    s.avancer(5000)
    T.equal(#s.sb.sent, 0, 'plus aucun envoi quand rien ne change')

    -- Un changement sans événement (un joueur passe d'un mode à l'autre) est
    -- relu à l'envoi, même si le calcul commun vient d'être fait.
    s.voter(1, 'carte7')
    s.modes[99] = 'attack'
    s.avancer(20)
    T.equal(s.dernier('gf_lobby:queue', 20).modes.attack, 1, 'joueurs par mode relus à l envoi')
    s.modes[99] = nil
    s.calme()

    -- Un envoi en panne ne bloque pas les suivants.
    s.voter(1, 'carte5')
    s.panne = true
    T.equal(pcall(s.avancer, 600), false, 'panne simulée pendant une diffusion')
    s.avancer(1000)
    s.raz()
    s.voter(1, 'carte6')
    s.avancer(600)
    T.equal(s.diffusions(20), 1, 'la diffusion suivante part quand même')
end

-- Un intervalle plus long se règle sans toucher au code.
do
    local s = lobby(5, 5, 2000)
    s.voter(1, 'carte1')
    s.avancer(20)
    s.voter(2, 'carte1')
    s.avancer(1900)
    T.equal(s.diffusions(5), 1, 'intervalle de 2 s : pas de seconde diffusion avant')
    s.avancer(200)
    T.equal(s.diffusions(5), 2, 'intervalle de 2 s : elle part ensuite')
end

-- ---------------------------------------------------------------------------
--  Le petit message : calculé une fois, réutilisé, sans rien de personnel.
-- ---------------------------------------------------------------------------

do
    local s = lobby(60, 40)
    for src = 1, 5 do s.voter(src, 'carte1') end
    s.calme()
    s.arriver(61)
    s.raz()
    s.avancer(2000)

    local tables, n = {}, 0
    for _, e in ipairs(s.envois('gf_lobby:queue')) do
        if not tables[e.brut] then tables[e.brut] = true n = n + 1 end
    end
    T.equal(#s.envois('gf_lobby:queue'), 61, 'une diffusion à tout le lobby')
    T.equal(n, 3, 'trois messages seulement : hors file, en file, en file avec un vote')

    local inscrit = s.dernier('gf_lobby:queue', 10)
    local votant = s.dernier('gf_lobby:queue', 1)
    local libre = s.dernier('gf_lobby:queue', 50)
    T.equal(inscrit.queue.joined, true, 'inscrit : joined')
    T.equal(inscrit.queue.myVote, nil, 'inscrit : aucun vote')
    T.equal(votant.queue.myVote, 'carte1', 'votant : son vote')
    T.equal(libre.queue.joined, false, 'hors file : joined faux')
    T.equal(libre.queue.size, 40, 'hors file : voit la file')
    T.equal(libre.queue.parties, 40, 'hors file : nombre d escouades')
    T.equal(libre.queue.min, 20, 'seuil')
    T.equal(libre.queue.max, 30, 'plafond')
    T.equal(libre.queue.mode, 'attack', 'mode de la file')
    T.equal(#libre.queue.maps, 8, 'cartes proposées')
    T.deepEqual(libre.queue.maps[1], { id = 'carte1', name = 'Carte 1', votes = 5 }, 'voix de la carte')
    local cles = {}
    for cle in pairs(libre) do cles[#cles + 1] = cle end
    table.sort(cles)
    T.equal(table.concat(cles, ','), 'modes,online,queue', 'rien de personnel ni de fixe dans le message')
    T.equal(libre.modes.attack, 0, 'joueurs par mode')

    -- L'état complet et le petit message disent la même chose.
    s.raz()
    s.sb.now = s.sb.now + 2000
    s.net('gf_lobby:requestState', 1)
    local etat = s.dernier('gf_lobby:state', 1)
    T.equal(#s.envois('gf_lobby:state'), 1, 'demande d état : une seule réponse, au demandeur')
    T.deepEqual(etat.queue, votant.queue, 'même file dans l état complet')
    T.equal(etat.online, votant.online, 'même nombre en ligne')
    for _, mode in ipairs(etat.modes) do
        T.equal(mode.players, votant.modes[mode.id] or 0, 'mêmes joueurs en ' .. mode.id)
    end

    -- Un mode arrêté : indisponible, et plus de file pour l'attaque.
    s.arretee = 'gf_attack'
    s.arriver(62)
    s.avancer(1000)
    T.equal(s.dernier('gf_lobby:queue', 1).modes.attack, false, 'mode arrêté : indisponible')
    T.equal(s.dernier('gf_lobby:queue', 1).queue, false, 'mode arrêté : plus de file')
    T.equal(s.dernier('gf_lobby:state', 62).queue.mode, 'domination', 'la file Domination reste disponible')
    for _, mode in ipairs(s.dernier('gf_lobby:state', 62).modes) do
        if mode.id == 'attack' then
            T.equal(mode.available, false, 'mode arrêté : indisponible dans l état')
            T.equal(mode.players, 0, 'mode arrêté : aucun joueur compté')
        end
    end
end

-- Un vote qui ne compte plus n'est plus affiché comme « mon vote ».
do
    local s = lobby(6, 5)
    s.voter(1, 'carte1')
    s.Etat.Votes[2] = 'disparue'  -- carte retirée de la rotation
    s.Etat.Votes[6] = 'carte1'    -- pas inscrit
    s.Etat.Votes[3] = 'carte1'
    s.Etat.Players[3].character = nil
    s.calme()
    s.arriver(7)
    s.avancer(1000)
    T.equal(s.dernier('gf_lobby:queue', 1).queue.myVote, 'carte1', 'vote valide')
    T.equal(s.dernier('gf_lobby:queue', 2).queue.myVote, nil, 'carte disparue')
    T.equal(s.dernier('gf_lobby:queue', 6).queue.myVote, nil, 'joueur hors file')
    T.equal(s.dernier('gf_lobby:queue', 3).queue.myVote, nil, 'joueur sans personnage')
    T.equal(s.dernier('gf_lobby:queue', 6).queue.joined, false, 'joueur hors file : joined faux')
end

-- Le calcul commun est réutilisé, mais jamais plus vieux que l'intervalle.
do
    local s = lobby(10, 10)
    s.sb.now = s.sb.now + 1000
    s.net('gf_lobby:requestState', 1)
    s.net('gf_lobby:requestState', 2)
    T.equal(s.appels.parcours, 1, 'deux demandes de suite : un seul calcul')
    s.modes[11] = 'attack' -- arrivé en match sans passer par le lobby
    s.sb.now = s.sb.now + 600
    s.net('gf_lobby:requestState', 1)
    T.equal(s.appels.parcours, 2, 'demande plus tard : recalcul')
    for _, mode in ipairs(s.dernier('gf_lobby:state', 1).modes) do
        if mode.id == 'attack' then T.equal(mode.players, 1, 'joueurs en match à jour sans diffusion') end
    end
    s.sb.now = -5000 -- horloge qui reboucle
    s.net('gf_lobby:requestState', 3)
    s.Etat.Players[4].lastState = -10000
    s.net('gf_lobby:requestState', 4)
    T.equal(s.appels.parcours, 3, 'horloge qui recule : recalcul')

    -- gf_core sans l'export (ancienne version, redémarrage) : zéro, pas d'erreur.
    s.sb.env.exports.gf_core.CountPlayersInMode = function() error('export absent') end
    s.sb.now = 50000
    s.net('gf_lobby:requestState', 5)
    T.equal(s.dernier('gf_lobby:state', 5).modes[1].players, 0, 'export en panne : zéro joueur')
    T.equal(s.dernier('gf_lobby:state', 5).modes[1].available, true, 'export en panne : mode toujours proposé')

    -- Un export qui ne rend pas un nombre compte pour zéro.
    s.sb.env.exports.gf_core.CountPlayersInMode = function() return {} end
    s.sb.now = 60000
    s.net('gf_lobby:requestState', 6)
    T.equal(s.dernier('gf_lobby:state', 6).modes[1].players, 0, 'export qui ne rend pas un nombre : zéro joueur')

    -- Exactement un intervalle après le dernier calcul : il est refait.
    s.sb.env.exports.gf_core.CountPlayersInMode = function(_, mode) return mode == 'attack' and 1 or 0 end
    s.sb.now = 70000
    s.net('gf_lobby:requestState', 7)
    local apres = s.appels.parcours
    s.sb.now = 70000 + 500
    s.net('gf_lobby:requestState', 8)
    T.equal(s.appels.parcours, apres + 1, 'à exactement un intervalle : recalcul')
end

-- ---------------------------------------------------------------------------
--  Actions du joueur : il voit le résultat tout de suite.
-- ---------------------------------------------------------------------------

do
    local s = lobby(30)
    s.escouade(1, 2)
    s.calme()

    -- Occupe l'intervalle : une diffusion vient de partir.
    s.arriver(31)
    s.avancer(20)
    s.raz()

    s.jouer(1)
    T.equal(#s.envois('gf_lobby:queue', 1), 1, 'rejoindre : réponse immédiate au chef')
    T.equal(s.dernier('gf_lobby:queue', 1).queue.joined, true, 'rejoindre : inscrit')
    T.equal(s.dernier('gf_lobby:queue', 1).queue.size, 2, 'rejoindre : taille à jour')
    T.equal(s.dernier('gf_lobby:queue', 2).queue.joined, true, 'rejoindre : le coéquipier aussi')
    T.equal(#s.envois('gf_lobby:queue', 20), 0, 'rejoindre : les autres attendent la diffusion')
    T.equal(#s.envois('gf_lobby:state'), 0, 'rejoindre : aucun état complet')

    s.raz()
    s.voter(2, 'carte4')
    T.equal(s.dernier('gf_lobby:queue', 2).queue.myVote, 'carte4', 'voter : réponse immédiate')
    T.equal(s.dernier('gf_lobby:queue', 2).queue.maps[4].votes, 1, 'voter : sa voix est comptée')
    T.equal(#s.envois('gf_lobby:queue', 1), 0, 'voter : les autres attendent la diffusion')
    s.avancer(600)
    T.equal(s.dernier('gf_lobby:queue', 20).queue.maps[4].votes, 1, 'voter : vu par tous ensuite')

    s.raz()
    s.net('gf_lobby:selectMode', 1, { mode = 'attack', cancel = true })
    T.equal(s.dernier('gf_lobby:queue', 1).queue.joined, false, 'quitter la file : réponse immédiate')
    T.equal(s.dernier('gf_lobby:queue', 2).queue.joined, false, 'quitter la file : le coéquipier aussi')
    T.equal(s.dernier('gf_lobby:queue', 2).queue.myVote, nil, 'quitter la file : vote effacé')
    T.equal(s.dernier('gf_lobby:queue', 1).queue.size, 0, 'quitter la file : taille à jour')
    s.avancer(600)
    T.equal(s.dernier('gf_lobby:queue', 20).queue.size, 0, 'quitter la file : vu par tous ensuite')

    -- Entrer dans un autre mode retire l'escouade de la file (après les 700 ms de
    -- préparation, si elle tient dans le mode) : vu tout de suite.
    s.jouer(1)
    s.avancer(600)
    s.raz()
    s.sb.now = s.sb.now + 2000
    s.net('gf_lobby:play', 1, { mode = 'redzone' })
    s.avancer(700)
    T.equal(s.dernier('gf_lobby:queue', 1).queue.joined, false, 'autre mode : sortie de file immédiate')
    T.equal(s.dernier('gf_lobby:queue', 2).queue.joined, false, 'autre mode : le coéquipier aussi')
    s.avancer(2000)
    for src = 1, 2 do s.sb.env.exports.gf_core:SetMode(src, 'lobby') end
    s.calme()

    -- Un membre parti en match ne reçoit rien.
    s.jouer(1)
    s.avancer(600)
    s.sb.env.exports.gf_core:SetMode(2, 'redzone')
    s.calme()
    s.net('gf_lobby:selectMode', 1, { mode = 'attack', cancel = true })
    T.equal(#s.envois('gf_lobby:queue', 2), 0, 'membre en match : aucun message')
end

-- ---------------------------------------------------------------------------
--  L'état complet ne part qu'à l'escouade concernée.
-- ---------------------------------------------------------------------------

do
    local s = lobby(40)
    s.escouade(1, 2, 3)
    s.calme()

    s.sb.now = s.sb.now + 5000
    s.net('gf_lobby:selectMode', 1, { mode = 'redzone' })
    s.avancer(10)
    T.equal(#s.envois('gf_lobby:state'), 3, 'choix du mode : au tick suivant, les trois membres')
    s.avancer(1000)
    T.equal(#s.envois('gf_lobby:state'), 3, 'choix du mode : les trois membres seulement')
    T.equal(s.dernier('gf_lobby:state', 3).party.selectedMode, 'redzone', 'choix du mode : vu par le membre')

    -- Départ d'un membre en match : ses coéquipiers le voient partir.
    s.calme()
    s.sb.env.exports.gf_core:SetMode(3, 'redzone')
    s.avancer(1000)
    T.equal(#s.envois('gf_lobby:state', 1), 1, 'départ d un membre : le chef est prévenu')
    T.equal(s.dernier('gf_lobby:state', 1).party.size, 2, 'départ d un membre : deux présents')
    T.equal(#s.envois('gf_lobby:state'), 2, 'départ d un membre : personne d autre')
    T.equal(#s.envois('gf_lobby:close', 3), 1, 'départ d un membre : sa page se ferme')

    -- Retour : l'arrivant et ses coéquipiers.
    s.calme()
    s.sb.env.exports.gf_core:SetMode(3, 'lobby')
    s.avancer(1000)
    T.equal(#s.envois('gf_lobby:state'), 3, 'retour d un membre : toute l escouade, une fois')

    -- Quitter l'escouade.
    s.calme()
    s.net('gf_lobby:leaveParty', 3)
    T.equal(#s.envois('gf_lobby:state', 3), 1, 'quitter l escouade : réponse immédiate')
    T.equal(s.dernier('gf_lobby:state', 3).party.size, 1, 'quitter l escouade : seul')
    s.avancer(1000)
    T.equal(#s.envois('gf_lobby:state'), 3, 'quitter l escouade : un état chacun')
    T.equal(s.dernier('gf_lobby:state', 1).party.size, 2, 'quitter l escouade : vu par le chef')

    -- Exclusion.
    s.calme()
    s.net('gf_lobby:kickMember', 1, { id = 2 })
    s.avancer(1000)
    T.equal(#s.envois('gf_lobby:state', 2), 1, 'exclusion : l exclu')
    T.equal(#s.envois('gf_lobby:state', 1), 1, 'exclusion : le chef')
    T.equal(#s.envois('gf_lobby:state'), 2, 'exclusion : personne d autre')

    -- Arrivée : un état complet pour l'arrivant seul.
    s.calme()
    s.arriver(41)
    s.avancer(1000)
    T.equal(#s.envois('gf_lobby:state', 41), 1, 'arrivée : un état complet')
    T.equal(#s.envois('gf_lobby:state'), 1, 'arrivée : les autres n ont que le petit message')
    T.equal(s.diffusions(40), 1, 'arrivée : compteurs à jour pour les autres')

    -- Demande d'état qui fait entrer au lobby : un seul état, pas deux.
    s.calme()
    s.enLigne[42] = true
    s.modes[42] = 'lobby'
    s.net('gf_lobby:requestState', 42)
    T.equal(#s.envois('gf_lobby:state', 42), 1, 'récupération : réponse immédiate')
    s.avancer(1000)
    T.equal(#s.envois('gf_lobby:state', 42), 1, 'récupération : pas de second état')
end

-- Fiche disparue alors qu'elle reste dans l'escouade : ignorée, sans erreur.
do
    local s = lobby(40)
    s.escouade(1, 2)
    s.calme()
    s.jouer(1)
    s.avancer(600)
    s.Etat.Players[2] = nil
    s.raz()
    T.equal(pcall(s.net, 'gf_lobby:selectMode', 1, { mode = 'attack', cancel = true }), true, 'fiche disparue : pas d erreur')
    T.equal(s.dernier('gf_lobby:queue', 1).queue.joined, false, 'fiche disparue : le chef voit le retrait')
end

-- Joueur au lobby sans escouade : hors file, aucun vote, sans erreur.
do
    local s = lobby(10, 5)
    s.Etat.Players[9].partyId = nil
    s.voter(1, 'carte1')
    s.avancer(600)
    T.equal(s.dernier('gf_lobby:queue', 9).queue.joined, false, 'sans escouade : hors file, sans erreur')
    T.equal(s.dernier('gf_lobby:queue', 9).queue.myVote, nil, 'sans escouade : aucun vote')
end

-- Personnage réinitialisé pendant un match : rien pour le joueur, rien au lobby.
do
    local s = lobby(10)
    s.calme()
    s.sb.env.exports.gf_core:SetMode(4, 'redzone')
    s.calme()
    s.commandes.resetchar(5, { '4' })
    s.avancer(1000)
    T.equal(#s.envois('gf_lobby:state', 4), 0, 'resetchar hors lobby : aucun état pour le joueur parti')
    T.equal(#s.envois('gf_lobby:queue'), 0, 'resetchar hors lobby : aucun petit message au lobby')
    T.equal(s.Etat.Players[4].character, nil, 'resetchar hors lobby : personnage réinitialisé')
end

-- Personnage : le joueur et son escouade, une fois chacun.
do
    local s = lobby(10)
    s.escouade(1, 2)
    s.Etat.Players[1].character = nil
    s.calme()

    s.net('gf_lobby:createCharacter', 1, { gender = 'male', seed = 5, skin = 0 })
    T.equal(#s.envois('gf_lobby:state', 1), 1, 'création : réponse immédiate')
    s.avancer(1000)
    T.equal(#s.envois('gf_lobby:state', 1), 1, 'création : un seul état pour le joueur')
    T.equal(#s.envois('gf_lobby:state', 2), 1, 'création : un état pour le coéquipier')
    T.equal(#s.envois('gf_lobby:state'), 2, 'création : personne d autre')
    T.equal(s.diffusions(9), 1, 'création : le joueur devient éligible, compteurs rafraîchis')

    s.calme()
    s.net('gf_lobby:updateAppearance', 1, { gender = 'male', skin = 1 })
    T.equal(#s.envois('gf_lobby:state', 1), 1, 'apparence : réponse immédiate')
    s.avancer(1000)
    T.equal(#s.envois('gf_lobby:state', 1), 1, 'apparence : un seul état pour le joueur')
    T.equal(#s.envois('gf_lobby:state', 2), 1, 'apparence : un état pour le coéquipier')
    T.equal(#s.envois('gf_lobby:state'), 2, 'apparence : personne d autre')

    s.sb.env.LobbyQueue.join(s.Etat.Queue, s.Etat.Players[1].partyId, 'attack')
    s.calme()
    s.commandes.resetchar(5, { '1' })
    T.equal(#s.envois('gf_lobby:state', 1), 1, 'resetchar : réponse immédiate')
    T.equal(s.dernier('gf_lobby:state', 1).me.character, nil, 'resetchar : plus de personnage')
    s.avancer(1000)
    T.equal(#s.envois('gf_lobby:state', 1), 1, 'resetchar : un seul état')
    T.equal(#s.envois('gf_lobby:state', 2), 1, 'resetchar : le coéquipier est prévenu')
    T.equal(s.dernier('gf_lobby:queue', 9).queue.size, 0, 'resetchar : escouade plus prête')
end

-- Lancement raté pour un membre : il reste au lobby et retrouve JOUER.
do
    local s = lobby(10)
    local party = s.escouade(1, 2)
    s.sb.env.LobbyQueue.join(s.Etat.Queue, party.id, 'attack')
    s.refus[2] = true
    s.calme()
    T.equal(s.sb.provided.ForceLaunchQueue(30), 2, 'lancement raté : deux joueurs retenus')
    s.avancer(1500)
    T.equal(s.modes[2], 'lobby', 'lancement raté : le membre est resté')
    local etat = s.dernier('gf_lobby:state', 2)
    T.check(etat ~= nil, 'lancement raté : il reçoit un état')
    T.equal(etat and etat.party.launching, false, 'lancement raté : bouton JOUER libéré')
end

-- Lancement raté pour tous : personne n'est parti, le chef reçoit quand même l'état.
do
    local s = lobby(10)
    local party = s.escouade(1, 2)
    s.sb.env.LobbyQueue.join(s.Etat.Queue, party.id, 'attack')
    s.refus[1] = true
    s.refus[2] = true
    s.calme()
    T.equal(s.sb.provided.ForceLaunchQueue(30), 2, 'lancement raté pour tous : deux joueurs retenus')
    s.avancer(1500)
    T.equal(s.modes[1], 'lobby', 'lancement raté pour tous : le chef est resté')
    local etat = s.dernier('gf_lobby:state', 1)
    T.check(etat ~= nil, 'lancement raté pour tous : le chef reçoit un état')
    T.equal(etat and etat.party.launching, false, 'lancement raté pour tous : JOUER libéré')
end

-- Photo de profil (cfx_serveur.lua) : l'escouade, une fois, même pour deux profils.
do
    local s = lobby(10)
    s.escouade(1, 2)
    s.calme()
    s.Etat.broadcastParty(s.Etat.Players[1].partyId)
    s.Etat.broadcastParty(s.Etat.Players[1].partyId)
    s.tomber(2)
    s.avancer(1000)
    T.equal(#s.envois('gf_lobby:state', 1), 1, 'états d escouade groupés')
    T.equal(#s.envois('gf_lobby:state', 2), 0, 'aucun état pour un joueur parti entre-temps')
    s.Etat.broadcastParty(9999)
    s.avancer(100)
    T.equal(#s.envois('gf_lobby:state'), 1, 'escouade inconnue : sans effet')
end

T.finish('Diffusions du lobby')
