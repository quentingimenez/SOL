-- =============================================================================
--  gf_killcam - serveur : annonce d'attente à la victime (gf_killcam:pending) et
--  visionnage (gf_killcam:viewing) qui repousse la fin de l'attente de
--  réapparition tant que la victime regarde la killcam.
--  Les vrais config.lua, parts.lua, store.lua et server.lua sont exécutés dans le
--  bac à sable tests/lua/lib/fivem.lua : aucune règle métier n'est recopiée ici.
--  Lancement (racine du dépôt) : lua5.4 tests/lua/killcam_visionnage_test.lua
-- =============================================================================

local RACINE = os.getenv('GF_ROOT') or '.'
package.path = RACINE .. '/tests/lua/lib/?.lua;' .. package.path

local F = require('fivem')
local T = require('assert')

local RESSOURCE = 'server-data/resources/[sol]/gf_killcam/'
local PREFIXE = '\x1a\x45\xdf\xa3'
-- Valeurs du contrat v2 : attente de réception du clip (WaitMs, 12 s), fenêtre de
-- visionnage, plafond depuis le premier message, délai laissé au démarrage de la lecture.
local ATTENTE_MS = 12000
local FENETRE_MS = 2500
local PLAFOND_MS = 30000
local DEMARRAGE_MS = 5000
local NOMS = { [1] = 'Victime', [2] = 'Tueur', [3] = 'Temoin' }

-- Bac à sable serveur : joueurs 1 à 3 connectés, aucun administrateur.
local function serveur()
    local noms = {}
    for id, nom in pairs(NOMS) do noms[id] = nom end
    local sb = F.sandbox({
        resource = 'gf_killcam',
        globals = {
            os = { time = function() return 1700000000 end },
            GetPlayerName = function(id) return noms[id] end,
            GetResourceState = function() return 'started' end,
            -- Convar absente : la valeur par défaut, comme FXServer sans server.cfg.
            GetConvar = function(_, defaut) return defaut end,
        },
        exports = {
            gf_db = dofile('tests/lua/lib/visites.lua')(),
            gf_core = { IsAdmin = function() return false end },
        },
    })
    sb:load(RESSOURCE .. 'config.lua')
    sb:load(RESSOURCE .. 'config_serveur.lua')
    sb:load(RESSOURCE .. 'parts.lua')
    sb:load(RESSOURCE .. 'debit.lua')
    sb:load(RESSOURCE .. 'store.lua')
    sb:load('server-data/resources/[sol]/gf_db/visites.lua')
    sb:load(RESSOURCE .. 'server.lua')
    sb.noms = noms
    return sb
end

