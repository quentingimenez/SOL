-- Serveur de la passerelle de test NUI : garde d'activation et journal.
-- Le harnais fait lever F.STOP à Wait : on vérifie le code exécuté avant le
-- fil d'arrêt, sans compter sur l'exécution différée du CreateThread.
package.path = (os.getenv('GF_ROOT') or '.') .. '/tests/lua/lib/?.lua;' .. package.path
local T = require('assert')
local F = require('fivem')

local base = 'server-data/resources/[sol]/gf_testbridge/'

local function chargerServeur(convar, globals)
    local printed = {}
    local commandes = {}
    local evenements = {}
    local sb = F.sandbox({
        resource = 'gf_testbridge',
        globals = {
            print = function(...)
                local parties = {}
                for i = 1, select('#', ...) do parties[#parties + 1] = tostring((select(i, ...))) end
                printed[#printed + 1] = table.concat(parties, ' ')
            end,
            GetConvar = function() return convar end,
            RegisterCommand = function(nom, fn, restreint)
                commandes[nom] = { fn = fn, restreint = restreint }
            end,
            GetPlayers = function() return {} end,
            StopResource = function() end,
        },
    })
    for cle, valeur in pairs(globals or {}) do sb.env[cle] = valeur end
    sb:load(base .. 'guard.lua')
    sb:load(base .. 'protocol.lua')
    sb:load(base .. 'server.lua')
    return sb, printed, commandes, evenements
end

-- Convar absente ou fausse : message de désactivation, aucune commande.
for _, convar in ipairs({ '', 'false', 'TRUE' }) do
    local _, printed, commandes = chargerServeur(convar)
    T.equal(printed[1], '[gf_testbridge] désactivé : gf_dev_testbridge doit valoir "true"',
        'désactivation pour convar ' .. convar)
    T.equal(commandes.gf_bridge, nil, 'aucune commande enregistrée pour convar ' .. convar)
end

-- Convar exacte : prêt, commande restreinte, rapport valide imprimé.
do
    local sb, printed, commandes = chargerServeur('true')
    T.equal(printed[1], '[gf_testbridge] prêt (développement)', 'message de prêt')
    T.check(commandes.gf_bridge ~= nil, 'commande gf_bridge enregistrée')
    T.equal(commandes.gf_bridge.restreint, true, 'commande restreinte')

    local evenements = sb.events
    T.check(evenements['gf_testbridge:rapport'] ~= nil, 'écoute du rapport')
    T.check(evenements['gf_testbridge:clientPret'] ~= nil, 'écoute du client prêt')

    local n = #printed
    sb.env.source = 23
    local connectes = {}
    sb.env.GetPlayers = function() return connectes end
    for _, liste in ipairs({ {}, {'8'}, {'23', '25'} }) do
        connectes = liste
        evenements['gf_testbridge:clientPret'][1]()
        T.equal(#printed, n, 'pas de signal sans le seul client attendu')
    end
    connectes = {'23'}
    evenements['gf_testbridge:clientPret'][1]()
    T.equal(printed[#printed], '[gf_testbridge] client prêt', 'aucun numéro de connexion dans le journal')

    evenements['gf_testbridge:rapport'][1]({
        page = 'gf_admin', action = 'status', etat = 'ferme', calques = 0, sommet = 'aucun',
    })
    T.equal(printed[#printed],
        '[gf_testbridge] page=gf_admin action=status etat=ferme calques=0 sommet=aucun',
        'rapport valide imprimé')
    local avant = #printed
    evenements['gf_testbridge:rapport'][1]({ page = 'gf_lobby' })
    T.equal(#printed, avant, 'rapport invalide ignoré')
end

-- Trajet complet de la console au client, puis du client au journal serveur.
do
    local connectes = { '7' }
    local serveur, sorties, commandes = chargerServeur('true', {
        GetPlayers = function() return connectes end,
    })
    local client = F.sandbox({ resource = 'gf_testbridge' })
    client.env.exports.gf_ui = { GetLayers = function() return { count = 0 } end }
    client:load(base .. 'protocol.lua')
    client:load(base .. 'client.lua')
    client.env.Wait = function() end
    local requete = '0123456789abcdef0123456789abcdef'
    local commande = commandes.gf_bridge.fn
    commande(0, { 'close', 'gf_menu', requete })
    local demande = serveur.sent[1]
    T.equal(demande.nom, 'gf_testbridge:demande', 'demande transmise')
    T.equal(demande.cible, 7, 'destinataire unique')
    T.equal(demande.args[1].requete, requete, 'requête transmise au client')
    client:emit(demande.nom, demande.args[1])
    client:runThread(#client.threads)
    local rapport = client.sent[1]
    T.equal(rapport.nom, 'gf_testbridge:rapport', 'réponse au serveur')
    T.equal(rapport.args[1].requete, requete, 'requête rendue par le client')
    local journaliser = serveur.events[rapport.nom][1]
    serveur.env.source = 7
    journaliser(rapport.args[1])
    T.equal(sorties[#sorties], '[gf_testbridge] page=gf_menu action=close etat=ferme calques=0 sommet=aucun requete='
        .. requete, 'requête identifiable dans le journal')
    local avant = #sorties
    for _, liste in ipairs({ {}, { '8' }, { '7', '8' } }) do
        connectes = liste
        journaliser(rapport.args[1])
        T.equal(#sorties, avant, 'aucun rapport sans le seul client attendu')
    end
    connectes = { '7' }
    commande(0, { 'status', 'gf_admin' })
    T.deepEqual(serveur.sent[2].args[1], { action = 'status', page = 'gf_admin' }, 'commande manuelle inchangée')
    commande(0, { 'open', 'gf_menu', 'tronquée' })
    T.equal(#serveur.sent, 2, 'aucune demande si la requête est invalide')
    local fils = #client.threads
    client:emit(demande.nom, { action = 'open', page = 'gf_menu', requete = 'tronquée' })
    T.equal(#client.threads, fils, 'aucune ouverture pour une requête invalide')
end

-- whoami : identifiants du joueur unique, pour poser un principal admin local.
do
    local _, printed, commandes = chargerServeur('true', {
        GetPlayers = function() return { '7' } end,
        GetPlayerIdentifiers = function()
            return { 'license:abc123', 'ip:10.0.0.1', 'fivem:42' }
        end,
    })
    commandes.gf_bridge.fn(0, { 'whoami' })
    T.equal(printed[#printed], '[gf_testbridge] identifiants : license:abc123, fivem:42',
        'identifiants du joueur unique')
end

T.finish('testbridge_server_test')
