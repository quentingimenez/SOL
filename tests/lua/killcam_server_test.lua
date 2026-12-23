-- =============================================================================
--  gf_killcam - serveur : ticket au kill, relais des morceaux vers la victime,
--  clip gardé en RAM pour les admins, abandons, liste et envoi admin.
--  Les vrais fichiers config.lua, parts.lua, store.lua et server.lua sont
--  exécutés dans le bac à sable tests/lua/lib/fivem.lua : aucune règle métier
--  n'est recopiée ici.
--  Lancement (racine du dépôt) : lua5.4 tests/lua/killcam_server_test.lua
-- =============================================================================

local RACINE = os.getenv('GF_ROOT') or '.'
package.path = RACINE .. '/tests/lua/lib/?.lua;' .. package.path

local F = require('fivem')
local T = require('assert')

local RESSOURCE = 'server-data/resources/[sol]/gf_killcam/'

-- Heure serveur : os.time() est figé à 1700000000 par le bac à sable, et
-- GetGameTimer() vaut 0 au chargement : killedAt = BASE_HEURE + GetGameTimer().
local BASE_HEURE = 1700000000 * 1000
local PREFIXE = '\x1a\x45\xdf\xa3'
local PARTIE = 131072
-- Plafond d'envoi tueur vers serveur (Config.Video.UploadBps) : le débit demandé ne le dépasse jamais.
local PLAFOND_ENVOI = 700000
-- Débit de relais serveur vers la victime ou l'admin (Config.Video.ForwardBps).
local DEBIT = 786432
-- Un morceau de PARTIE octets attend ceil(131072 * 1000 / 786432) + 50 ms.
local PAUSE_PARTIE = math.ceil(PARTIE * 1000 / DEBIT) + 50
local NOMS = { [1] = 'Victime', [2] = 'Tueur', [3] = 'Temoin', [4] = 'Admin', [5] = 'Autre' }
local CHAMPS_LISTE = {
    'bytes', 'durationMs', 'id', 'killedAt', 'killerId', 'killerName', 'mode', 'victimId', 'victimName', 'weapon',
}

-- Compteur global : toute lecture d'identifiant (licence, IP) par la ressource est une faute.
local IDENTIFIANTS = { lus = 0 }

-- Bac à sable serveur : joueurs 1 à 5 connectés, admin = 4.
local function serveur()
    local noms = {}
    for id, nom in pairs(NOMS) do noms[id] = nom end
    local admins = { [4] = true }
    -- Convars posées par le test (nom -> chaîne) ; une convar absente rend sa valeur par défaut.
    local convars, visites = {}, {}

    local sb = F.sandbox({
        resource = 'gf_killcam',
        globals = {
            os = { time = function() return 1700000000 end },
            GetPlayerName = function(id) return noms[id] end,
            GetResourceState = function() return 'started' end,
            GetConvar = function(nom, defaut)
                if convars[nom] == nil then return defaut end
                return convars[nom]
            end,
            GetPlayerIdentifiers = function()
                IDENTIFIANTS.lus = IDENTIFIANTS.lus + 1
                return {}
            end,
            GetPlayerEndpoint = function()
                IDENTIFIANTS.lus = IDENTIFIANTS.lus + 1
                return ''
            end,
        },
        exports = {
            gf_db = dofile('tests/lua/lib/visites.lua')({
                uid = function(id) return 3500 + id end, jeton = function(id) return visites[id] end,
            }),
            gf_core = {
                -- Appelée par exports.gf_core:Peut(src, 'killcams') : self en premier.
                Peut = function(_, id, action) return action == 'killcams' and admins[id] == true end,
            },
        },
    })
    sb:load(RESSOURCE .. 'config.lua')
    sb:load(RESSOURCE .. 'config_serveur.lua')
    sb:load(RESSOURCE .. 'parts.lua')
    sb:load(RESSOURCE .. 'debit.lua')
    sb:load(RESSOURCE .. 'store.lua')
    sb:load('server-data/resources/[sol]/gf_db/visites.lua')
    sb:load(RESSOURCE .. 'server.lua')

    sb.visites = visites
    sb.noms = noms
    sb.admins = admins
    sb.convars = convars
    return sb
end