-- Envois sous ce nom, dans l'ordre d'émission.
local function evenements(sb, nom)
    local trouves = {}
    for _, envoi in ipairs(sb.sent) do
        if envoi.nom == nom then trouves[#trouves + 1] = envoi end
    end
    return trouves
end

-- Lance un handler serveur comme si `src` en était la source.
local function depuis(sb, src, nom, ...)
    sb.env.source = src
    local handlers = sb.events[nom]
    assert(handlers and handlers[1], 'handler absent : ' .. nom)
    handlers[1](...)
end

-- Le tueur `tueur` tue la victime `victime` : le serveur ouvre le ticket.
local function tuer(sb, victime, tueur)
    depuis(sb, tueur, 'gf:playerKilled', victime, tueur, 24, 'attack')
end

-- Ticket de la dernière demande de clip envoyée au tueur.
local function ticketDe(sb)
    local demandes = evenements(sb, 'gf_killcam:clipRequest')
    local derniere = demandes[#demandes]
    return derniere and derniere.args[1]
end

-- La victime 1 meurt par le tueur 2 : renvoie le ticket demandé au tueur.
local function tueEtDemande(sb)
    tuer(sb, 1, 2)
    return ticketDe(sb)
end

-- Clip complet d'un seul morceau de 4 caractères : le dernier morceau a un
-- transfert de 1 ms, donc la fin de l'attente est calculée à partir de là.
local function clipRecu(sb)
    local ticket = tueEtDemande(sb)
    depuis(sb, 2, 'gf_killcam:clipPart', ticket, 1, 1, PREFIXE)
    return ticket
end

-- Message de visionnage envoyé par `src` pour ce ticket.
local function viewing(sb, src, ticket, ouvert)
    depuis(sb, src, 'gf_killcam:viewing', ticket, ouvert)
end

local function restant(sb, victime)
    return sb.provided.RemainingMs(victime)
end

-- Un scénario : une erreur est signalée sans interrompre les autres.
local function scenario(nom, fn)
    local ok, erreur = pcall(fn)
    if not ok then T.check(false, nom .. ' : erreur ' .. tostring(erreur)) end
end

-- ---------------------------------------------------------------- annonce d'attente
scenario('annonce : envoyée à la victime, juste après la demande de clip', function()
    local sb = serveur()
    local ticket = tueEtDemande(sb)
    local annonces = evenements(sb, 'gf_killcam:pending')
    T.equal(#annonces, 1, 'annonce : une seule annonce à la victime au kill')
    T.equal(annonces[1] and annonces[1].cible, 1, 'annonce : adressée à la victime')
    T.equal(annonces[1] and annonces[1].args[1], ticket, 'annonce : ticket transmis')
    T.equal(annonces[1] and annonces[1].args[2], 'Tueur', 'annonce : nom du tueur transmis')
    local position = {}
    for index, envoi in ipairs(sb.sent) do
        position[envoi.nom] = position[envoi.nom] or index
    end
    T.check(position['gf_killcam:clipRequest'] ~= nil and position['gf_killcam:pending'] ~= nil
        and position['gf_killcam:clipRequest'] < position['gf_killcam:pending'],
        'annonce : envoyée après la demande de clip au tueur')
end)

scenario('annonce : absente sans killcam pour ce kill', function()
    local sb = serveur()
    sb.noms[1] = nil
    tuer(sb, 1, 2)
    T.equal(#evenements(sb, 'gf_killcam:pending'), 0, 'annonce : victime partie, aucune annonce')

    sb = serveur()
    sb.noms[2] = nil
    tuer(sb, 1, 2)
    T.equal(#evenements(sb, 'gf_killcam:pending'), 0, 'annonce : tueur absent, aucune annonce')

    sb = serveur()
    tuer(sb, 1, 1)
    T.equal(#evenements(sb, 'gf_killcam:pending'), 0, 'annonce : suicide, aucune annonce')

    sb = serveur()
    depuis(sb, 2, 'gf:playerKilled', 1, 2, 24, 'lobby')
    T.equal(#evenements(sb, 'gf_killcam:pending'), 0, 'annonce : mode hors killcam, aucune annonce')
end)

-- ---------------------------------------------------------------- avant la fin du clip
scenario('visionnage : sans effet tant que le clip n est pas reçu', function()
    local sb = serveur()
    local ticket = tueEtDemande(sb)
    viewing(sb, 1, ticket, true)
    T.equal(restant(sb, 1), ATTENTE_MS, 'visionnage : clip pas encore reçu, attente inchangée')
end)

-- ---------------------------------------------------------------- fin du clip
scenario('clip complet : transfert du dernier morceau puis 5 s pour démarrer la lecture', function()
    local sb = serveur()
    clipRecu(sb)
    T.equal(restant(sb, 1), 1 + DEMARRAGE_MS, 'clip complet : 1 ms de transfert et 5 s')
end)

-- ---------------------------------------------------------------- ouverture et renouvellement
scenario('visionnage : true ouvre une fenêtre de 2,5 s', function()
    local sb = serveur()
    local ticket = clipRecu(sb)
    sb:advance(1000)
    viewing(sb, 1, ticket, true)
    T.equal(restant(sb, 1), FENETRE_MS, 'visionnage : fenêtre de 2,5 s au premier message')
    sb:advance(FENETRE_MS - 1)
    T.equal(restant(sb, 1), 1, 'visionnage : une milliseconde avant la fin de la fenêtre')
    sb:advance(1)
    T.equal(restant(sb, 1), 0, 'visionnage : fenêtre écoulée, victime libre')
end)

scenario('visionnage : fenêtre renouvelée à chaque message', function()
    local sb = serveur()
    local ticket = clipRecu(sb)
    for _ = 1, 10 do
        sb:advance(1000)
        viewing(sb, 1, ticket, true)
        T.equal(restant(sb, 1), FENETRE_MS, 'visionnage : fenêtre renouvelée à chaque message')
    end
end)

scenario('visionnage : plafond de 30 s depuis le premier message', function()
    local sb = serveur()
    local ticket = clipRecu(sb)
    sb:advance(1000)
    viewing(sb, 1, ticket, true)
    sb:advance(PLAFOND_MS - 500)
    viewing(sb, 1, ticket, true)
    T.equal(restant(sb, 1), 500, 'plafond : fin fixée à 30 s après le premier message')
    sb:advance(500)
    T.equal(restant(sb, 1), 0, 'plafond : victime libre à 30 s, même si elle regarde encore')
end)

-- ---------------------------------------------------------------- rate-limit
scenario('visionnage : un message par 400 ms, les autres sans effet', function()
    local sb = serveur()
    local ticket = clipRecu(sb)
    sb:advance(1000)
    viewing(sb, 1, ticket, true)
    sb:advance(399)
    viewing(sb, 1, ticket, true)
    T.equal(restant(sb, 1), FENETRE_MS - 399, 'rate-limit : message à 399 ms sans effet sur l échéance')
    sb:advance(1)
    viewing(sb, 1, ticket, true)
    T.equal(restant(sb, 1), FENETRE_MS, 'rate-limit : message à 400 ms accepté')
end)

-- ---------------------------------------------------------------- fermeture
scenario('visionnage : false lève l attente tout de suite', function()
    local sb = serveur()
    local ticket = clipRecu(sb)
    sb:advance(1000)
    viewing(sb, 1, ticket, true)
    sb:advance(100)
    viewing(sb, 1, ticket, false)
    T.equal(restant(sb, 1), 0, 'fermeture : victime libre tout de suite')
    sb:advance(100)
    viewing(sb, 1, ticket, true)
    T.equal(restant(sb, 1), 0, 'fermeture : un message après la fermeture est ignoré')
end)

scenario('visionnage : false non soumis au rate-limit', function()
    local sb = serveur()
    local ticket = clipRecu(sb)
    sb:advance(1000)
    viewing(sb, 1, ticket, true)
    viewing(sb, 1, ticket, false)
    T.equal(restant(sb, 1), 0, 'fermeture : un false dans les 400 ms est accepté')
end)

-- ---------------------------------------------------------------- validation
scenario('visionnage : identifiant d un autre clip ignoré', function()
    local sb = serveur()
    clipRecu(sb)
    viewing(sb, 1, 'k999-abc', true)
    T.equal(restant(sb, 1), DEMARRAGE_MS + 1, 'validation : identifiant inconnu sans effet')
end)

scenario('visionnage : identifiant mal formé ignoré', function()
    local sb = serveur()
    local ticket = clipRecu(sb)
    for _, mauvais in ipairs({ 42, 'a b', string.rep('k', 49), '' }) do
        viewing(sb, 1, mauvais, true)
    end
    T.equal(restant(sb, 1), DEMARRAGE_MS + 1, 'validation : identifiant mal formé sans effet')
    viewing(sb, 1, ticket, true)
    T.equal(restant(sb, 1), FENETRE_MS, 'validation : le bon identifiant reste accepté')
end)

scenario('visionnage : ouvert doit être un booléen', function()
    local sb = serveur()
    local ticket = clipRecu(sb)
    viewing(sb, 1, ticket, 1)
    viewing(sb, 1, ticket, 'true')
    viewing(sb, 1, ticket, nil)
    T.equal(restant(sb, 1), DEMARRAGE_MS + 1, 'validation : ouvert non booléen ignoré')
end)

scenario('visionnage : seule la victime prolonge son attente', function()
    local sb = serveur()
    local ticket = clipRecu(sb)
    sb:advance(1000)
    viewing(sb, 2, ticket, true)
    T.equal(restant(sb, 1), DEMARRAGE_MS + 1 - 1000, 'validation : le tueur ne prolonge pas l attente de la victime')
    T.equal(restant(sb, 2), 0, 'validation : le tueur n a pas d attente')
    viewing(sb, 3, ticket, true)
    T.equal(restant(sb, 3), 0, 'validation : un témoin n a pas d attente')
end)

-- Deux éliminations rapprochées ne doivent pas se voler le temps de lecture.
scenario('abandon ou arrivée du ticket précédent pendant la nouvelle attente', function()
    for _, action in ipairs({ 'echec', 'fin', 'expiration' }) do
        local sb = serveur()
        local a = tueEtDemande(sb)
        sb:advance(1000)
        local b = tueEtDemande(sb)
        if action == 'fin' then
            depuis(sb, 2, 'gf_killcam:clipPart', a, 1, 1, PREFIXE)
        elseif action == 'echec' then
            depuis(sb, 2, 'gf_killcam:clipFailed', a)
        else
            sb:advance(11000)
        end
        T.equal(restant(sb, 1), action == 'expiration' and 1000 or 12000, 'ticket B protégé, ' .. action)
        depuis(sb, 2, 'gf_killcam:clipPart', b, 1, 1, PREFIXE)
        T.equal(restant(sb, 1), DEMARRAGE_MS + 1, 'seul B donne le départ')
    end
end)

scenario('un ticket plus ancien qui finit en dernier laisse la nouvelle vue intacte', function()
    local sb = serveur()
    local a = tueEtDemande(sb)
    local b = clipRecu(sb)
    depuis(sb, 2, 'gf_killcam:clipPart', a, 1, 1, PREFIXE)
    viewing(sb, 1, b, true)
    T.equal(restant(sb, 1), FENETRE_MS, 'la victime regarde B')
end)

scenario('une fermeture tardive de la vue précédente ne supprime pas la nouvelle attente', function()
    local sb = serveur()
    local a = clipRecu(sb)
    tueEtDemande(sb)
    viewing(sb, 1, a, false)
    T.equal(restant(sb, 1), 12000, 'attente B toujours présente')
end)

-- ---------------------------------------------------------------- autres tickets et départs
scenario('visionnage : l abandon d un autre ticket ne le touche pas', function()
    local sb = serveur()
    local ticketA = clipRecu(sb)
    local ticketB = tueEtDemande(sb)
    depuis(sb, 2, 'gf_killcam:clipFailed', ticketB)
    T.equal(#evenements(sb, 'gf_killcam:videoAbort'), 1, 'abandon : la victime est prévenue du ticket B')
    sb:advance(1000)
    viewing(sb, 1, ticketA, true)
    T.equal(restant(sb, 1), FENETRE_MS, 'abandon : le visionnage du clip A reste ouvert')
end)

scenario('départ : un joueur qui reprend l identifiant ne reprend pas le visionnage', function()
    local sb = serveur()
    local ticket = clipRecu(sb)
    depuis(sb, 1, 'playerDropped')
    sb.noms[1] = 'Nouvelle'
    viewing(sb, 1, ticket, true)
    T.equal(restant(sb, 1), 0, 'départ : visionnage oublié à la déconnexion')
end)

-- ---------------------------------------------------------------- déclarations
scenario('déclarations : handler viewing et plafond de 30 s', function()
    local sb = serveur()
    T.check(sb.events['gf_killcam:viewing'] ~= nil and sb.events['gf_killcam:viewing'][1] ~= nil,
        'déclarations : gf_killcam:viewing écouté')
    T.equal(sb.env.Config.Video.MaxWatchMs, PLAFOND_MS, 'déclarations : visionnage plafonné à 30 s')
end)

T.finish('killcam visionnage')
