-- =============================================================================
--  gf_killcam - capture client (capture.lua) : init et horloge, relais du HUD,
--  boucle de capture, demande de clip et envoi par morceaux, lecture victime et
--  admin, liste admin, commande /killcams, fermeture et arrêt de la ressource.
--  Les vrais fichiers config.lua, parts.lua et capture.lua sont exécutés dans le
--  bac à sable tests/lua/lib/fivem.lua : aucune règle n'est recopiée ici.
--  Lancement (racine du dépôt) : lua5.4 tests/lua/killcam_video_test.lua
-- =============================================================================

local RACINE = os.getenv('GF_ROOT') or '.'
package.path = RACINE .. '/tests/lua/lib/?.lua;' .. package.path

local F = require('fivem')
local T = require('assert')

local RESSOURCE = 'server-data/resources/[sol]/gf_killcam/'
local PARTIE = 131072
-- Débit annoncé par le serveur pour une limite de 600 fragments/s (server.cfg) : 682333 o/s.
local DEBIT = 682333
-- Un morceau de PARTIE octets attend ceil(131072 * 1000 / débit) + 50 ms.
local PAUSE = math.ceil(PARTIE * 1000 / DEBIT) + 50
-- Débit de repli, sans débit valable annoncé (limite 150 par défaut) : 170583 o/s.
local REPLI = 170583
local PAUSE_REPLI = math.ceil(PARTIE * 1000 / REPLI) + 50
local ATTENTE_MS = 12000
local MAX_VISIONNAGE_MS = 30000
local EPOCH = 1700000000000