-- Événements envoyés sous ce nom, dans l'ordre d'émission.
local function evenements(sb, nom)
    local trouves = {}
    for _, envoi in ipairs(sb.sent) do
        if envoi.nom == nom then trouves[#trouves + 1] = envoi end
    end
    return trouves
end

-- Envois de clip vers un joueur donné.
local function relais(sb, cible)
    local liste = {}
    for _, envoi in ipairs(evenements(sb, 'gf_killcam:videoPart')) do
        if envoi.cible == cible then liste[#liste + 1] = envoi end
    end
    return liste
end

-- Abandons annoncés à un joueur donné.
local function abandons(sb, cible)
    local liste = {}
    for _, envoi in ipairs(evenements(sb, 'gf_killcam:videoAbort')) do
        if envoi.cible == cible then liste[#liste + 1] = envoi end
    end
    return liste
end

-- Lance un handler serveur comme si `src` en était la source.
local function depuis(sb, src, nom, ...)
    sb.env.source = src
    local handlers = sb.events[nom]
    assert(handlers and handlers[1], 'handler absent : ' .. nom)
    handlers[1](...)
end

-- Tueur `tueur` tue la victime `victime` : le serveur demande le clip.
local function tuer(sb, victime, tueur, arme, mode)
    depuis(sb, tueur, 'gf:playerKilled', victime, tueur, arme, mode)
end

local function ticketDe(sb)
    local demandes = evenements(sb, 'gf_killcam:clipRequest')
    local derniere = demandes[#demandes]
    return derniere and derniere.args[1]
end

-- Tue la victime 1 par le tueur 2 et renvoie le ticket demandé au tueur.
local function tueEtDemande(sb, mode)
    tuer(sb, 1, 2, 24, mode or 'attack')
    return ticketDe(sb)
end

-- Morceau de taille donnée, valide (octets, en-tête WebM).
local function donnees(taille)
    return PREFIXE .. string.rep('A', taille - #PREFIXE)
end

-- Envoi d'un morceau par le tueur (source = tueur).
local function morceau(sb, src, ticket, index, total, data)
    depuis(sb, src, 'gf_killcam:clipPart', ticket, index, total, data)
end

-- Envoi complet d'un clip par le tueur, morceau après morceau.
local function envoyerClip(sb, ticket, morceaux)
    for index, data in ipairs(morceaux) do
        morceau(sb, 2, ticket, index, #morceaux, data)
    end
end

local function playerDropped(sb, src)
    depuis(sb, src, 'playerDropped')
end

-- Clés d'une table, triées.
local function cles(table_)
    local liste = {}
    for cle in pairs(table_) do liste[#liste + 1] = cle end
    table.sort(liste)
    return liste
end

-- Liste d'entiers ou de textes, triée.
local function triees(liste)
    local copie = {}
    for i, valeur in ipairs(liste) do copie[i] = valeur end
    table.sort(copie)
    return copie
end

-- ---------------------------------------------------------------- charge simulée
-- 300 joueurs simulés, 150 tickets simultanés, un fichier commun de 2 Mo
-- pour borner le coût du test. Aucun réseau réel ni mesure de CPU FXServer.
do
    local sb = serveur()
    for id = 1, 300 do sb.noms[id] = 'J' .. id end
    sb.convars.rateLimiter_latentEventFlood_rate = '600'
    local lectures = 0
    sb.env.GetPlayerName = function(id)
        lectures = lectures + 1
        return sb.noms[id]
    end
    for victime = 1, 150 do tuer(sb, victime, victime + 150, 24, 'redzone') end
    local demandes = evenements(sb, 'gf_killcam:clipRequest')
    T.equal(#demandes, 150, 'charge : un ticket par élimination')
    T.equal(lectures, 300, 'charge : une lecture de chaque nom à l’ouverture du ticket')
    local blocs = sb.env.GFKillcamParts.split(PREFIXE .. string.rep('\0\255', 999998), PARTIE)
    sb.sent = {}
    local octets, erreurs = 0, 0
    for i, data in ipairs(blocs) do
        for victime, demande in ipairs(demandes) do
            local ticket = demande.args[1]
            morceau(sb, victime + 150, ticket, i, #blocs, data)
            if i == 2 then morceau(sb, victime + 150, ticket, i, #blocs, data) end
            local envoi = sb.sent[#sb.sent]
            if envoi and envoi.nom == 'gf_killcam:videoPart' and envoi.cible == victime
                and envoi.args[2] == ticket and envoi.args[5] == data then
                octets = octets + #envoi.args[5]
            else
                erreurs = erreurs + 1
            end
        end
        sb:advance(243)
    end
    T.equal(erreurs, 0, 'charge : aucun croisement de destinataires')
    T.equal(octets, 300000000, 'charge : 2 Mo par clip transmis sans expansion')
    T.equal(#sb.sent, 150 * #blocs, 'charge : aucun doublon relayé')
    depuis(sb, 4, 'gf_killcam:adminList')
    local archives = evenements(sb, 'gf_killcam:adminList')[1].args[1]
    T.equal(#archives, 83, 'charge : 83 fichiers de 2 Mo tiennent sous 160 Mio')
    T.equal(archives[1] and archives[1].id, demandes[150].args[1], 'charge : dernier clip conservé')
    T.equal(archives[83] and archives[83].id, demandes[68].args[1], 'charge : éviction du plus ancien')
end

-- ---------------------------------------------------------------- configuration
do
    local sb = serveur()
    local C = sb.env.Config
    T.equal(C.Enabled, true, 'config : ressource activée')
    T.equal(C.ReplaySeconds, 8, 'config : ReplaySeconds 8')
    T.deepEqual(C.Modes, { attack = true, redzone = true }, 'config : modes attack et redzone')
    T.equal(C.Video.Enabled, true, 'config : vidéo activée')
    T.equal(C.Video.Width, 1280, 'config : largeur 1280')
    T.equal(C.Video.Height, 720, 'config : hauteur 720')
    T.equal(C.Video.Fps, 30, 'config : 30 images par seconde')
    T.equal(C.Video.Bitrate, 2000000, 'config : débit vidéo 2000000 bit/s')
    T.equal(C.Video.RingMs, 30000, 'config : anneau de 30 s')
    T.equal(C.Video.ClockMs, 60000, 'config : horloge incrustée rafraîchie toutes les 60 s')
    T.equal(C.Video.PartBytes, PARTIE, 'config : morceau de 128 Kio')
    T.equal(C.Video.MaxParts, 36, 'config : 36 morceaux au plus')
    T.equal(C.Video.MaxClipBytes, 36 * PARTIE, 'config : clip de 4,5 Mio au plus')
    T.equal(C.Video.UploadBps, PLAFOND_ENVOI, 'config : plafond d envoi tueur vers serveur à 700000 o/s')
    T.equal(C.Video.ForwardBps, DEBIT, 'config : relais serveur vers victime à 786432 o/s')
    T.equal(C.Video.WaitMs, 12000, 'config : 12 s pour recevoir tout le clip')
    T.equal(C.Video.MaxWatchMs, 30000, 'config : visionnage de la victime plafonné à 30 s')
    T.equal(C.Video.EndMarginMs, 3000, 'config : marge de fin de lecture 3 s (plus lue)')
    T.equal(C.Video.KeepMs, 600000, 'config : clips gardés 10 minutes')
    T.equal(C.Video.MaxClips, 100, 'config : 100 clips au plus')
    T.equal(C.Video.MaxStoreBytes, 160 * 1024 * 1024, 'config : 160 Mio en RAM au plus')
    for _, cle in ipairs({ 'BufferSeconds', 'SampleMs', 'BatchMs', 'MaxOthers', 'OthersRadius' }) do
        T.equal(C[cle], nil, 'config : ' .. cle .. ' supprimé')
    end
    T.equal(C.Video.Bps, nil, 'config : Video.Bps supprimé')
    T.equal(C.Video.MarginMs, nil, 'config : Video.MarginMs supprimé')

    for _, nom in ipairs({ 'gf:playerKilled', 'playerDropped', 'gf_killcam:clipPart', 'gf_killcam:clipFailed',
        'gf_killcam:adminList', 'gf_killcam:adminWatch', 'gf_killcam:adminCancel', 'gf_killcam:heure' }) do
        T.check(sb.events[nom] ~= nil and sb.events[nom][1] ~= nil, 'handler présent : ' .. nom)
    end
    for _, nom in ipairs({ 'gf_killcam:samples', 'gf_killcam:clip', 'gf:modeLeft' }) do
        T.equal(sb.events[nom], nil, 'handler supprimé : ' .. nom)
    end
    T.check(type(sb.provided.RemainingMs) == 'function', 'export RemainingMs présent')
end

-- ---------------------------------------------------------------- ticket au kill
do
    local sb = serveur()
    local ticket = tueEtDemande(sb)
    T.deepEqual(evenements(sb, 'gf_killcam:pending')[1].args, { ticket, 'Tueur' }, 'nom au moment du kill')
    sb.noms[1] = nil
    morceau(sb, 2, ticket, 1, 1, donnees(16))
    T.equal(#relais(sb, 1), 0, 'la présence de la victime est revérifiée au relais')

    sb.noms[2] = 'Nouveau'
    ticket = tueEtDemande(sb)
    T.equal(#evenements(sb, 'gf_killcam:pending'), 1, 'aucune nouvelle annonce si la victime est déjà absente')
    morceau(sb, 2, ticket, 1, 1, donnees(16))
    depuis(sb, 4, 'gf_killcam:adminList')
    local archives = evenements(sb, 'gf_killcam:adminList')[1].args[1]
    T.equal(archives[1].killerName, 'Nouveau', 'nom relu pour le nouveau ticket')
    T.equal(archives[1].victimName, '?', 'nom de remplacement de la victime absente')
    T.equal(archives[2].killerName, 'Tueur', 'premier nom inchangé')
    T.equal(archives[2].victimName, 'Victime', 'nom de la victime au premier kill')
end

do
    local sb = serveur()
    sb:advance(500)
    tuer(sb, 1, 2, 24, 'attack')
    local demandes = evenements(sb, 'gf_killcam:clipRequest')
    T.equal(#demandes, 1, 'kill : une seule demande de clip')
    T.equal(demandes[1] and demandes[1].cible, 2, 'kill : demande adressée au tueur')
    local ticket = demandes[1] and demandes[1].args[1]
    T.check(type(ticket) == 'string' and #ticket <= 48 and ticket:match('^[%w%-]+$') ~= nil,
        'kill : ticket de 48 octets au plus, [%w%-] uniquement')
    T.equal(demandes[1] and demandes[1].args[2], 8000, 'kill : durée demandée = ReplaySeconds')
    T.equal(sb.provided.RemainingMs(1), 12000, 'kill : victime retenue WaitMs')
    T.equal(sb.provided.RemainingMs(9), 0, 'kill : joueur sans attente = 0')
    sb:advance(1000)
    T.equal(sb.provided.RemainingMs(1), 11000, 'kill : attente décroissante')
end

do
    local sb = serveur()
    tuer(sb, 1, 2, 24, 'lobby')
    tuer(sb, 1, 2, 24, nil)
    tuer(sb, 1, 2, 24, 42)
    T.equal(#evenements(sb, 'gf_killcam:clipRequest'), 0, 'mode : aucun ticket hors Config.Modes')
    tuer(sb, 1, 2, 24, 'redzone')
    T.equal(#evenements(sb, 'gf_killcam:clipRequest'), 1, 'mode : redzone accepté')
end

do
    local sb = serveur()
    tuer(sb, 1, 1, 24, 'attack')
    tuer(sb, 1, 6, 24, 'attack')
    sb.env.GetPlayerName = function() error('pas de lecture native pour un identifiant invalide') end
    tuer(sb, 1, 0, 24, 'attack')
    tuer(sb, 1, -1, 24, 'attack')
    tuer(sb, 1, '2', 24, 'attack')
    tuer(sb, 1, 2.5, 24, 'attack')
    tuer(sb, 0, 2, 24, 'attack')
    tuer(sb, 'x', 2, 24, 'attack')
    T.equal(#evenements(sb, 'gf_killcam:clipRequest'), 0,
        'kill : auto-kill, tueur absent ou arguments invalides refusés')
end

do
    local sb = serveur()
    sb.env.Config.Enabled = false
    tuer(sb, 1, 2, 24, 'attack')
    sb.env.Config.Enabled = true
    sb.env.Config.Video.Enabled = false
    tuer(sb, 1, 2, 24, 'attack')
    T.equal(#evenements(sb, 'gf_killcam:clipRequest'), 0, 'kill : aucun ticket quand la ressource ou la vidéo est coupée')
    T.equal(sb.provided.RemainingMs(1), 0, 'kill : aucune attente quand la vidéo est coupée')
end

do
    local sb = serveur()
    sb.env.Config.ReplaySeconds = 30
    tuer(sb, 1, 2, 24, 'attack')
    T.equal(evenements(sb, 'gf_killcam:clipRequest')[1].args[2], 12000, 'durée : plafonnée à 12 s')
    sb = serveur()
    sb.env.Config.ReplaySeconds = 1
    tuer(sb, 1, 2, 24, 'attack')
    T.equal(evenements(sb, 'gf_killcam:clipRequest')[1].args[2], 3000, 'durée : plancher de 3 s')
end

-- ---------------------------------------------------------------- débit demandé au tueur
-- Le débit d'envoi suit la limite de FXServer, lue à chaque kill dans la convar
-- rateLimiter_latentEventFlood_rate : 600 donne 682333 o/s ; 150, une convar absente
-- ou farfelue donnent le repli 170583 o/s. Le plafond Config.Video.UploadBps n'est
-- jamais dépassé. Le débit est transmis en 3e argument de clipRequest (ticket, durée, débit).
local function debitDemande(valeur)
    local sb = serveur()
    if valeur ~= nil then sb.convars['rateLimiter_latentEventFlood_rate'] = valeur end
    tuer(sb, 1, 2, 24, 'attack')
    local demande = evenements(sb, 'gf_killcam:clipRequest')[1]
    return demande and demande.args[3]
end

do
    T.equal(debitDemande(nil), 170583, 'débit : convar absente, limite 150 par défaut, 170583 o/s')
    T.equal(debitDemande('150'), 170583, 'débit : limite 150 donne 170583 o/s')
    T.equal(debitDemande('600'), 682333, 'débit : limite 600 (server.cfg) donne 682333 o/s')
    T.equal(math.type(debitDemande('600')), 'integer', 'débit : valeur entière')
    T.equal(debitDemande('5000'), PLAFOND_ENVOI, 'débit : limite haute plafonnée à Config.Video.UploadBps')
    for _, farfelu in ipairs({ 'abc', '', '-5', '0', 'nan' }) do
        T.equal(debitDemande(farfelu), 170583, 'débit : convar « ' .. farfelu .. ' » donne le repli 170583')
    end
end

-- La convar est lue à chaque kill : un changement prend effet au kill suivant.
do
    local sb = serveur()
    sb.convars['rateLimiter_latentEventFlood_rate'] = '600'
    tuer(sb, 1, 2, 24, 'attack')
    sb.convars['rateLimiter_latentEventFlood_rate'] = '150'
    tuer(sb, 1, 2, 24, 'attack')
    local demandes = evenements(sb, 'gf_killcam:clipRequest')
    T.equal(demandes[1] and demandes[1].args[3], 682333, 'débit : premier kill à la limite 600')
    T.equal(demandes[2] and demandes[2].args[3], 170583, 'débit : second kill relit la limite 150')
end

-- ---------------------------------------------------------------- relais et clip complet
do
    local sb = serveur()
    sb:advance(1234)
    local t0 = sb.now
    local ticket = tueEtDemande(sb)
    sb.sent = {}
    morceau(sb, 2, ticket, 1, 2, donnees(100))
    local premier = relais(sb, 1)
    T.equal(#premier, 1, 'relais : morceau 1 relayé aussitôt à la victime')
    T.equal(premier[1] and premier[1].args[1], DEBIT, 'relais : débit ForwardBps')
    T.equal(premier[1] and premier[1].args[2], ticket, 'relais : ticket transmis')
    T.equal(premier[1] and premier[1].args[3], 1, 'relais : index transmis')
    T.equal(premier[1] and premier[1].args[4], 2, 'relais : total transmis')
    T.equal(premier[1] and premier[1].args[5], donnees(100), 'relais : données inchangées')
    T.deepEqual(premier[1] and premier[1].args[6], {
        durationMs = 8000, killerName = 'Tueur', killerId = 3502, victimName = 'Victime', victimId = 3501,
        weapon = 24, mode = 'attack', killedAt = BASE_HEURE + t0, admin = false,
    }, 'relais : meta du morceau 1, sans identifiant')
    morceau(sb, 2, ticket, 2, 2, donnees(50))
    local second = relais(sb, 1)[2]
    T.equal(second and second.args[6], nil, 'relais : pas de meta hors morceau 1')
    T.equal(#abandons(sb, 1), 0, 'relais : aucun abandon')
end

do
    local sb = serveur()
    local ticket = tueEtDemande(sb)
    sb.sent = {}
    envoyerClip(sb, ticket, { donnees(100), donnees(200), 'AAAA' })
    T.equal(#relais(sb, 1), 3, 'clip : chaque morceau relayé à la victime')
    -- Dernier morceau de 4 octets : ceil(4 * 1000 / 786432) + 5000 pour démarrer la lecture.
    T.equal(sb.provided.RemainingMs(1), math.ceil(4 * 1000 / DEBIT) + 5000,
        'clip : attente = transfert du dernier morceau + 5 s de démarrage')
end

-- ---------------------------------------------------------------- refus : abandon
-- Un refus abandonne le ticket : la victime est prévenue, sa attente levée, et
-- les morceaux suivants ne sont plus relayés.
local function refuse(nom, action)
    local sb = serveur()
    local ticket = tueEtDemande(sb)
    sb.sent = {}
    action(sb, ticket)
    T.equal(#abandons(sb, 1), 1, 'refus : ' .. nom .. ' abandonne le ticket')
    T.equal(abandons(sb, 1)[1] and abandons(sb, 1)[1].args[1], ticket,
        'refus : ' .. nom .. ' annonce le ticket à la victime')
    T.equal(sb.provided.RemainingMs(1), 0, 'refus : ' .. nom .. ' lève l attente')
    sb.sent = {}
    morceau(sb, 2, ticket, 1, 2, donnees(16))
    T.equal(#relais(sb, 1), 0, 'refus : ' .. nom .. ' ne relaie plus rien ensuite')
end

refuse('source autre que le tueur', function(sb, t) morceau(sb, 1, t, 1, 2, donnees(16)) end)
refuse('index nul', function(sb, t) morceau(sb, 2, t, 0, 2, donnees(16)) end)
refuse('index au-delà du total', function(sb, t) morceau(sb, 2, t, 3, 2, donnees(16)) end)
refuse('index non entier', function(sb, t) morceau(sb, 2, t, 1.5, 2, donnees(16)) end)
refuse('total nul', function(sb, t) morceau(sb, 2, t, 1, 0, donnees(16)) end)
refuse('total au-delà de MaxParts', function(sb, t) morceau(sb, 2, t, 1, 37, donnees(16)) end)
refuse('données vides', function(sb, t) morceau(sb, 2, t, 1, 2, '') end)
refuse('ancien texte refusé', function(sb, t) morceau(sb, 2, t, 1, 2, 'GkXf!') end)
refuse('données trop longues', function(sb, t) morceau(sb, 2, t, 1, 2, donnees(PARTIE + 1)) end)
refuse('morceau 1 sans en-tête WebM', function(sb, t) morceau(sb, 2, t, 1, 2, 'AAAA') end)

do
    local sb = serveur()
    local t = tueEtDemande(sb)
    morceau(sb, 2, t, 1, 2, donnees(16))
    sb.sent = {}
    morceau(sb, 2, t, 2, 3, donnees(16))
    T.equal(#abandons(sb, 1), 1, 'refus : total qui change d un morceau à l autre abandonne le ticket')
end

do
    local sb = serveur()
    sb.env.Config.Video.MaxClipBytes = 150
    local t = tueEtDemande(sb)
    morceau(sb, 2, t, 1, 2, donnees(100))
    sb.sent = {}
    morceau(sb, 2, t, 2, 2, donnees(60))
    T.equal(#abandons(sb, 1), 1, 'refus : total cumulé au-delà de MaxClipBytes abandonne le ticket')
end

-- ---------------------------------------------------------------- ignorés sans effet
do
    local sb = serveur()
    local t = tueEtDemande(sb)
    morceau(sb, 2, t, 1, 2, donnees(16))
    sb.sent = {}
    morceau(sb, 2, t, 1, 2, donnees(16))
    T.equal(#relais(sb, 1), 0, 'doublon : morceau déjà reçu ignoré, pas de relais')
    T.equal(#abandons(sb, 1), 0, 'doublon : ignoré sans abandon')
    T.check(sb.provided.RemainingMs(1) > 0, 'doublon : attente toujours active')
end

do
    local sb = serveur()
    local t = tueEtDemande(sb)
    sb.sent = {}
    morceau(sb, 2, 'k999-abc', 1, 1, donnees(16))
    morceau(sb, 2, 42, 1, 1, donnees(16))
    morceau(sb, 2, string.rep('k', 49), 1, 1, donnees(16))
    morceau(sb, 2, 'a b', 1, 1, donnees(16))
    T.equal(#sb.sent, 0, 'ticket : inconnu, trop long ou mal formé, ignoré sans effet')
    morceau(sb, 2, t, 1, 1, donnees(16))
    T.equal(#relais(sb, 1), 1, 'ticket : le ticket valide reste utilisable')
end

do
    local sb = serveur()
    local t = tueEtDemande(sb)
    sb.sent = {}
    depuis(sb, 1, 'gf_killcam:clipFailed', t)
    T.equal(#abandons(sb, 1), 0, 'clipFailed : venant de la victime, sans effet')
    depuis(sb, 2, 'gf_killcam:clipFailed', 'k999-abc')
    T.equal(#abandons(sb, 1), 0, 'clipFailed : ticket inconnu, sans effet')
    depuis(sb, 2, 'gf_killcam:clipFailed', t)
    T.equal(#abandons(sb, 1), 1, 'clipFailed : du tueur, ticket abandonné')
    T.equal(sb.provided.RemainingMs(1), 0, 'clipFailed : attente levée')
end

-- ---------------------------------------------------------------- délais et départs
do
    local sb = serveur()
    local t = tueEtDemande(sb)
    morceau(sb, 2, t, 1, 2, donnees(16))
    sb.sent = {}
    sb:advance(11999)
    T.equal(#abandons(sb, 1), 0, 'attente : pas d abandon avant WaitMs')
    sb:advance(1)
    T.equal(#abandons(sb, 1), 1, 'attente : abandon à WaitMs si le clip n est pas complet')
    T.equal(sb.provided.RemainingMs(1), 0, 'attente : victime libérée à l expiration')
    morceau(sb, 2, t, 2, 2, donnees(16))
    T.equal(#relais(sb, 1), 0, 'attente : morceau tardif ignoré')
end

do
    local sb = serveur()
    local t = tueEtDemande(sb)
    envoyerClip(sb, t, { donnees(16) })
    sb.sent = {}
    sb:advance(12001)
    T.equal(#abandons(sb, 1), 0, 'attente : clip complet, aucun abandon à WaitMs')
end

do
    local sb = serveur()
    local t = tueEtDemande(sb)
    morceau(sb, 2, t, 1, 2, donnees(16))
    sb.sent = {}
    playerDropped(sb, 2)
    T.equal(#abandons(sb, 1), 1, 'tueur parti : ticket abandonné, victime prévenue')
    T.equal(sb.provided.RemainingMs(1), 0, 'tueur parti : attente levée')
    morceau(sb, 2, t, 2, 2, donnees(16))
    T.equal(#relais(sb, 1), 0, 'tueur parti : plus aucun morceau relayé')
end

-- La victime part en cours de transfert : plus rien ne part vers elle, mais le
-- clip reste gardé pour les admins.
do
    local sb = serveur()
    local t = tueEtDemande(sb)
    morceau(sb, 2, t, 1, 2, donnees(16))
    playerDropped(sb, 1)
    sb.noms[1] = nil
    sb.sent = {}
    morceau(sb, 2, t, 2, 2, donnees(16))
    T.equal(#relais(sb, 1), 0, 'victime partie : plus rien relayé')
    T.equal(#abandons(sb, 1), 0, 'victime partie : aucun abandon envoyé à un joueur absent')
    T.equal(sb.provided.RemainingMs(1), 0, 'victime partie : aucune attente retenue')
    depuis(sb, 4, 'gf_killcam:adminList')
    local liste = evenements(sb, 'gf_killcam:adminList')[1]
    T.equal(liste and #liste.args[1], 1, 'victime partie : le clip reste gardé pour les admins')
end

-- Un autre joueur qui reprend l'identifiant de la victime ne reçoit rien du clip.
do
    local sb = serveur()
    local t = tueEtDemande(sb)
    morceau(sb, 2, t, 1, 2, donnees(16))
    playerDropped(sb, 1)
    sb.noms[1] = 'Nouvelle'
    sb.sent = {}
    morceau(sb, 2, t, 2, 2, donnees(16))
    T.equal(#relais(sb, 1), 0, 'identifiant réutilisé : aucun morceau pour le nouveau joueur')
    T.equal(sb.provided.RemainingMs(1), 0, 'identifiant réutilisé : aucune attente pour le nouveau joueur')
end

-- ---------------------------------------------------------------- admins : liste
do
    local sb = serveur()
    depuis(sb, 2, 'gf_killcam:adminList')
    T.equal(#evenements(sb, 'gf_killcam:adminList'), 0, 'liste : non admin, aucune réponse')
end

do
    local sb = serveur()
    depuis(sb, 4, 'gf_killcam:adminList')
    local reponse = evenements(sb, 'gf_killcam:adminList')
    T.equal(#reponse, 1, 'liste : l admin reçoit une réponse')
    T.equal(reponse[1] and reponse[1].cible, 4, 'liste : réponse adressée à l admin')
    T.deepEqual(reponse[1] and reponse[1].args[1], {}, 'liste : vide sans clip')
end

do
    local sb = serveur()
    local t1 = tueEtDemande(sb)
    envoyerClip(sb, t1, { donnees(16) })
    sb:advance(1000)
    local t2 = tueEtDemande(sb, 'redzone')
    envoyerClip(sb, t2, { donnees(32) })
    sb.sent = {}
    depuis(sb, 4, 'gf_killcam:adminList')
    local liste = evenements(sb, 'gf_killcam:adminList')[1].args[1]
    T.equal(#liste, 2, 'liste : deux clips')
    T.equal(liste[1].id, t2, 'liste : du plus récent au plus ancien')
    T.equal(liste[1].bytes, 32, 'liste : longueur en octets')
    T.equal(liste[1].mode, 'redzone', 'liste : mode du kill')
    T.equal(liste[1].killedAt, BASE_HEURE + 1000, 'liste : heure serveur du kill')
    T.equal(liste[1].data, nil, 'liste : aucune donnée vidéo')
    T.deepEqual(cles(liste[1]), triees(CHAMPS_LISTE), 'liste : champs autorisés seulement')
end

-- Une demande de liste par seconde au plus : la demande à 999 ms est ignorée.
do
    local sb = serveur()
    depuis(sb, 4, 'gf_killcam:adminList')
    sb:advance(999)
    depuis(sb, 4, 'gf_killcam:adminList')
    T.equal(#evenements(sb, 'gf_killcam:adminList'), 1, 'liste : deuxième demande à 999 ms ignorée')
    sb:advance(1)
    depuis(sb, 4, 'gf_killcam:adminList')
    T.equal(#evenements(sb, 'gf_killcam:adminList'), 2, 'liste : demande à 1000 ms acceptée')
end

do
    local sb = serveur()
    sb.env.exports.gf_core.Peut = function() error('export indisponible') end
    depuis(sb, 4, 'gf_killcam:adminList')
    T.equal(#evenements(sb, 'gf_killcam:adminList'), 0,
        'liste : export Peut en erreur, aucune réponse et aucune erreur')
end

-- Conservation : le clip reste listé à KeepMs moins 1 ms, puis disparaît.
do
    local sb = serveur()
    local t = tueEtDemande(sb)
    envoyerClip(sb, t, { donnees(16) })
    sb:advance(599999)
    depuis(sb, 4, 'gf_killcam:adminList')
    T.equal(#evenements(sb, 'gf_killcam:adminList')[1].args[1], 1, 'conservation : clip listé à KeepMs moins 1 ms')
end
do
    local sb = serveur()
    local t = tueEtDemande(sb)
    envoyerClip(sb, t, { donnees(16) })
    sb:advance(600000)
    depuis(sb, 4, 'gf_killcam:adminList')
    T.equal(#evenements(sb, 'gf_killcam:adminList')[1].args[1], 0, 'conservation : clip effacé après KeepMs')
    sb.sent = {}
    depuis(sb, 4, 'gf_killcam:adminWatch', t, 7)
    T.equal(#relais(sb, 4), 0, 'conservation : clip expiré jamais envoyé à l admin')
end

-- Une fois le serveur vide, aucun autre appel à la liste ou au stockage ne
-- doit être nécessaire pour libérer les octets. Les volumes dépassent
-- largement les quelques Kio de métadonnées et de minuteries du scénario.
do
    local sb = serveur()
    local function memoireKio()
        collectgarbage('collect')
        return collectgarbage('count')
    end
    local function archiver()
        local t = tueEtDemande(sb)
        for i = 1, 8 do morceau(sb, 2, t, i, 8, donnees(PARTIE)) end
        sb.sent = {}
    end
    local avant = memoireKio()
    archiver()
    sb:advance(1000)
    archiver()
    sb:advance(sb.env.Config.Video.KeepMs - 1001)
    T.check(memoireKio() > avant + 1950, 'les deux archives restent en mémoire avant expiration')
    sb:advance(1)
    local apres = memoireKio() - avant
    T.check(apres >= 950 and apres < 1150, 'une seule archive expire à dix minutes sans autre activité')
    sb:advance(1000)
    T.check(memoireKio() < avant + 100, 'aucune vidéo conservée en mémoire après la dernière expiration')
    T.equal(#sb.timeouts, 0, 'plus aucun réveil après expiration du dernier clip')
    archiver()
    sb:advance(sb.env.Config.Video.KeepMs)
    T.check(memoireKio() < avant + 100, 'nouvel enregistrement après une période inactive')
end

-- Le contrôle des droits peut suspendre le traitement de la demande.
do
    for _, action in ipairs({ 'départ', 'remplacement', 'expiration' }) do
        local sb = serveur()
        local t = tueEtDemande(sb)
        envoyerClip(sb, t, { donnees(64) })
        local droit = sb.env.exports.gf_core.Peut
        sb.env.exports.gf_core.Peut = function()
            sb.env.exports.gf_core.Peut = droit
            if action == 'départ' then
                playerDropped(sb, 4)
                sb.noms[4] = 'Nouvelle connexion'
            elseif action == 'remplacement' then
                sb:advance(1000)
                depuis(sb, 4, 'gf_killcam:adminList')
            else
                sb:advance(sb.env.Config.Video.KeepMs + 1)
            end
            return true
        end
        depuis(sb, 4, 'gf_killcam:adminList')
        local listes = evenements(sb, 'gf_killcam:adminList')
        T.equal(#listes, action == 'départ' and 0 or 1, 'liste différée, seule la demande courante reçoit une réponse après ' .. action)
        if action == 'expiration' then
            T.equal(#listes[1].args[1], 0, 'liste vérifiée à la date de réponse')
        end
    end
end

-- ---------------------------------------------------------------- admins : visionnage
do
    local sb = serveur()
    local t = tueEtDemande(sb)
    local gros = { donnees(PARTIE), string.rep('B', PARTIE), string.rep('C', 10) }
    envoyerClip(sb, t, gros)
    sb.sent = {}
    depuis(sb, 4, 'gf_killcam:adminWatch', t, 7)
    T.equal(#relais(sb, 4), 1, 'admin : premier morceau envoyé aussitôt')
    sb:advance(PAUSE_PARTIE - 1)
    T.equal(#relais(sb, 4), 1, 'admin : morceau 2 pas avant la fin estimée du morceau 1')
    sb:advance(1)
    T.equal(#relais(sb, 4), 2, 'admin : morceau 2 à ceil(taille / débit) + 50 ms')
    sb:advance(PAUSE_PARTIE)
    local recus = relais(sb, 4)
    T.equal(#recus, 3, 'admin : morceau 3 envoyé')
    T.equal(recus[1] and recus[1].args[2], t, 'admin : ticket du clip transmis')
    T.equal(recus[1] and recus[1].args[4], 3, 'admin : total transmis')
    T.equal(recus[1] and recus[1].args[1], DEBIT, 'admin : débit ForwardBps')
    T.deepEqual(recus[1] and recus[1].args[6], {
        durationMs = 8000, killerName = 'Tueur', killerId = 3502, victimName = 'Victime', victimId = 3501,
        weapon = 24, mode = 'attack', killedAt = BASE_HEURE, admin = true,
    }, 'admin : meta du morceau 1 avec admin = vrai')
    T.equal(recus[2] and recus[2].args[6], nil, 'admin : pas de meta hors morceau 1')
    T.equal(recus[3] and recus[3].args[5], string.rep('C', 10), 'admin : dernier morceau')
    local reconstitue = {}
    for i, envoi in ipairs(recus) do reconstitue[i] = envoi.args[5] end
    T.equal(table.concat(reconstitue), table.concat(gros), 'admin : la concaténation redonne le clip')
end

-- Envoi binaire relayé et conservé sans concaténation ni redécoupage.
do
    local sb = serveur()
    local t = tueEtDemande(sb)
    local blocs = { PREFIXE .. '\0\255', '\x80\0\1\2', '\xfe\0' }
    morceau(sb, 2, t, 3, 3, blocs[3])
    morceau(sb, 2, t, 1, 3, blocs[1])
    morceau(sb, 2, t, 2, 3, blocs[2])
    T.equal(#relais(sb, 1), 3, 'tous les morceaux binaires relayés à la victime')
    sb.sent = {}
    for _, jeton in ipairs({ -1, 0, '1', 1.5, 0/0 }) do
        depuis(sb, 4, 'gf_killcam:adminWatch', t, jeton)
    end
    T.equal(#relais(sb, 4), 0, 'numéro de session incorrect refusé')
    depuis(sb, 4, 'gf_killcam:adminWatch', t, 9)
    depuis(sb, 2, 'gf_killcam:adminCancel', 9)
    depuis(sb, 4, 'gf_killcam:adminCancel', 10)
    sb:advance(51)
    local recus = relais(sb, 4)
    T.equal(#recus, 2, 'ni autre joueur ni autre session ne coupe le transfert')
    T.equal(recus[1] and recus[1].args[5], blocs[1], 'morceau 1 inchangé')
    T.equal(recus[2] and recus[2].args[5], blocs[2], 'morceau 2 inchangé')
    T.equal(recus[2] and recus[2].args[7], 9, 'tous les morceaux portent le numéro de lecture')
    depuis(sb, 4, 'gf_killcam:adminCancel', 9)
    sb:advance(PAUSE_PARTIE)
    T.equal(#relais(sb, 4), 2, 'fermeture de la liste arrête l’envoi')
    depuis(sb, 4, 'gf_killcam:adminWatch', t, 10)
    sb.env.exports.gf_core.Peut = function() return false end
    sb:advance(PAUSE_PARTIE)
    T.equal(#relais(sb, 4), 3, 'retrait du droit pendant le transfert')
end

-- L'export de droits peut attendre la base. Le jeton est réservé avant
-- l'appel, pour qu'une fermeture ou un départ en cours de vérification gagne.
do
    for _, action in ipairs({ 'fermer', 'partir', 'remplacer' }) do
        local sb = serveur()
        local t = tueEtDemande(sb)
        envoyerClip(sb, t, { donnees(32) })
        sb.sent = {}
        local droit = sb.env.exports.gf_core.Peut
        sb.env.exports.gf_core.Peut = function()
            sb.env.exports.gf_core.Peut = droit
            if action == 'partir' then
                playerDropped(sb, 4)
            else
                depuis(sb, 4, 'gf_killcam:adminCancel', 3)
                if action == 'remplacer' then depuis(sb, 4, 'gf_killcam:adminWatch', t, 4) end
            end
            return true
        end
        depuis(sb, 4, 'gf_killcam:adminWatch', t, 3)
        sb:advance(PAUSE_PARTIE)
        local recus = relais(sb, 4)
        T.equal(#recus, action == 'remplacer' and 1 or 0, 'droit tardif : ' .. action)
        if action == 'remplacer' then
            T.equal(recus[1] and recus[1].args[7], 4, 'droit tardif : seul le remplaçant part')
        end
    end
end

do
    local sb = serveur()
    local t = tueEtDemande(sb)
    envoyerClip(sb, t, { donnees(PARTIE), 'fin' })
    sb.sent = {}
    for demande = 1, 15 do
        depuis(sb, 4, 'gf_killcam:adminWatch', t, demande)
        depuis(sb, 4, 'gf_killcam:adminCancel', demande)
    end
    depuis(sb, 4, 'gf_killcam:adminWatch', t, 16)
    sb:advance(PAUSE_PARTIE - 1)
    T.equal(#relais(sb, 4), 1, 'quinze annulations ne rendent pas le budget du premier morceau')
    sb:advance(1)
    local recus = relais(sb, 4)
    T.equal(#recus, 2, 'nouvel envoi après la pause du précédent')
    T.equal(recus[2] and recus[2].args[7], 16, 'seule la dernière demande est servie')
    sb:advance(PAUSE_PARTIE)
    depuis(sb, 4, 'gf_killcam:adminWatch', t, 17)
    sb:advance(50)
    T.equal(#relais(sb, 4), 3, 'le dernier morceau aussi consomme son budget')
    sb:advance(1)
    T.equal(#relais(sb, 4), 4, 'demande suivante servie après la pause finale')
end

-- Un seul envoi à la fois par admin : le second est ignoré tant que le premier court.
do
    local sb = serveur()
    local t = tueEtDemande(sb)
    envoyerClip(sb, t, { donnees(PARTIE), string.rep('B', PARTIE), 'CCCC' })
    sb.sent = {}
    depuis(sb, 4, 'gf_killcam:adminWatch', t, 7)
    depuis(sb, 4, 'gf_killcam:adminWatch', t, 7)
    -- Le bac à sable fixe l'heure avant de lancer les minuteries : une chaîne de
    -- SetTimeout ne progresse donc que d'un maillon par advance.
    sb:advance(PAUSE_PARTIE)
    sb:advance(PAUSE_PARTIE)
    T.equal(#relais(sb, 4), 3, 'admin : un seul envoi à la fois, aucun doublon')
    depuis(sb, 4, 'gf_killcam:adminWatch', t, 7)
    sb:advance(51)
    T.equal(#relais(sb, 4), 4, 'admin : nouvel envoi accepté une fois le précédent terminé')
end

-- L'admin part en cours d'envoi : le reste n'est plus envoyé.
do
    local sb = serveur()
    local t = tueEtDemande(sb)
    envoyerClip(sb, t, { donnees(PARTIE), string.rep('B', PARTIE), 'CCCC' })
    sb.sent = {}
    depuis(sb, 4, 'gf_killcam:adminWatch', t, 7)
    playerDropped(sb, 4)
    sb:advance(PAUSE_PARTIE)
    sb:advance(PAUSE_PARTIE)
    T.equal(#relais(sb, 4), 1, 'admin parti : envoi annulé, aucun morceau de plus')
end

do
    local sb = serveur()
    local t = tueEtDemande(sb)
    envoyerClip(sb, t, { donnees(16) })
    sb.sent = {}
    depuis(sb, 2, 'gf_killcam:adminWatch', t, 7)
    depuis(sb, 4, 'gf_killcam:adminWatch', 'k999-abc', 7)
    depuis(sb, 4, 'gf_killcam:adminWatch', 42, 7)
    T.equal(#sb.sent, 0, 'admin : non admin, id inconnu ou mal formé, aucun envoi')
end

-- ---------------------------------------------------------------- heure du serveur
do
    local sb = serveur()
    sb:advance(1234)
    for _, cle in ipairs({ 0, -7, '91', true, math.huge, 2147483648, 1.2 }) do
        depuis(sb, 1, 'gf_killcam:heure', cle)
    end
    depuis(sb, 1, 'gf_killcam:heure')
    T.equal(#evenements(sb, 'gf_killcam:heure'), 0, 'référence horaire invalide ignorée')
    depuis(sb, 1, 'gf_killcam:heure', 91)
    local heures = evenements(sb, 'gf_killcam:heure')
    T.equal(#heures, 1, 'heure : une réponse à la demande')
    T.equal(heures[1] and heures[1].args[1], BASE_HEURE + 1234, 'heure : base + GetGameTimer')
    T.equal(heures[1] and heures[1].args[2], 3501, 'heure : UID public pour chaque incrustation')
    T.equal(heures[1] and heures[1].args[3], 91, 'heure : référence de la demande')
    T.equal(heures[1] and #heures[1].args, 3, 'heure : aucun compte ni jeton de visite')
    sb:advance(4999)
    depuis(sb, 1, 'gf_killcam:heure', 91)
    T.equal(#evenements(sb, 'gf_killcam:heure'), 1, 'heure : demande à 4999 ms refusée')
    sb:advance(1)
    depuis(sb, 1, 'gf_killcam:heure', 91)
    T.equal(#evenements(sb, 'gf_killcam:heure'), 2, 'heure : demande à 5000 ms acceptée')
end

do
    local sb = serveur()
    sb.env.Config.Video.Enabled = false
    depuis(sb, 1, 'gf_killcam:heure', 91)
    T.equal(#evenements(sb, 'gf_killcam:heure'), 0, 'heure : aucune réponse quand la vidéo est coupée')
end

-- ---------------------------------------------------------------- préférence de la victime
-- gf_killcam:preference(false) : la victime a coupé la killcam dans ses
-- Paramètres. Elle n'attend plus rien et ne reçoit plus rien ; le clip reste
-- demandé au tueur et gardé pour les admins.
local function annonces(sb, cible)
    local liste = {}
    for _, envoi in ipairs(evenements(sb, 'gf_killcam:pending')) do
        if envoi.cible == cible then liste[#liste + 1] = envoi end
    end
    return liste
end

do
    local sb = serveur()
    T.check(sb.events['gf_killcam:preference'] ~= nil and sb.events['gf_killcam:preference'][1] ~= nil,
        'handler présent : gf_killcam:preference')

    depuis(sb, 1, 'gf_killcam:preference', false)
    local t = tueEtDemande(sb)
    T.check(t ~= nil, 'killcam coupée : le clip est quand même demandé au tueur')
    T.equal(#annonces(sb, 1), 0, 'killcam coupée : aucun écran d\'attente annoncé')
    T.equal(sb.provided.RemainingMs(1), 0, 'killcam coupée : aucune attente de réapparition au kill')

    envoyerClip(sb, t, { donnees(16), donnees(16) })
    T.equal(#relais(sb, 1), 0, 'killcam coupée : aucun morceau relayé à la victime')
    T.equal(sb.provided.RemainingMs(1), 0, 'killcam coupée : aucune attente après le clip complet')
    depuis(sb, 4, 'gf_killcam:adminList')
    local liste = evenements(sb, 'gf_killcam:adminList')[1]
    T.equal(liste and #liste.args[1], 1, 'killcam coupée : le clip reste gardé pour les admins')

    -- Le choix d'un joueur ne touche pas les autres : 2 tué par 3 voit sa killcam.
    tuer(sb, 2, 3, 24, 'attack')
    T.equal(#annonces(sb, 2), 1, 'killcam coupée par 1 : l\'écran d\'attente de 2 reste annoncé')
    T.check(sb.provided.RemainingMs(2) > 0, 'killcam coupée par 1 : 2 attend son clip')

    -- Réactivée : tout revient.
    depuis(sb, 1, 'gf_killcam:preference', true)
    tueEtDemande(sb)
    T.equal(#annonces(sb, 1), 1, 'killcam réactivée : écran d\'attente annoncé')
    T.check(sb.provided.RemainingMs(1) > 0, 'killcam réactivée : la victime attend son clip')
end

-- Seul un booléen est accepté : toute autre valeur laisse la killcam active.
do
    local sb = serveur()
    for _, valeur in ipairs({ 'false', 0, {} }) do
        depuis(sb, 1, 'gf_killcam:preference', valeur)
    end
    depuis(sb, 1, 'gf_killcam:preference')
    tueEtDemande(sb)
    T.equal(#annonces(sb, 1), 1, 'préférence invalide : ignorée, killcam toujours active')
end

-- Une valeur invalide ne remet pas non plus une killcam coupée.
do
    local sb = serveur()
    depuis(sb, 1, 'gf_killcam:preference', false)
    for _, valeur in ipairs({ 'true', 1, {} }) do
        depuis(sb, 1, 'gf_killcam:preference', valeur)
    end
    depuis(sb, 1, 'gf_killcam:preference')
    tueEtDemande(sb)
    T.equal(#annonces(sb, 1), 0, 'préférence invalide : ignorée, killcam toujours coupée')
end

-- Le choix ne survit pas au départ : le joueur suivant sous le même identifiant
-- repart de la killcam active.
do
    local sb = serveur()
    depuis(sb, 1, 'gf_killcam:preference', false)
    playerDropped(sb, 1)
    sb.noms[1] = 'Nouvelle'
    tueEtDemande(sb)
    T.equal(#annonces(sb, 1), 1, 'préférence : effacée au départ du joueur')
end

for _, id in ipairs({1, 2}) do
    local sb = serveur()
    local t = tueEtDemande(sb)
    sb.visites[id] = 'nouvelle'
    envoyerClip(sb, t, { donnees(30) })
    T.equal(#relais(sb, 1), 0, 'clip limité aux deux visites initiales')
    T.equal(sb.provided.RemainingMs(1), 0, 'aucune attente issue d’une autre visite')
    if id == 1 then T.equal(#abandons(sb, 1), 0, 'ne pas prévenir le remplaçant') end
end

do
    local sb = serveur()
    local t = tueEtDemande(sb)
    envoyerClip(sb, t, { donnees(PARTIE), 'fin' })
    depuis(sb, 4, 'gf_killcam:adminWatch', t, 3)
    T.equal(#relais(sb, 4), 1, 'début du visionnage admin')
    sb.visites[4] = 'nouvelle'
    sb:advance(PAUSE_PARTIE + 500)
    T.equal(#relais(sb, 4), 1, 'aucune suite après reconnexion')
    sb.env.exports.gf_core.Peut = function() sb.visites[4] = 'autre' return true end
    depuis(sb, 4, 'gf_killcam:adminList')
    T.equal(#evenements(sb, 'gf_killcam:adminList'), 0, 'aucun résultat après reconnexion')
end

-- Le redémarrage du registre n'est pas un départ. Le joueur peut avoir
-- désactivé la lecture dans ses paramètres avant la coupure de la base.
do
    local sb = serveur()
    depuis(sb, 1, 'gf_killcam:preference', false)
    local compte = sb.env.exports.gf_db:Session(1)
    sb.visites[1] = 'registre-renouvele'
    sb:emit('gf_db:sessionRouverte', 1, compte, sb.visites[1])
    tueEtDemande(sb)
    T.equal(#annonces(sb, 1), 0, 'lecture toujours désactivée après redémarrage du registre')
    sb.visites[1] = 'connexion-suivante'
    sb:emit('gf_db:sessionRouverte', 1, compte, 'ancien')
    tueEtDemande(sb)
    T.equal(#annonces(sb, 1), 1, 'aucune reprise sur un signal périmé')
end

-- Ni la limitation, ni les préférences, ni la file d'envoi ne passent à
-- une nouvelle visite lorsque FiveM réutilise la même adresse de transport.
do
    local sb = serveur()
    depuis(sb, 1, 'gf_killcam:heure', 91)
    depuis(sb, 1, 'gf_killcam:preference', false)
    sb.visites[1] = 'autre-visite'
    depuis(sb, 1, 'gf_killcam:heure', 91)
    T.equal(#evenements(sb, 'gf_killcam:heure'), 2, 'nouvelle visite : demande immédiate')
    tueEtDemande(sb)
    T.equal(#annonces(sb, 1), 1, 'aucune préférence héritée après reconnexion')
    local session = sb.env.exports.gf_db.Session
    sb.env.exports.gf_db.Session = function() end
    depuis(sb, 2, 'gf_killcam:heure', 91)
    sb.env.exports.gf_db.Session = session
    T.equal(#evenements(sb, 'gf_killcam:heure'), 2, 'aucune réponse sans session Cfx')
end

do
    local sb = serveur()
    local t = tueEtDemande(sb)
    envoyerClip(sb, t, { donnees(PARTIE), 'fin' })
    depuis(sb, 4, 'gf_killcam:adminList')
    depuis(sb, 4, 'gf_killcam:adminWatch', t, 3)
    sb.visites[4] = 'visite-4-suivante'
    depuis(sb, 4, 'gf_killcam:adminList')
    depuis(sb, 4, 'gf_killcam:adminWatch', t, 4)
    T.equal(#evenements(sb, 'gf_killcam:adminList'), 2, 'pas de quota hérité de l’ancienne visite')
    T.equal(#relais(sb, 4), 2, 'nouvelle lecture immédiate possible')
    sb:advance(PAUSE_PARTIE + 500)
    local morceaux = relais(sb, 4)
    T.equal(#morceaux, 3, 'une seule suite après le renouvellement')
    T.equal(morceaux[3] and morceaux[3].args[7], 4, 'seul le nouvel envoi se poursuit')
end

-- ---------------------------------------------------------------- export et vie privée
do
    local sb = serveur()
    T.equal(sb.provided.RemainingMs(99), 0, 'export : joueur inconnu = 0')
end

T.equal(IDENTIFIANTS.lus, 0, 'vie privée : aucune licence ni IP lue par la ressource')


-- Réutilisation de la route avant le signal du moteur. L'ancien départ ne
-- doit pas clore le ticket de la nouvelle victime ni celui du nouveau tueur.
for _, id in ipairs({ 1, 2 }) do
    for _, premiere in ipairs({ false, true }) do
        local sb = serveur()
        if premiere then
            local base, session = sb.env.exports.gf_db, sb.env.exports.gf_db.Session
            function base:Session(route)
                local compte, jeton, uid = session(self, route)
                return compte, jeton, uid, route == id
            end
        else
            depuis(sb, id, 'gf_killcam:heure', 31)
        end
        sb.visites[id] = 'nouvelle'
        local ticket = tueEtDemande(sb)
        assert(ticket and sb.provided.RemainingMs(1) > 0)
        sb.sent = {}
        playerDropped(sb, id)
        sb:advance(1)
        T.check(sb.provided.RemainingMs(1) > 0, 'attente de la victime maintenue ' .. id)
        envoyerClip(sb, ticket, { donnees(30) })
        T.equal(#abandons(sb, 1), 0, 'aucune annulation tardive ' .. id)
        T.equal(#relais(sb, 1), 1, 'nouveau clip préservé ' .. id)
        T.check(sb.provided.RemainingMs(1) > 0, 'la lecture du premier clip reste ouverte')
        depuis(sb, 1, 'gf_killcam:viewing', ticket, false)
        T.equal(sb.provided.RemainingMs(1), 0, 'la victime ferme le premier clip')
        sb.sent = {}
        local suivant = tueEtDemande(sb)
        playerDropped(sb, id)
        sb.visites[id] = 'autre'
        sb:advance(1)
        T.equal(#abandons(sb, 1), id == 2 and 1 or 0, 'vrai départ du tueur ou de la victime ' .. id)
        envoyerClip(sb, suivant, { donnees(30) })
        T.equal(#relais(sb, 1), 0, 'aucune livraison à une nouvelle visite ' .. id)
        T.equal(sb.provided.RemainingMs(1), 0, 'fin de l’attente précédente ' .. id)
    end
end

do
    local sb = serveur()
    depuis(sb, 1, 'gf_killcam:heure', 31)
    sb.visites[1] = 'suite'
    depuis(sb, 1, 'gf_killcam:heure', 32)
    depuis(sb, 1, 'gf_killcam:preference', false)
    playerDropped(sb, 1)
    sb:advance(1)
    depuis(sb, 1, 'gf_killcam:heure', 33)
    tueEtDemande(sb)
    T.equal(#evenements(sb, 'gf_killcam:heure'), 2, 'délai préservé pour la nouvelle horloge')
    T.equal(#annonces(sb, 1), 0, 'préférence conservée malgré le départ de l’ancien occupant')
end

do
    local sb = serveur()
    local t = tueEtDemande(sb)
    envoyerClip(sb, t, { donnees(PARTIE), 'fin' })
    depuis(sb, 4, 'gf_killcam:heure', 40)
    sb.visites[4] = 'admin suivant'
    depuis(sb, 4, 'gf_killcam:adminWatch', t, 3)
    playerDropped(sb, 4)
    sb:advance(1)
    sb:advance(PAUSE_PARTIE + 500)
    T.equal(#relais(sb, 4), 2, 'la lecture du nouvel administrateur continue')
end

for _, signal in ipairs({'visite', 'réouverture'}) do
    local sb = serveur()
    local t = tueEtDemande(sb)
    local compte = sb.env.exports.gf_db:Session(2)
    sb.visites[2] = 'autre'
    if signal == 'visite' then depuis(sb, 2, 'gf_killcam:heure', 12)
    else sb:emit('gf_db:sessionRouverte', 2, compte, 'autre') end
    T.equal(sb.provided.RemainingMs(1), 0, 'la victime ne reste pas bloquée, ' .. signal)
    T.equal(#abandons(sb, 1), 1, 'le tueur précédent est parti, ' .. signal)
    envoyerClip(sb, t, { donnees(30) })
    T.equal(#abandons(sb, 1), 1, 'un seul abandon par ticket, ' .. signal)
    T.equal(#relais(sb, 1), 0, 'aucun transfert de l’ancienne vidéo')
end

T.finish('killcam serveur')