-- Client de test : ped 10 vivant, mode attack, joueur 1 (Tueur), serveur 2.
local function client()
    local ctx = { ped = 10, mort = false, nom = 'Tueur' }
    local etat = { gf_mode = 'attack' }
    local calques = { push = {}, pop = {} }
    local commandes = {}
    local sb
    sb = F.sandbox({
        resource = 'gf_killcam', source = 65535,
        globals = {
            LocalPlayer = { state = etat },
            PlayerId = function() return 1 end,
            PlayerPedId = function() return ctx.ped end,
            IsEntityDead = function() return ctx.mort end,
            GetPlayerName = function() return ctx.nom end,
            GetPlayerServerId = function() return 2 end,
            RegisterCommand = function(nom, fn) commandes[nom] = fn end,
            -- Envoi latent serveur : le débit vient en premier argument.
            TriggerLatentServerEvent = function(nom, bps, ...)
                sb.sent[#sb.sent + 1] = { nom = nom, cible = nil, args = { bps, ... } }
            end,
        },
        exports = {
            gf_ui = {
                GetHudState = function() return { ecran = 'jeu' } end,
                PushLayer = function(_, nom) calques.push[#calques.push + 1] = nom end,
                PopLayer = function(_, nom) calques.pop[#calques.pop + 1] = nom end,
            },
        },
    })
    sb:load(RESSOURCE .. 'config.lua')
    sb:load(RESSOURCE .. 'parts.lua')
    sb:load(RESSOURCE .. 'debit.lua')
    sb:load(RESSOURCE .. 'enregistrement.lua')
    sb:load(RESSOURCE .. 'capture.lua')
    sb.ctx, sb.etat, sb.calques, sb.commandes = ctx, etat, calques, commandes
    return sb
end

-- Seuls les réglages nécessaires à la capture partent au joueur.
do
    local config = client().env.Config.Video
    for _, cle in ipairs({ 'ForwardBps', 'KeepMs', 'MaxClips', 'MaxStoreBytes' }) do
        T.equal(config[cle], nil, 'paramètre de relais ou de stockage privé : ' .. cle)
    end
end

-- Messages envoyés à la page NUI, filtrés par action.
local function messages(sb, action)
    local liste = {}
    for _, message in ipairs(sb.nuiMessages) do
        if message.action == action then liste[#liste + 1] = message end
    end
    return liste
end

local function jeton(sb, action)
    local historique = messages(sb, action)
    return historique[#historique].session
end

-- Envois (serveur ou latents) portant ce nom.
local function envois(sb, nom)
    local liste = {}
    for _, envoi in ipairs(sb.sent) do
        if envoi.nom == nom then liste[#liste + 1] = envoi end
    end
    return liste
end

-- Morceaux envoyés au serveur pour un ticket donné (args : débit, ticket, index, total, données).
local function morceauxDe(sb, ticket)
    local liste = {}
    for _, envoi in ipairs(envois(sb, 'gf_killcam:clipPart')) do
        if envoi.args[2] == ticket then liste[#liste + 1] = envoi end
    end
    return liste
end

-- Un passage de la boucle de capture : Wait arrête le passage à cet endroit.
local function passage(sb)
    sb:runThread(1)
end

-- Erreur levée par un scénario : signalée, sans interrompre les autres.
local function scenario(nom, fn)
    local ok, erreur = pcall(fn)
    if not ok then T.check(false, nom .. ' : erreur ' .. tostring(erreur)) end
end

local function metaVictime(admin)
    return {
        durationMs = 8000, killerName = 'Tueur', killerId = 2,
        victimName = 'Victime', victimId = 1, weapon = 24, mode = 'attack',
        killedAt = EPOCH, admin = admin,
    }
end

-- Réception complète d'un clip de victime : deux morceaux, meta sur le premier.
local function recevoirClipVictime(sb, id)
    sb:emit('gf_killcam:pending', id, 'Tueur')
    sb:emit('gf_killcam:videoPart', id, 1, 2, '\x1a\x45\xdf\xa3AAAA', metaVictime(false))
    sb:emit('gf_killcam:videoPart', id, 2, 2, 'BBBB')
end

-- ---------------------------------------------------------------- init
scenario('init', function()
    local sb = client()
    local inits = messages(sb, 'init')
    T.equal(#inits, 1, 'init : envoyé au chargement')
    local c = inits[1] and inits[1].config or {}
    T.equal(c.width, 1280, 'init : largeur 1280')
    T.equal(c.height, 720, 'init : hauteur 720')
    T.equal(c.fps, 30, 'init : 30 images par seconde')
    T.equal(c.bitrate, 2000000, 'init : débit 2000000 bit/s')
    T.equal(c.ringMs, 30000, 'init : anneau de 30 s')
    T.equal(c.maxClipBytes, 36 * PARTIE, 'init : plafond utile de 4,5 Mio de WebM')
    local reponse = sb:nuiCall('killcamReady', {})
    T.equal(reponse and reponse.ok, true, 'init : killcamReady répond ok')
    T.equal(#messages(sb, 'init'), 2, 'init : renvoyé à la page quand elle se recharge')
end)

-- ---------------------------------------------------------------- horloge
scenario('horloge', function()
    local sb = client()
    sb.now = 100
    passage(sb)
    T.equal(#envois(sb, 'gf_killcam:heure'), 1, 'horloge : demande au démarrage de la capture')
    local premiere = envois(sb, 'gf_killcam:heure')[1].args[1]
    T.check(type(premiere) == 'number' and premiere > 0, 'référence de la première demande')
    local initial = messages(sb, 'identite')[1]
    T.check(initial and initial.id == nil and initial.nom == 'Tueur', 'pas de numéro de transport ni de valeur par défaut')
    sb.now = 140
    sb.env.source = 4
    sb.events['gf_killcam:heure'][1](EPOCH, 4, premiere)
    T.equal(#messages(sb, 'horloge'), 0, 'réponse locale ignorée')
    for _, invalide in ipairs({-2, 0, 1.25, 4294967296, 'fivem:200', '2', math.huge}) do
        sb:emit('gf_killcam:heure', EPOCH, invalide, premiere)
    end
    T.equal(#messages(sb, 'identite'), 1, 'pas de compte privé ni d’identifiant invalide dans la vidéo')
    sb:emit('gf_killcam:heure', EPOCH + 100, 70002, premiere)
    local confirme = messages(sb, 'identite')[2]
    T.check(confirme and confirme.id == 70002 and confirme.nom == 'Tueur', 'incrustation avec UID public du serveur')
    local horloges = messages(sb, 'horloge')
    T.equal(#horloges, 1, 'horloge : réponse transmise à la page')
    T.equal(horloges[1] and horloges[1].epochMs, EPOCH + 120, 'horloge : moitié de l aller-retour (40 ms) ajoutée')
    sb:emit('gf_killcam:heure', EPOCH + 100, 99999, premiere)
    T.equal(#messages(sb, 'identite'), 2, 'ancienne réponse sans effet sur l’identité')
    T.equal(#messages(sb, 'horloge'), 1, 'horloge : réponse sans demande en attente ignorée')

    sb.now = 100 + 60000
    passage(sb)
    T.equal(#envois(sb, 'gf_killcam:heure'), 2, 'horloge : nouvelle demande après ClockMs')
    local seconde = envois(sb, 'gf_killcam:heure')[2].args[1]
    T.check(type(seconde) == 'number' and seconde ~= premiere, 'références distinctes')
    sb:emit('gf_killcam:heure', EPOCH + 120, 99999, premiere)
    T.equal(#messages(sb, 'identite'), 2, 'réponse précédente pendant la nouvelle demande')
    sb:emit('gf_killcam:heure', 0 / 0, 70002, seconde)
    sb:emit('gf_killcam:heure', -5, 70002, seconde)
    sb:emit('gf_killcam:heure', math.huge, 70002, seconde)
    T.equal(#messages(sb, 'horloge'), 1, 'horloge : valeurs non finies ou négatives ignorées')
    sb.now = 60140
    sb:emit('gf_killcam:heure', EPOCH + 60000, 70002, seconde)
    T.equal(#messages(sb, 'horloge'), 2, 'horloge : une valeur valide après des invalides est acceptée')
end)

-- ---------------------------------------------------------------- relais du HUD
scenario('relais HUD', function()
    local sb = client()
    sb:emit('gf_ui:hudMessage', { texte = 'Frag' })
    local huds = messages(sb, 'hud')
    T.equal(#huds, 1, 'relais HUD : message de gf_ui relayé à la page')
    T.equal(huds[1] and huds[1].message and huds[1].message.texte, 'Frag', 'relais HUD : contenu inchangé')
    sb:emit('gf_ui:hudMessage', 'texte brut')
    T.equal(#messages(sb, 'hud'), 1, 'relais HUD : message qui n est pas une table ignoré')
    sb.env.Config.Video.Enabled = false
    sb:emit('gf_ui:hudMessage', { texte = 'Mort' })
    T.equal(#messages(sb, 'hud'), 1, 'relais HUD : vidéo coupée, rien relayé')
end)

-- ---------------------------------------------------------------- capture
scenario('démarrage, arrêt et changement de mode', function()
    local sb = client()
    sb.now = 0
    passage(sb)
    T.equal(#messages(sb, 'start'), 1, 'capture : start au premier passage en jeu')
    T.equal(#messages(sb, 'identite'), 1, 'capture : identité envoyée avant le start')
    T.equal(#messages(sb, 'hudEtat'), 1, 'capture : état du HUD envoyé avant le start')
    sb.now = 500
    passage(sb)
    T.equal(#messages(sb, 'start'), 1, 'capture : pas de nouveau start sans changement')
    sb.ctx.mort = true
    sb.now = 1000
    passage(sb)
    T.equal(#messages(sb, 'stop'), 1, 'capture : stop à la mort')
    sb.ctx.mort = false
    sb.now = 1500
    passage(sb)
    T.equal(#messages(sb, 'start'), 2, 'capture : start à la réapparition')
    sb.etat.gf_mode = 'redzone'
    sb.now = 2000
    passage(sb)
    T.equal(#messages(sb, 'stop'), 2, 'capture : changement de mode vide l anneau')
    T.equal(#messages(sb, 'start'), 3, 'capture : nouveau start dans le nouveau mode')
end)

scenario('conditions de capture', function()
    local cas = {
        { 'ressource coupée', function(sb) sb.env.Config.Enabled = false end },
        { 'vidéo coupée', function(sb) sb.env.Config.Video.Enabled = false end },
        { 'mode non reconnu', function(sb) sb.etat.gf_mode = 'lobby' end },
        { 'ped absent', function(sb) sb.ctx.ped = 0 end },
    }
    for _, cond in ipairs(cas) do
        local sb = client()
        cond[2](sb)
        passage(sb)
        T.equal(#messages(sb, 'start'), 0, 'conditions : pas de capture si ' .. cond[1])
    end
end)

-- ---------------------------------------------------------------- demande de clip
scenario('clip demandé', function()
    local sb = client()
    sb:emit('gf_killcam:clipRequest', 'k1-abc', 8000)
    local demandes = messages(sb, 'clip')
    T.equal(#demandes, 1, 'clip : demande transmise à la page')
    T.equal(demandes[1] and demandes[1].ticket, 'k1-abc', 'clip : ticket transmis')
    T.equal(demandes[1] and demandes[1].durationMs, 8000, 'clip : durée transmise')
    sb:emit('gf_killcam:clipRequest', 'a b', 8000)
    sb:emit('gf_killcam:clipRequest', string.rep('k', 49), 8000)
    sb:emit('gf_killcam:clipRequest', 42, 8000)
    T.equal(#messages(sb, 'clip'), 1, 'clip : ticket mal formé ignoré')
end)

local function envoyer(sb, ticket, data, origine, methode)
    return sb:nuiCall('killcamUpload', {
        resource = origine or 'gf_killcam', method = methode or 'POST',
        path = '?ticket=' .. ticket, body = data,
    })
end

local function lire(sb, numero, origine)
    return sb:nuiCall('killcamVideo', {
        resource = origine or 'gf_killcam', method = 'POST', path = '?session=' .. tostring(numero),
    })
end

-- ---------------------------------------------------------------- envoi par morceaux
scenario('envoi par morceaux', function()
    local sb = client()
    sb:emit('gf_killcam:clipRequest', 'k1-abc', 8000, DEBIT)
    -- PARTIE + 10 octets : deux morceaux, le second de 10 octets.
    local segment = '\x1a\x45\xdf\xa3' .. string.rep('A', PARTIE - 4) .. string.rep('B', 10)
    local reponse = envoyer(sb, 'k1-abc', segment)
    T.equal(reponse and reponse.status, 200, 'envoi : la page reçoit ok aussitôt')
    local premiers = envois(sb, 'gf_killcam:clipPart')
    T.equal(#premiers, 1, 'envoi : premier morceau parti aussitôt')
    T.equal(premiers[1] and premiers[1].args[1], DEBIT, 'envoi : débit annoncé par le serveur')
    T.equal(premiers[1] and premiers[1].args[2], 'k1-abc', 'envoi : ticket transmis')
    T.equal(premiers[1] and premiers[1].args[3], 1, 'envoi : index 1')
    T.equal(premiers[1] and premiers[1].args[4], 2, 'envoi : total de 2 morceaux')
    T.equal(premiers[1] and #premiers[1].args[5], PARTIE, 'envoi : premier morceau de 131072 octets')
    sb:advance(PAUSE - 1)
    T.equal(#envois(sb, 'gf_killcam:clipPart'), 1, 'envoi : le suivant attend le transfert du premier')
    sb:advance(1)
    local tous = envois(sb, 'gf_killcam:clipPart')
    T.equal(#tous, 2, 'envoi : suivant après ceil(taille / débit) + 50 ms')
    T.equal(tous[2] and tous[2].args[3], 2, 'envoi : index 2')
    T.equal(tous[2] and tous[2].args[5], string.rep('B', 10), 'envoi : dernier morceau')
    T.equal(#envois(sb, 'gf_killcam:clipFailed'), 0, 'envoi : aucun échec annoncé')
    envoyer(sb, 'k1-abc', segment)
    sb:advance(ATTENTE_MS)
    T.equal(#envois(sb, 'gf_killcam:clipPart'), 2, 'envoi : ticket consommé, rien de plus envoyé')
end)

scenario('échec annoncé par la page', function()
    local sb = client()
    sb:emit('gf_killcam:clipRequest', 'k2-abc', 8000)
    sb:nuiCall('killcamClip', { ticket = 'k2-abc', ok = false, reason = 'encodeur' })
    local echecs = envois(sb, 'gf_killcam:clipFailed')
    T.equal(#echecs, 1, 'échec : clipFailed envoyé au serveur')
    T.equal(echecs[1] and echecs[1].args[1], 'k2-abc', 'échec : ticket transmis')
    T.equal(#envois(sb, 'gf_killcam:clipPart'), 0, 'échec : aucun morceau envoyé')
end)

scenario('clip trop gros', function()
    local sb = client()
    sb.env.Config.Video.MaxParts = 1
    sb:emit('gf_killcam:clipRequest', 'k3-abc', 8000)
    envoyer(sb, 'k3-abc', '\x1a\x45\xdf\xa3' .. string.rep('A', PARTIE))
    T.equal(#envois(sb, 'gf_killcam:clipFailed'), 1, 'trop gros : deux morceaux pour MaxParts 1, clipFailed')
    T.equal(#envois(sb, 'gf_killcam:clipPart'), 0, 'trop gros : aucun morceau envoyé')
end)

scenario('réponse tardive', function()
    local sb = client()
    sb:emit('gf_killcam:clipRequest', 'k4-abc', 8000)
    sb:advance(ATTENTE_MS + 1)
    T.equal(envoyer(sb, 'k4-abc', '\x1a\x45\xdf\xa3AAAA').status, 404, 'refus après expiration')
    T.equal(#envois(sb, 'gf_killcam:clipPart'), 0, 'tardif : aucun morceau envoyé après WaitMs')
    T.equal(#envois(sb, 'gf_killcam:clipFailed'), 0, 'tardif : rien envoyé, le serveur abandonne de lui-même')
end)

-- ---------------------------------------------------------------- file d envoi
-- Les clips partent un par un, dans l'ordre des demandes : le second ne démarre
-- qu'après la pause du dernier morceau du premier.
scenario('file d envoi : un clip à la fois', function()
    local sb = client()
    sb:emit('gf_killcam:clipRequest', 'k11-abc', 8000, DEBIT)
    sb:emit('gf_killcam:clipRequest', 'k12-abc', 8000, DEBIT)
    -- Deux morceaux par clip : PARTIE octets, puis 10 (PAUSE puis 51 ms).
    local segment = '\x1a\x45\xdf\xa3' .. string.rep('A', PARTIE - 4) .. string.rep('B', 10)
    envoyer(sb, 'k11-abc', segment)
    envoyer(sb, 'k12-abc', segment)
    local envoyes = envois(sb, 'gf_killcam:clipPart')
    T.equal(#envoyes, 1, 'file : le second clip ne part pas en parallèle du premier')
    T.equal(envoyes[1] and envoyes[1].args[2], 'k11-abc', 'file : le premier clip part en premier')
    sb:advance(PAUSE)
    T.equal(#envois(sb, 'gf_killcam:clipPart'), 2, 'file : deuxième morceau du premier clip à PAUSE')
    sb:advance(50)
    T.equal(#envois(sb, 'gf_killcam:clipPart'), 2, 'file : le second clip attend la pause du dernier morceau du premier')
    sb:advance(1)
    envoyes = envois(sb, 'gf_killcam:clipPart')
    T.equal(#envoyes, 3, 'file : premier morceau du second clip à la fin de la pause du premier')
    T.equal(envoyes[3] and envoyes[3].args[2], 'k12-abc', 'file : le second clip part après le premier')
    T.equal(envoyes[3] and envoyes[3].args[3], 1, 'file : morceau 1 du second clip')
    sb:advance(PAUSE)
    T.equal(#morceauxDe(sb, 'k12-abc'), 2, 'file : deuxième morceau du second clip')
    T.equal(#envois(sb, 'gf_killcam:clipFailed'), 0, 'file : aucun échec annoncé')
end)

-- Un clip qui ne peut plus partir entier avant son échéance (WaitMs depuis la demande)
-- est abandonné par clipFailed, sans morceau envoyé ; le clip suivant de la file part
-- quand même. Huit morceaux pleins (243 ms chacun) occupent 1944 ms. Le clip k22, de 36
-- morceaux pleins (8748 ms), finirait à 10692 ms, après WaitMs réduit à 10000 ms : il est
-- abandonné dès la réception. Le clip k23 (un morceau, 51 ms) tient encore et part à 1944 ms.
scenario('file d envoi : clip trop tardif abandonné, le suivant part', function()
    local sb = client()
    sb.env.Config.Video.WaitMs = 10000
    sb:emit('gf_killcam:clipRequest', 'k21-abc', 8000, DEBIT)
    sb:emit('gf_killcam:clipRequest', 'k22-abc', 8000, DEBIT)
    sb:emit('gf_killcam:clipRequest', 'k23-abc', 8000, DEBIT)
    local huit = '\x1a\x45\xdf\xa3' .. string.rep('A', 8 * PARTIE - 4)
    local trenteSix = '\x1a\x45\xdf\xa3' .. string.rep('A', 36 * PARTIE - 4)
    envoyer(sb, 'k21-abc', huit)
    envoyer(sb, 'k22-abc', trenteSix)
    envoyer(sb, 'k23-abc', '\x1a\x45\xdf\xa3AAAA')
    T.equal(#envois(sb, 'gf_killcam:clipFailed'), 1, 'la place nécessaire est connue avant de garder le clip')
    -- Sept pauses : les huit morceaux du premier clip sont partis (1701 ms).
    for _ = 1, 7 do sb:advance(PAUSE) end
    T.equal(#morceauxDe(sb, 'k21-abc'), 8, 'file : huit morceaux du premier clip partis')
    -- Pause du dernier morceau : le clip suivant n est examiné qu à 1944 ms.
    sb:advance(PAUSE - 1)
    T.equal(#envois(sb, 'gf_killcam:clipFailed'), 1, 'file : refus précoce avant la fin du premier clip')
    T.equal(#morceauxDe(sb, 'k23-abc'), 0, 'file : le clip suivant n a pas encore démarré (1943 ms)')
    sb:advance(1)
    local echecs = envois(sb, 'gf_killcam:clipFailed')
    T.equal(#echecs, 1, 'file : clip trop tardif annoncé au serveur (1944 ms)')
    T.equal(echecs[1] and echecs[1].args[1], 'k22-abc', 'file : le clip abandonné est k22')
    T.equal(#morceauxDe(sb, 'k22-abc'), 0, 'file : aucun morceau du clip abandonné')
    local suivants = morceauxDe(sb, 'k23-abc')
    T.equal(#suivants, 1, 'file : le clip suivant tient encore et part (1944 ms)')
    T.equal(suivants[1] and suivants[1].args[3], 1, 'file : clip suivant, morceau 1')
    T.equal(suivants[1] and suivants[1].args[4], 1, 'file : clip suivant, un seul morceau')
    T.equal(suivants[1] and suivants[1].args[1], DEBIT, 'file : clip suivant, débit de son ticket')
end)

-- Un clip qui ne tient pas entre sa demande et son échéance n'est pas envoyé du tout.
-- Avec WaitMs = 12 s, le clip le plus long (36 morceaux pleins, 8748 ms) tient toujours : ce
-- cas est donc joué avec WaitMs réduit à 8 s, dans ce seul scénario.
scenario('file d envoi : clip trop long abandonné sans envoi', function()
    local sb = client()
    sb.env.Config.Video.WaitMs = 8000
    sb:emit('gf_killcam:clipRequest', 'k31-abc', 8000, DEBIT)
    envoyer(sb, 'k31-abc', '\x1a\x45\xdf\xa3' .. string.rep('A', 36 * PARTIE - 4))
    T.equal(#morceauxDe(sb, 'k31-abc'), 0, 'trop long : aucun morceau envoyé')
    local echecs = envois(sb, 'gf_killcam:clipFailed')
    T.equal(#echecs, 1, 'trop long : clipFailed envoyé au serveur')
    T.equal(echecs[1] and echecs[1].args[1], 'k31-abc', 'trop long : ticket transmis')
end)

scenario('cinq clips simultanés, seuls les trois livrables restent en file', function()
    local sb = client()
    local donnees = '\x1a\x45\xdf\xa3' .. string.rep('A', 1999996)
    for i = 1, 5 do
        sb:emit('gf_killcam:clipRequest', 'rafale-' .. i, 8000, DEBIT)
        envoyer(sb, 'rafale-' .. i, donnees)
    end
    local refus = envois(sb, 'gf_killcam:clipFailed')
    T.equal(#refus, 2, 'rafale : seuls deux refus immédiats')
    T.equal(refus[1] and refus[1].args[1], 'rafale-4', 'rafale : premier hors délai')
    T.equal(refus[2] and refus[2].args[1], 'rafale-5', 'rafale : suivant hors délai')
    for _ = 1, 3 do
        for _ = 1, 15 do sb:advance(PAUSE) end
        sb:advance(100)
    end
    T.equal(#envois(sb, 'gf_killcam:clipPart'), 48, 'les trois premiers sont complets')
end)

scenario('retard du moteur après mise en file, une échéance dépassée libère le clip', function()
    local sb = client()
    for i = 1, 2 do
        sb:emit('gf_killcam:clipRequest', 'retard-' .. i, 8000, DEBIT)
        envoyer(sb, 'retard-' .. i, '\x1a\x45\xdf\xa3' .. string.rep('A', PARTIE))
    end
    sb:advance(ATTENTE_MS + 1)
    T.equal(#envois(sb, 'gf_killcam:clipPart'), 1, 'aucun morceau après expiration')
    T.equal(#morceauxDe(sb, 'retard-2'), 0, 'deuxième clip trop tardif')
    T.equal(#envois(sb, 'gf_killcam:clipFailed'), 2, 'les deux victimes sont aussitôt libérées')
end)

-- ---------------------------------------------------------------- débit annoncé
-- Le client envoie chaque clip au débit annoncé pour son ticket : le morceau 2 ne part
-- jamais avant la fin du transfert du morceau 1 à ce débit, ni plus vite.
scenario('débit annoncé : pauses au débit du ticket', function()
    local segment = '\x1a\x45\xdf\xa3' .. string.rep('A', PARTIE - 4) .. string.rep('B', 10)
    for _, annonce in ipairs({ 12257, 20000, REPLI, DEBIT, 700000 }) do
        local sb = client()
        sb:emit('gf_killcam:clipRequest', 'k41-abc', 8000, annonce)
        envoyer(sb, 'k41-abc', segment)
        local pause = math.ceil(PARTIE * 1000 / annonce) + 50
        local premier = envois(sb, 'gf_killcam:clipPart')[1]
        T.equal(premier and premier.args[1], annonce, 'débit annoncé ' .. annonce .. ' : utilisé pour le morceau 1')
        sb:advance(pause - 1)
        T.equal(#envois(sb, 'gf_killcam:clipPart'), 1, 'débit annoncé ' .. annonce .. ' : pas de morceau 2 avant ' .. pause .. ' ms')
        sb:advance(1)
        T.equal(#envois(sb, 'gf_killcam:clipPart'), 2, 'débit annoncé ' .. annonce .. ' : morceau 2 à ' .. pause .. ' ms')
    end
end)

-- Sans débit valable (absent, chaîne, non entier, nul, négatif ou au-dessus du plafond
-- Config.Video.UploadBps, dont l'ancien débit fixe de 786432), le ticket part au repli de
-- 170583 o/s : jamais à un débit plus rapide que celui que le serveur a annoncé.
scenario('débit absent ou invalide : repli à 170583', function()
    local segment = '\x1a\x45\xdf\xa3' .. string.rep('A', PARTIE - 4) .. string.rep('B', 10)
    local cas = {
        { 'absent', nil },
        { 'chaîne', '682333' },
        { 'non entier', 12.5 },
        { 'au-dessus du plafond', 700001 },
        { 'ancien débit fixe', 786432 },
        { 'zéro', 0 },
        { 'négatif', -1 },
        { 'infini', math.huge },
        { 'booléen', true },
    }
    for _, essai in ipairs(cas) do
        local sb = client()
        sb:emit('gf_killcam:clipRequest', 'k42-abc', 8000, essai[2])
        envoyer(sb, 'k42-abc', segment)
        local premier = envois(sb, 'gf_killcam:clipPart')[1]
        T.equal(premier and premier.args[1], REPLI, 'repli : débit ' .. essai[1] .. ' remplacé par 170583')
        sb:advance(PAUSE_REPLI - 1)
        T.equal(#envois(sb, 'gf_killcam:clipPart'), 1, 'repli : débit ' .. essai[1] .. ', morceau 2 pas avant 819 ms')
        sb:advance(1)
        T.equal(#envois(sb, 'gf_killcam:clipPart'), 2, 'repli : débit ' .. essai[1] .. ', morceau 2 à 819 ms')
    end
end)

-- ---------------------------------------------------------------- lecture victime
scenario('lecture victime', function()
    local sb = client()
    sb:emit('gf_killcam:pending', 'k5-abc', 'Tueur')
    sb:emit('gf_killcam:videoPart', 'k5-abc', 1, 2, '\x1a\x45\xdf\xa3AAAA', metaVictime(false))
    T.equal(#messages(sb, 'play'), 0, 'victime : rien avant le dernier morceau')
    sb:emit('gf_killcam:videoPart', 'k5-abc', 2, 2, 'BBBB')
    local lectures = messages(sb, 'play')
    T.equal(#lectures, 1, 'victime : lecture lancée à la réception complète')
    T.equal(lectures[1] and lectures[1].segments, nil, 'aucun octet vidéo en JSON')
    T.equal(lectures[1] and lire(sb, lectures[1].session).body, '\x1a\x45\xdf\xa3AAAABBBB', 'victime : clip concaténé dans l ordre')
    T.equal(lectures[1] and lectures[1].durationMs, 8000, 'victime : durée du clip')
    T.equal(lectures[1] and lectures[1].killerName, 'Tueur', 'victime : nom du tueur')
    T.equal(lectures[1] and lectures[1].meta.admin, false, 'victime : meta transmise')
    T.deepEqual(sb.focus, { true, true }, 'victime : focus NUI pris')
    T.deepEqual(sb.calques.push, { 'gf_killcam' }, 'victime : calque empilé une fois')
    sb:advance(MAX_VISIONNAGE_MS - 1)
    T.equal(#messages(sb, 'close'), 0, 'victime : page ouverte jusqu à MaxWatchMs (30 s)')
    sb:advance(1)
    T.equal(#messages(sb, 'close'), 1, 'victime : fermeture à MaxWatchMs (30 s)')
    T.deepEqual(sb.focus, { false, false }, 'victime : focus rendu à la fermeture')
    T.deepEqual(sb.calques.pop, { 'gf_killcam' }, 'victime : calque retiré une fois')
end)

scenario('aucune fermeture différée ne coupe la lecture suivante', function()
    for _, nom in ipairs({ 'killcamEnded', 'killcamSkip', 'killcamError', 'killcamAdminClose' }) do
        local sb = client()
        recevoirClipVictime(sb, 'premier')
        local ancien = jeton(sb, 'play')
        sb:emit('gf_core:spawned', { spectator = false })
        recevoirClipVictime(sb, 'second')
        sb:nuiCall(nom, { session = ancien })
        sb:nuiCall(nom, {})
        if nom == 'killcamAdminClose' then sb:nuiCall(nom, { session = jeton(sb, 'play') }) end
        T.deepEqual(sb.focus, { true, true }, 'focus de la seconde lecture préservé après ' .. nom)
        T.equal(#messages(sb, 'close'), 1, 'seule la première lecture est fermée après ' .. nom)
    end
end)

scenario('les commandes de la liste précédente sont périmées', function()
    local sb = client()
    sb:emit('gf_killcam:adminList', { { id = 'ancien' } })
    local ancien = jeton(sb, 'adminList')
    sb:emit('gf_killcam:adminList', { { id = 'actuel' } })
    T.check(type(ancien) == 'number' and ancien ~= jeton(sb, 'adminList'), 'chaque liste a son propre jeton')
    sb:nuiCall('killcamAdminWatch', { session = ancien, id = 'ancien' })
    sb:nuiCall('killcamAdminClose', { session = ancien })
    T.equal(#envois(sb, 'gf_killcam:adminWatch'), 0, 'pas de sélection périmée')
    T.deepEqual(sb.focus, { true, true }, 'liste actuelle toujours ouverte')
end)

scenario('la deuxième attente libère tout de suite la première vidéo incomplète', function()
    local sb = client()
    sb:emit('gf_killcam:pending', 'ancien', 'Alpha')
    local observateur = setmetatable({}, { __mode = 'v' })
    do
        local meta = metaVictime(false)
        observateur[1] = meta
        sb:emit('gf_killcam:videoPart', 'ancien', 1, 2, '\x1a\x45\xdf\xa3AAAA', meta)
    end
    collectgarbage('collect')
    T.check(observateur[1] ~= nil, 'première vidéo détenue par le récepteur')
    sb:emit('gf_killcam:pending', 'actuel', 'Beta')
    sb:emit('gf_killcam:videoAbort', 'actuel')
    collectgarbage('collect')
    T.equal(observateur[1], nil, 'aucune vidéo précédente retenue après remplacement')
    T.equal(#messages(sb, 'close'), 1, 'aucune fermeture intermédiaire')
end)

scenario('fin de lecture victime', function()
    for _, nom in ipairs({ 'killcamEnded', 'killcamSkip', 'killcamError' }) do
        local sb = client()
        recevoirClipVictime(sb, 'k6-abc')
        sb:nuiCall(nom, { session = jeton(sb, 'play') })
        T.equal(#messages(sb, 'close'), 1, 'fin (' .. nom .. ') : page fermée')
        T.deepEqual(sb.focus, { false, false }, 'fin (' .. nom .. ') : focus rendu')
        T.equal(#sb.calques.pop, 1, 'fin (' .. nom .. ') : calque retiré')
        sb:advance(20000)
        T.equal(#messages(sb, 'close'), 1, 'fin (' .. nom .. ') : la minuterie ne referme pas une seconde fois')
        T.equal(#sb.calques.pop, 1, 'fin (' .. nom .. ') : calque retiré une seule fois')
    end
end)

scenario('abandon et délai de réception', function()
    local sb = client()
    sb:emit('gf_killcam:pending', 'k7-abc', 'Tueur')
    sb:emit('gf_killcam:videoPart', 'k7-abc', 1, 2, '\x1a\x45\xdf\xa3AAAA', metaVictime(false))
    sb:emit('gf_killcam:videoAbort', 'k7-abc')
    sb:emit('gf_killcam:videoPart', 'k7-abc', 2, 2, 'BBBB')
    T.equal(#messages(sb, 'play'), 0, 'abandon : le clip abandonné ne joue pas')
    sb:emit('gf_killcam:pending', 'k8-abc', 'Tueur')
    sb:emit('gf_killcam:videoPart', 'k8-abc', 1, 2, '\x1a\x45\xdf\xa3AAAA', metaVictime(false))
    sb:advance(15001)
    sb:emit('gf_killcam:videoPart', 'k8-abc', 2, 2, 'BBBB')
    T.equal(#messages(sb, 'play'), 0, 'délai : clip incomplet après 15 s jeté')
    sb:emit('gf_killcam:videoPart', 'a b', 1, 1, '\x1a\x45\xdf\xa3AAAA', metaVictime(false))
    T.equal(#messages(sb, 'play'), 0, 'arguments : identifiant mal formé ignoré')
end)

-- ---------------------------------------------------------------- lecture admin
scenario('lecture admin', function()
    local sb = client()
    sb:emit('gf_killcam:adminList', { { id = 'k9-abc' } })
    sb:nuiCall('killcamAdminWatch', { session = jeton(sb, 'adminList'), id = 'k9-abc' })
    local demande = envois(sb, 'gf_killcam:adminWatch')[1].args[2]
    sb:emit('gf_killcam:videoPart', 'k9-abc', 1, 1, '\x1a\x45\xdf\xa3AAAA', metaVictime(true), demande)
    local lectures = messages(sb, 'play')
    T.equal(#lectures, 1, 'admin : lecture lancée')
    T.equal(lectures[1] and lectures[1].meta.admin, true, 'admin : meta admin vraie')
    sb:advance(600000)
    T.equal(#messages(sb, 'close'), 0, 'admin : aucune fermeture automatique')
    sb:nuiCall('killcamEnded', { session = jeton(sb, 'play') })
    T.equal(#messages(sb, 'close'), 0, 'admin : la fin du clip ne ferme pas la page')
    sb:nuiCall('killcamSkip', { session = jeton(sb, 'play') })
    T.equal(#messages(sb, 'close'), 0, 'admin : Échap géré par la page, sans fermeture')
    T.equal(#sb.calques.push, 1, 'admin : calque empilé une fois')
end)

-- ---------------------------------------------------------------- visionnage victime
-- La victime garde la killcam ouverte tant qu'elle la regarde : viewing(id, true)
-- au début de la lecture puis toutes les 1000 ms, viewing(id, false) à la fermeture.
local function visionnages(sb, valeur)
    local liste = {}
    for _, envoi in ipairs(envois(sb, 'gf_killcam:viewing')) do
        if envoi.args[2] == valeur then liste[#liste + 1] = envoi end
    end
    return liste
end

scenario('visionnage : début puis battement toutes les 1000 ms', function()
    local sb = client()
    recevoirClipVictime(sb, 'k40-abc')
    local debuts = envois(sb, 'gf_killcam:viewing')
    T.equal(#debuts, 1, 'visionnage : viewing au début de la lecture')
    T.equal(debuts[1] and debuts[1].args[1], 'k40-abc', 'visionnage : identifiant du clip')
    T.equal(debuts[1] and debuts[1].args[2], true, 'visionnage : ouvert vrai')
    sb:advance(1000)
    T.equal(#visionnages(sb, true), 2, 'visionnage : battement à 1000 ms')
    sb:advance(1000)
    T.equal(#visionnages(sb, true), 3, 'visionnage : battement à 2000 ms')
    sb:advance(500)
    T.equal(#visionnages(sb, true), 3, 'visionnage : pas de battement avant 1000 ms')
end)

scenario('visionnage : fermeture par fin, Échap, Passer ou erreur', function()
    for _, nom in ipairs({ 'killcamEnded', 'killcamSkip', 'killcamError' }) do
        local sb = client()
        recevoirClipVictime(sb, 'k41-abc')
        sb:advance(1000)
        sb:nuiCall(nom, { session = jeton(sb, 'play') })
        local fermes = visionnages(sb, false)
        T.equal(#fermes, 1, 'visionnage (' .. nom .. ') : viewing false à la fermeture')
        T.equal(fermes[1] and fermes[1].args[1], 'k41-abc', 'visionnage (' .. nom .. ') : identifiant du clip')
        local avant = #visionnages(sb, true)
        sb:advance(5000)
        T.equal(#visionnages(sb, true), avant, 'visionnage (' .. nom .. ') : plus aucun battement après la fermeture')
    end
end)

scenario('visionnage : fermeture forcée à MaxWatchMs', function()
    local sb = client()
    recevoirClipVictime(sb, 'k42-abc')
    sb:advance(MAX_VISIONNAGE_MS - 1)
    T.equal(#visionnages(sb, false), 0, 'visionnage : pas de fermeture avant MaxWatchMs')
    sb:advance(1)
    T.equal(#visionnages(sb, false), 1, 'visionnage : fermeture forcée à MaxWatchMs')
    local avant = #visionnages(sb, true)
    sb:advance(5000)
    T.equal(#visionnages(sb, true), avant, 'visionnage : plus aucun battement après la fermeture forcée')
end)

scenario('visionnage : aucun message pour un administrateur', function()
    local sb = client()
    sb:emit('gf_killcam:adminList', { { id = 'k43-abc' } })
    sb:nuiCall('killcamAdminWatch', { session = jeton(sb, 'adminList'), id = 'k43-abc' })
    local demande = envois(sb, 'gf_killcam:adminWatch')[1].args[2]
    sb:emit('gf_killcam:videoPart', 'k43-abc', 1, 1, '\x1a\x45\xdf\xa3AAAA', metaVictime(true), demande)
    sb:advance(5000)
    sb:nuiCall('killcamSkip', { session = jeton(sb, 'play') })
    T.equal(#envois(sb, 'gf_killcam:viewing'), 0, 'visionnage : lecture admin, aucun viewing')
end)

scenario('visionnage : nouveau clip après une réapparition', function()
    local sb = client()
    recevoirClipVictime(sb, 'k44-abc')
    sb:emit('gf_core:spawned', { spectator = false })
    recevoirClipVictime(sb, 'k45-abc')
    local fermes = visionnages(sb, false)
    T.equal(#fermes, 1, 'visionnage : le clip précédent est fermé')
    T.equal(fermes[1] and fermes[1].args[1], 'k44-abc', 'visionnage : identifiant du clip fermé')
    local ouverts = visionnages(sb, true)
    T.equal(ouverts[#ouverts] and ouverts[#ouverts].args[1], 'k45-abc', 'visionnage : le nouveau clip est ouvert')
end)

scenario('visionnage : arrêt de la ressource et liste admin ferment le visionnage', function()
    local sb = client()
    recevoirClipVictime(sb, 'k46-abc')
    sb:emit('onResourceStop', 'gf_killcam')
    T.equal(#visionnages(sb, false), 1, 'visionnage : arrêt de la ressource, viewing false')

    local sb2 = client()
    recevoirClipVictime(sb2, 'k47-abc')
    sb2:emit('gf_killcam:adminList', {})
    T.equal(#visionnages(sb2, false), 1, 'visionnage : la liste admin remplace la lecture, viewing false')
    local avant = #visionnages(sb2, true)
    sb2:advance(5000)
    T.equal(#visionnages(sb2, true), avant, 'visionnage : plus aucun battement sous la liste')
end)


scenario('relecture admin du même clip et invalidation à la fermeture', function()
    local sb = client()
    local id = 'karchive-8'
    recevoirClipVictime(sb, id)
    sb:nuiCall('killcamSkip', { session = jeton(sb, 'play') })
    sb:emit('gf_killcam:adminList', { { id = id } })
    local precedent
    for i = 1, 2 do
        sb:nuiCall('killcamAdminWatch', { session = jeton(sb, 'adminList'), id = id })
        local requete = envois(sb, 'gf_killcam:adminWatch')[i].args[2]
        T.check(type(requete) == 'number' and requete ~= precedent, 'demande admin distincte')
        sb:emit('gf_killcam:videoPart', id, 1, 1, '\x1a\x45\xdf\xa3\0\255', metaVictime(true), requete)
        local lectures = messages(sb, 'play')
        T.equal(#lectures, i + 1, 'nouvelle demande du même clip jouée une fois')
        precedent = requete
    end
    sb:nuiCall('killcamAdminWatch', { session = jeton(sb, 'adminList'), id = id })
    local requete = envois(sb, 'gf_killcam:adminWatch')[3].args[2]
    sb:emit('gf_killcam:videoPart', id, 1, 2, '\x1a\x45\xdf\xa3', metaVictime(true), requete)
    sb:nuiCall('killcamAdminClose', { session = jeton(sb, 'adminList') })
    T.equal(#envois(sb, 'gf_killcam:adminCancel'), 1, 'le serveur arrête le transfert')
    sb:emit('gf_killcam:videoPart', id, 2, 2, '\0\255', nil, requete)
    T.equal(#messages(sb, 'play'), 3, 'aucune lecture tardive après la fermeture')
    T.deepEqual(sb.focus, { false, false }, 'fermé, y compris si un morceau arrive')
end)

scenario('sélection périmée, expiration et morceaux croisés dans les archives', function()
    local sb = client()
    local id = 'archive'
    local autre = 'autre'
    local data = '\x1a\x45\xdf\xa3AAAA'
    sb:emit('gf_killcam:adminList', { { id = id }, { id = autre } })
    local liste = jeton(sb, 'adminList')
    sb:nuiCall('killcamAdminWatch', nil)
    sb:nuiCall('killcamAdminWatch', { id = id, session = liste })
    local numero = envois(sb, 'gf_killcam:adminWatch')[1].args[2]
    -- Des données obsolètes ne doivent pas déplacer le premier morceau valide.
    sb:emit('gf_killcam:videoPart', id, 1, 2, data, metaVictime(true), numero)
    sb:emit('gf_killcam:videoPart', autre, 1, 2, data, metaVictime(true), numero)
    sb:emit('gf_killcam:videoPart', id, 2, 2, 'B', nil, numero - 1)
    T.equal(#messages(sb, 'play'), 0, 'aucune lecture sur un mauvais numéro')
    sb:emit('gf_killcam:videoPart', id, 2, 2, 'B', nil, numero)
    T.equal(#messages(sb, 'play'), 1, 'seuls les morceaux de la demande comptent')
    sb:advance(1000)
    sb:nuiCall('killcamAdminWatch', { id = autre, session = liste })
    sb:advance(19000)
    T.equal(#envois(sb, 'gf_killcam:adminCancel'), 0, 'minuterie de la première demande périmée')
    sb:advance(1000)
    T.equal(#envois(sb, 'gf_killcam:adminCancel'), 1, 'demande sans réponse annulée à 20 s')
end)

scenario('une annonce victime ne donne pas accès à une archive', function()
    local sb = client()
    sb:emit('gf_killcam:pending', 'actuel', 'Alpha')
    sb:emit('gf_killcam:videoPart', 'actuel', 1, 1, '\x1a\x45\xdf\xa3AAAA', metaVictime(true))
    T.equal(#messages(sb, 'play'), 0, 'aucune lecture admin sans sélection')
    sb:advance(ATTENTE_MS + 3000)
    T.equal(#messages(sb, 'close'), 1, 'attente expirée sans prise de focus')
end)

scenario('deux envois victime ne peuvent pas se mélanger', function()
    local sb = client()
    local data = '\x1a\x45\xdf\xa3AAAA'
    sb:emit('gf_killcam:pending', 'actuel', 'Alpha')
    sb:emit('gf_killcam:videoPart', 'actuel', 1, 2, data, metaVictime(false))
    sb:emit('gf_killcam:pending', 'actuel', 'Alpha')
    sb:emit('gf_killcam:videoPart', 'ancien', 1, 2, data, metaVictime(false))
    sb:emit('gf_killcam:videoPart', 'actuel', 2, 2, 'B')
    T.equal(#messages(sb, 'play'), 1, 'les annonces en double et les anciens clips ne cassent pas le clip actuel')
end)

scenario('fichiers binaires réservés à la bonne page et consommés une fois', function()
    local sb = client()
    local data = '\x1a\x45\xdf\xa3\0\255\254'
    T.equal(envoyer(sb, 'a?b', data).status, 404, 'syntaxe de ticket invalide')
    sb:emit('gf_killcam:clipRequest', 'bin-1', 8000, DEBIT)
    sb:nuiCall('killcamClip', { ticket = 'bin-1', ok = true })
    T.equal(#envois(sb, 'gf_killcam:clipFailed'), 0, 'un message JSON sans refus ne consomme aucun ticket')
    T.equal(envoyer(sb, 'bin-1', data, 'autre').status, 403, 'autre ressource refusée')
    T.equal(envoyer(sb, 'bin-1', data, 'gf_killcam', 'GET').status, 403, 'GET du pont refusé')
    T.equal(#envois(sb, 'gf_killcam:clipPart'), 0, 'aucun effet de bord')
    T.equal(envoyer(sb, 'bin-1', data).status, 200, 'la page peut envoyer le clip')
    T.equal(envois(sb, 'gf_killcam:clipPart')[1].args[5], data, 'intégrité binaire')
    T.equal(envoyer(sb, 'bin-1', data).status, 404, 'ticket consommé')
    sb:emit('gf_killcam:clipRequest', 'bin-2', 8000, DEBIT)
    T.equal(envoyer(sb, 'bin-2', 'GkXfoA==').status, 400, 'fichier invalide')
    T.equal(#envois(sb, 'gf_killcam:clipFailed'), 1, 'ancien texte refusé')
    sb:emit('gf_killcam:clipRequest', 'bin-3', 8000, DEBIT)
    sb.env.Config.Video.MaxClipBytes = 6
    envoyer(sb, 'bin-3', data)
    T.equal(#envois(sb, 'gf_killcam:clipFailed'), 2, 'plafond dépassé')
end)

scenario('le pont de lecture refuse les anciennes sessions et les pages étrangères', function()
    local sb = client()
    recevoirClipVictime(sb, 'raw1')
    local numero = messages(sb, 'play')[1].session
    T.equal(lire(sb, numero, 'autre').status, 403, 'lecture d’une autre page refusée')
    T.equal(lire(sb, numero + 1).status, 404, 'mauvaise session')
    T.equal(lire(sb, numero).status, 200, 'lecture autorisée une seule fois')
    T.equal(lire(sb, numero).status, 404, 'consommée')
    sb:nuiCall('killcamSkip', { session = jeton(sb, 'play') })
    recevoirClipVictime(sb, 'raw2')
    local suivant = messages(sb, 'play')[2].session
    sb:nuiCall('killcamSkip', { session = jeton(sb, 'play') })
    T.equal(lire(sb, suivant).status, 404, 'fermeture avant lecture')
end)

-- ---------------------------------------------------------------- liste admin
scenario('liste admin', function()
    local sb = client()
    local liste = { { id = 'k10-abc', killerName = 'Tueur', bytes = 20 } }
    sb:emit('gf_killcam:adminList', liste)
    local listes = messages(sb, 'adminList')
    T.equal(#listes, 1, 'liste : affichée')
    T.deepEqual(listes[1] and listes[1].clips, liste, 'liste : clips transmis tels quels')
    T.deepEqual(sb.focus, { true, true }, 'liste : focus NUI pris')
    T.equal(#sb.calques.push, 1, 'liste : calque empilé')
    sb:nuiCall('killcamAdminWatch', { session = jeton(sb, 'adminList'), id = 'k10-abc' })
    local demandes = envois(sb, 'gf_killcam:adminWatch')
    T.equal(#demandes, 1, 'liste : visionnage demandé au serveur')
    T.equal(demandes[1] and demandes[1].args[1], 'k10-abc', 'liste : identifiant transmis')
    sb:nuiCall('killcamAdminWatch', { session = jeton(sb, 'adminList'), id = 'a b' })
    T.equal(#envois(sb, 'gf_killcam:adminWatch'), 1, 'liste : identifiant mal formé non transmis')
    sb:nuiCall('killcamAdminClose', { session = jeton(sb, 'adminList') })
    T.equal(#messages(sb, 'close'), 1, 'liste : Fermer ferme la page')
    T.deepEqual(sb.focus, { false, false }, 'liste : focus rendu')
    T.equal(#sb.calques.pop, 1, 'liste : calque retiré une fois')
end)

scenario('commande /killcams', function()
    local sb = client()
    T.check(type(sb.commandes.killcams) == 'function', 'commande : /killcams enregistrée')
    if type(sb.commandes.killcams) == 'function' then sb.commandes.killcams() end
    T.equal(#envois(sb, 'gf_killcam:adminList'), 1, 'commande : /killcams demande la liste au serveur')
end)

-- ---------------------------------------------------------------- arrêt et anciens chemins
scenario('arrêt de la ressource', function()
    local sb = client()
    sb:emit('gf_killcam:adminList', {})
    sb:emit('onResourceStop', 'autre')
    T.deepEqual(sb.focus, { true, true }, 'arrêt : une autre ressource ne touche pas au focus')
    sb:emit('onResourceStop', 'gf_killcam')
    T.deepEqual(sb.focus, { false, false }, 'arrêt : focus rendu')
    T.equal(#sb.calques.pop, 1, 'arrêt : calque retiré')
end)

scenario('anciens chemins supprimés', function()
    local sb = client()
    for _, nom in ipairs({ 'gf_killcam:play', 'gf_killcam:playVideo', 'gf_killcam:samples' }) do
        T.equal(sb.events[nom], nil, 'suppression : ' .. nom .. ' non écouté')
    end
    T.equal(sb.env.GFKillcamReplay, nil, 'suppression : GFKillcamReplay absent')
    T.equal(sb.env.GFKillcamRecord, nil, 'suppression : GFKillcamRecord absent')
end)

T.finish('killcam video')
