-- Relais réel de l'écran admin. L'horloge, les accusés et le ped sont pilotés.
local root = os.getenv('GF_ROOT') or '.'
package.path = root .. '/tests/lua/lib/?.lua;' .. package.path
local F = require('fivem')
local T = require('assert')
local base = 'server-data/resources/[sol]/gf_screen/'
local function client()
    local paquets = {}
    local couches, commandes = {}, {}
    local sb = F.sandbox({ resource = 'gf_screen', source = 65535, exports = {
        gf_ui = {
            PushLayer = function(_, nom) couches[#couches + 1] = '+' .. nom end,
            PopLayer = function(_, nom) couches[#couches + 1] = '-' .. nom end,
        },
    }, globals = {
        ExecuteCommand = function(commande) commandes[#commandes + 1] = commande end,
        SetNuiFocusKeepInput = function(garder) assert(not garder, 'un clic ne doit pas faire tirer') end,
        LocalPlayer = { state = { gf_mode = 'redzone' } },
        PlayerPedId = function() return 1 end,
        IsEntityDead = function() return true end,
        GetPedArmour = function() return 35 end,
        GetSelectedPedWeapon = function() return 0 end,
        joaat = function() return 0 end,
        GetAmmoInClip = function() return true, 12 end,
        GetAmmoInPedWeapon = function() return 83 end,
        GetVehiclePedIsIn = function() return 0 end,
        GetEntitySpeed = function() return 0 end,
        TriggerLatentServerEvent = function(nom, bps, p)
            assert(nom == 'gf_screen:frame', nom)
            paquets[#paquets + 1] = { bps = bps, p = p }
        end,
    } })
    sb.couches, sb.commandesF10 = couches, commandes
    sb:load(base .. 'config.lua')
    sb:load(base .. 'flux.lua')
    sb:load(base .. 'base64.lua')
    sb:load(base .. 'client.lua')
    return sb, paquets
end
local function start(sb, session, revision, preset, bps)
    sb:emit('gf_screen:captureStart', {
        session = session, revision = revision, preset = preset or 'haute', bps = bps == nil and 409400 or bps,
    })
end
-- En-tête VP8 de clé 1280 × 720, avec deux octets nuls.
local cleNui = 'EAAAnQEqAAXQAgAA'
local cleReseau = '\16\0\0\157\1\42\0\5\208\2\0\0'
local function image(session, revision, n)
    return { session = session, revision = revision, w = 1280, h = 720,
        frames = { { ts = 33, key = true, data = cleNui .. ('A'):rep((n or 16) - 16) } } }
end
local function reponse(sb, paquet)
    local reponses = {}
    local cb = setmetatable({}, { __call = function(_, valeur) reponses[#reponses + 1] = valeur end })
    sb.nui.frame(paquet, cb)
    return reponses
end

do
    local v = client()
    v.env.source = 4
    local init = { session = 10, revision = 1, preset = 'haute', name = 'Test', bps = 409400 }
    v.env.TriggerEvent('gf_screen:captureStart', init)
    v.env.TriggerEvent('gf_screen:viewStart', init)
    T.equal(#v.nuiMessages, 0, 'aucune capture ou ouverture locale hors aperçu')
    v:emit('gf_screen:captureStart', init)
    v:emit('gf_screen:viewStart', init)
    v.env.source = 4
    v.env.TriggerEvent('gf_screen:cle', init)
    v.env.TriggerEvent('gf_screen:captureStop', 10)
    v.env.TriggerEvent('gf_screen:viewStop', 10)
    v.env.TriggerEvent('gf_screen:fermerVues')
    T.equal(#v.nuiMessages, 2, 'seul le serveur interrompt les échanges')
    v:emit('gf_screen:fermerVues')
    T.equal(#v.nuiMessages, 4, 'fermeture de la capture et de la vue sans attendre un nouvel envoi')
    T.check(not v.focus[1] and not v.focus[2], 'libérer la souris après arrêt du registre')
    T.check(not v:nuiCall('frame', image(10, 1)).ok, 'aucune image après arrêt du registre')
end

local sb, envoyes = client()
local cfg = sb.env.Config
sb:emit('gf_screen:frame', { image = 'data:image/webp;base64,AAAA' })
T.equal(#sb.nuiMessages, 0, 'aucune image latente transférée quand la vue est fermée')
T.equal(sb:nuiCall('frame', image(1, 1)).ok, false, 'aucune capture sans autorisation')
for _, mauvais in ipairs({ 0, -1, 0/0, 1.5, '1', false, math.huge }) do
    start(sb, mauvais, 1)
    start(sb, 1, mauvais)
    start(sb, 1, 1, 'haute', mauvais)
end
start(sb, 1, 1, 'inexistant')
start(sb, 1, 1, 'haute', 409401)
T.equal(#sb.nuiMessages, 0, 'démarrages mal formés refusés')
start(sb, 1, 1)
local d = sb.nuiMessages[1]
T.check(d and d.type == 'captureStart' and d.width == 1280 and d.fps == 30
    and d.bitrate == cfg.Presets.haute.bitrate and d.session == 1 and d.revision == 1, 'haute en vidéo à 30 i/s')
T.equal(sb:nuiCall('ready', {}).ok, true, 'réponse ready')
T.deepEqual(sb.nuiMessages[2], d, 'une NUI chargée tard reçoit les réglages')
T.equal(sb:nuiCall('frame', image(2, 1)).ok, false, 'mauvaise vue')
T.equal(sb:nuiCall('frame', image(1, 2)).ok, false, 'mauvaise révision')
T.equal(sb:nuiCall('frame', image(1, 1, cfg.MaxFrameChars + 4)).ok, false, 'gros envoi refusé localement')
T.equal(sb:nuiCall('frame', {}).ok, false, 'lot incomplet')
for _, w in ipairs({ 0, '640', 639, 1282, 1600, 960.5 }) do
    local faux = image(1, 1)
    faux.w = w
    T.equal(sb:nuiCall('frame', faux).ok, false, 'largeur invalide exclue')
end
local lectures = 0
sb.env.GetAmmoInClip = function() lectures=lectures+1 return true,12 end
local premier = reponse(sb, image(1, 1, 13336))
T.equal(lectures,1,'une lecture du chargeur par lot même avec un booléen en premier retour')
T.deepEqual(premier, { { ok = true } }, 'table __call répondue une fois')
local paquet = envoyes[1]
T.equal(#paquet.p.frames[1].data, 10002, 'sur le réseau, le VP8 ne paie pas le surcoût base64')
T.equal(paquet.p.frames[1].data:sub(1, 12), cleReseau, 'octets VP8 inchangés, zéros compris')
T.equal(paquet.bps, 409400, 'débit attribué par le serveur')
T.equal(paquet.p.meta.clip, 12, 'méta du HUD conservée')
T.equal(paquet.p.meta.mode, 'redzone', 'mode conservé')
T.equal(paquet.p.seq, 1, 'numérotation à partir de un')
local attente = reponse(sb, image(1, 1))
T.equal(#envoyes, 1, 'un second lot attend le départ des six fragments')
T.equal(#attente, 0, 'la page subit la contre-pression')
T.equal(sb:nuiCall('frame', image(1, 1)).ok, false, 'un seul lot peut patienter')
sb:advance(29)
T.equal(#envoyes, 1, 'pas de départ à 29 ms')
sb:advance(1)
T.equal(#envoyes, 2, 'départ à 30 ms')
T.deepEqual(attente, { { ok = true } }, 'réponse différée unique')
T.equal(envoyes[2].p.seq, 2, 'numérotation continue')
local annule = reponse(sb, image(1, 1))
sb:emit('gf_screen:captureStop', 1)
start(sb, 2, 1)
local suivant = reponse(sb, image(2, 1))
T.equal(#envoyes, 2, 'un redémarrage ne restitue pas le budget en cours')
sb:advance(5)
T.deepEqual(annule, { { ok = false } }, 'arrêt en plein envoi : lot annulé')
T.deepEqual(suivant, { { ok = true } }, 'seule la nouvelle vue émet')
T.equal(#envoyes, 3, 'aucune fuite à la réouverture')
T.equal(envoyes[3].p.session, 2, 'nouvel identifiant relayé')
sb:emit('gf_screen:captureStop', 1)
start(sb, 2, 2, 'ultra')
T.equal(sb:nuiCall('frame', image(2, 1)).ok, false, 'aucun lot de la qualité précédente')
local termine = reponse(sb, image(2, 2))
sb:emit('onResourceStop', 'gf_screen')
sb:advance(1000)
T.deepEqual(termine, { { ok = false } }, 'déchargement annule le dernier départ')
T.equal(#envoyes, 3, 'pas de paquet après arrêt de la ressource')
T.equal(#sb.focusCalls, 0, 'aucun focus modifié')

-- Reprise sur demande après une grosse clé, bornée à la révision active.
do
    local cible, emis = client()
    start(cible, 80, 1)
    local cle = image(80, 1, 68000) -- 51 000 octets, observés en mouvement autour du joueur
    local reponses = reponse(cible, cle)
    cible:advance(320)
    T.deepEqual(reponses, { { ok = true } }, 'un seul retour à la page pour toute la clé')
    T.equal(#emis, 1, 'aucune retransmission applicative d’une clé de 51 ko')
    T.equal(#emis[1].p.frames[1].data, 51000, 'clé complète au format binaire')
    T.equal(emis[1].p.seq, 1, 'la numérotation des lots reste indépendante de leur taille')
    local admin = client()
    local demande = { session = 80, revision = 1 }
    T.check(not admin:nuiCall('cle', demande).ok, 'aucune demande sans vue')
    admin:emit('gf_screen:viewStart', { session = 80, name = 'Test', preset = 'haute' })
    T.check(not admin:nuiCall('cle', demande).ok, 'attendre la première révision')
    emis[1].p.preset = 'haute'
    admin:emit('gf_screen:frame', emis[1].p)
    for _, invalide in ipairs({ false, {}, { session = 80, revision = 0 }, { session = 80, revision = 2 },
        { session = 79, revision = 1 } }) do
        T.check(not admin:nuiCall('cle', invalide).ok, 'mauvaise demande refusée')
        cible:emit('gf_screen:cle', invalide)
    end
    T.equal(#cible.nuiMessages, 1, 'la capture ignore une demande obsolète')
    T.check(admin:nuiCall('cle', demande).ok, 'demande de resynchronisation')
    T.equal(#admin.sent, 1, 'seule la demande valable a quitté la page')
    T.equal(admin.sent[1].nom, 'gf_screen:cle', 'événement de reprise')
    T.deepEqual(admin.sent[1].args, { 80, 1 }, 'la page ne choisit aucun destinataire')
    cible:emit('gf_screen:cle', demande)
    T.deepEqual(cible.nuiMessages[2], { type = 'cle', session = 80, revision = 1 }, 'reprise sur la capture active')
    cible:emit('gf_screen:captureStop', 80)
    cible:emit('gf_screen:cle', demande)
    T.equal(#cible.nuiMessages + #cible.focusCalls, 3, 'capture arrêtée, ni demande ni focus')
end

-- Le rappel NUI peut précéder l’accusé du dernier lot.
sb, envoyes = client()
start(sb, 7, 1, 'ultra', 102350)
T.check(sb.nuiMessages[1].bitrate <= 102350 * 5, 'VP8 adapté au budget de repli')
start(sb, 8, 1)
local plein = image(8, 1, cfg.MaxFrameChars)
T.equal(sb:nuiCall('frame', plein).ok, true, 'fenêtre remplie')
sb:advance(350)
local bloque = reponse(sb, image(8, 1))
sb:emit('gf_screen:ack', { session = 8, revision = 2, seq = 1 })
sb:advance(50)
T.equal(#envoyes, 1, 'mauvais accusé : aucune place libérée')
sb:emit('gf_screen:ack', { session = 8, revision = 1, seq = 1 })
sb:advance(50)
T.equal(#envoyes, 2, 'reprise sur accusé serveur')
T.deepEqual(bloque, { { ok = true } }, 'le rappel finit une fois')
sb:emit('gf_screen:ack', { session = 8, revision = 1, seq = 1 })
sb:advance(10)
local perdu = reponse(sb, plein)
sb:advance(1000)
T.deepEqual(perdu, { { ok = false } }, 'lot périmé abandonné si la fenêtre reste bloquée')
T.equal(#envoyes, 2, 'un accusé en double ne crée pas de crédit')
sb:emit('gf_screen:captureStop', 8)
T.equal(sb:nuiCall('frame', plein).ok, false, 'aucune publication après captureStop')

sb, envoyes = client()
start(sb, 12, 1)
local reduite = image(12, 1)
reduite.w, reduite.h = 960, 540
T.equal(sb:nuiCall('frame', reduite).ok, true, 'réduction de résolution si la clé VP8 ne tient pas')
T.equal(envoyes[1].p.meta.w, 960, 'largeur réelle dans le HUD')
T.equal(envoyes[1].p.meta.h, 540, 'hauteur réelle dans le HUD')

-- Les lots déjà confiés à FiveM restent en vol à travers une fermeture ou
-- un changement de qualité, même après l'échéance nominale de transmission.
for _, relance in ipairs({ true, false }) do
    sb, envoyes = client()
    start(sb, 51, 1)
    local ancienne = image(51, 1, cfg.MaxFrameChars)
    T.equal(sb:nuiCall('frame', ancienne).ok, true, 'fenêtre de départ pleine')
    sb:advance(321)
    if relance then sb:emit('gf_screen:captureStop', 51) end
    local id, rev = relance and 52 or 51, relance and 1 or 2
    start(sb, id, rev, 'ultra')
    local nouvelle = image(id, rev, cfg.MaxFrameChars)
    local pending = reponse(sb, nouvelle)
    T.equal(#envoyes, 1, '64 fragments sans accusé restent imputés à la nouvelle vue')
    sb:emit('gf_screen:ack', { session = 51, revision = 3, seq = 1 })
    sb:emit('gf_screen:ack', { session = 51, revision = 1, seq = 2 })
    sb:advance(60)
    T.equal(#pending, 0, 'aucun autre accusé ne libère le crédit de la vue précédente')
    sb:emit('gf_screen:ack', { session = 51, revision = 1, seq = 1 })
    T.deepEqual(pending, { { ok = true } }, 'un accusé de la vue retirée libère exactement sa place')
    sb:advance(340)
    sb:emit('gf_screen:ack', { session = 51, revision = 1, seq = 1 })
    local sansCredit = reponse(sb, nouvelle)
    sb:advance(320)
    T.deepEqual(sansCredit, { { ok = false } }, 'ancienne réponse sans effet sur la nouvelle séquence 1')
    T.equal(#envoyes, 2, 'aucune double dépense de crédit')
end

-- Deux envois de la vue fermée, acquittés dans l'ordre inverse.
sb, envoyes = client()
start(sb, 53, 1)
for _ = 1, 2 do
    assert(sb:nuiCall('frame', image(53, 1, 80000)).ok)
    sb:advance(150)
end
sb:emit('gf_screen:captureStop', 53)
start(sb, 54, 1)
local apresDeux = reponse(sb, image(54, 1, cfg.MaxFrameChars))
sb:emit('gf_screen:ack', { session = 53, revision = 1, seq = 2 })
sb:emit('gf_screen:ack', { session = 53, revision = 1, seq = 2 })
T.equal(#apresDeux, 0, 'un doublon ne libère pas l’autre lot de la vue fermée')
sb:emit('gf_screen:ack', { session = 53, revision = 1, seq = 1 })
T.deepEqual(apresDeux, { { ok = true } }, 'les deux accusés de la vue fermée sont pris en compte')
sb:advance(2500)
local sansDouble = reponse(sb, image(54, 1, cfg.MaxFrameChars))
T.equal(#sansDouble, 0, 'la fin du délai de garde ne double pas le crédit déjà rendu')

-- Le serveur jette les lots dont la session est déjà fermée. En l'absence
-- d'accusé, garder leur coût deux secondes après le dernier départ prévu.
sb, envoyes = client()
start(sb, 61, 1)
T.equal(sb:nuiCall('frame', image(61, 1, cfg.MaxFrameChars)).ok, true, 'dernier lot au maximum')
sb:emit('gf_screen:captureStop', 61)
start(sb, 62, 1)
sb:advance(2001)
local reprise = reponse(sb, image(62, 1))
sb:advance(318)
T.equal(#envoyes, 1, 'ne pas oublier le temps de transfert des données déjà parties')
sb:advance(1)
T.equal(#envoyes, 2, 'après deux secondes de garde, la nouvelle vue peut repartir')
T.deepEqual(reprise, { { ok = true } }, 'un lot retiré ne bloque jamais la suite indéfiniment')
sb:advance(1000)
T.equal(#envoyes, 2, 'aucune seconde émission par un ancien rappel différé')

-- Chaque accusé mesure le retard en plus du temps de transfert attendu.
-- Les pointes isolées ne doivent pas faire osciller les réglages.
sb, envoyes = client()
start(sb, 13, 1, 'ultra')
local function lotUltra()
    return sb:nuiCall('frame', image(13, 1))
end
local function acquitter(seq, apres)
    sb:advance(apres)
    sb:emit('gf_screen:ack', { session = 13, revision = 1, seq = seq })
end
T.equal(lotUltra().ok, true, 'première image Ultra')
acquitter(1, 205)
T.equal(lotUltra().bitrate, nil, '200 ms en plus du départ ne réduisent pas la qualité')
acquitter(2, 206)
T.equal(lotUltra().bitrate, 1800000, 'sur retard, baisser le débit sans redémarrage')
acquitter(3, 400)
T.equal(lotUltra().bitrate, nil, 'pas de deuxième baisse immédiate')
acquitter(4, 1600)
T.equal(lotUltra().bitrate, 1600000, 'retard persistant')
acquitter(5, 2000)
T.equal(lotUltra().bitrate, 1400000, 'plancher de Haute')
acquitter(6, 2000)
T.equal(lotUltra().bitrate, nil, 'jamais plus bas que Haute')
sb:advance(9999)
acquitter(7, 0)
T.equal(lotUltra().bitrate, nil, 'un accusé en retard ne remonte pas le débit')
sb:advance(9999)
lotUltra()
acquitter(9, 1)
sb:advance(4)
T.equal(lotUltra().bitrate, 1600000, 'après dix secondes stables, remonter par palier')
T.equal(#sb.nuiMessages, 1, 'aucune nouvelle session vidéo pour adapter le débit')
T.equal(envoyes[10].p.seq, 10, 'pas de rupture de séquence')

sb, envoyes = client()
start(sb, 16, 1)
T.equal(sb:nuiCall('frame', image(16, 1, cfg.MaxFrameChars)).ok, true, 'première fenêtre occupée')
sb:advance(320)
local premierRappel = reponse(sb, image(16, 1, cfg.MaxFrameChars))
sb:advance(30)
sb:emit('gf_screen:ack', { session = 16, revision = 1, seq = 1 })
local secondRappel = reponse(sb, image(16, 1))
sb:advance(290)
T.equal(#secondRappel, 0, 'la minuterie du lot acquitté ne peut annuler le lot suivant')
T.deepEqual(premierRappel, { { ok = true } }, 'le lot acquitté ne reçoit qu’une réponse')
sb:advance(30)
T.deepEqual(secondRappel, { { ok = false } }, 'le second lot conserve sa propre échéance')
sb:emit('gf_screen:captureStop', 16)
sb:emit('gf_screen:captureStop', 16)
sb:emit('gf_screen:ack', false)
sb:emit('gf_screen:ack', { session = 16, revision = 1, seq = 0 })
sb:advance(2200)
T.equal(#sb.nuiMessages, 2, 'arrêt en double sans effet')

local ecran = client()
local commandes = {}
ecran.env.ExecuteCommand = function(cmd) commandes[#commandes+1] = cmd end
T.equal(ecran.provided.FermerVue(), false, 'sans vue laisser Échap au menu')
ecran:emit('gf_screen:viewStart', { session = 8, name = 'Test', preset = 'haute' })
T.equal(ecran.provided.FermerVue(), true, 'la vue consomme Échap')
T.equal(ecran.nuiMessages[2].type, 'viewStop', 'fermeture locale immédiate')
T.equal(ecran.provided.FermerVue(), false, 'pas de double fermeture')
T.deepEqual(commandes, {}, 'Échap ne peut pas arrêter une vue ultérieure par une commande sans numéro')
T.equal(#ecran.sent, 1, 'arrêt de la capture demandé une seule fois')
T.equal(ecran.sent[1] and ecran.sent[1].nom, 'gf_screen:quitter', 'même arrêt que le bouton')
T.equal(ecran.sent[1] and ecran.sent[1].args[1], 8, 'Échap cible uniquement la vue fermée')
T.check(not ecran.focus[1] and not ecran.focus[2], 'Échap libère le clavier et la souris')
T.deepEqual(ecran.couches, { '+gf_screen', '-gf_screen' }, 'Échap restitue le calque')
ecran:emit('gf_screen:viewStop', 8)
T.equal(#ecran.nuiMessages, 2, 'confirmation tardive ignorée')
local vue = client()
for _, invalide in ipairs({
    false, { session = 0, preset = 'haute', name = 'Cible' }, { session = 9, preset = 'nulle', name = 'Cible' },
    { session = 9, preset = 'haute', name = ('x'):rep(65) }, { session = 9, preset = 'haute', name = false },
}) do vue:emit('gf_screen:viewStart', invalide) end
T.equal(#vue.nuiMessages, 0, 'aucune vue pour des paramètres incohérents')
local function recevoir(id, revision)
    local p = image(id, revision)
    p.seq, p.preset = 1, 'haute'
    p.frames[1].data = cleReseau
    vue:emit('gf_screen:frame', p)
end
recevoir(9, 1)
T.equal(#vue.nuiMessages, 0, 'la page fermée ne reçoit rien')
vue:emit('gf_screen:viewStart', { session = 9, name = 'Cible', preset = 'haute' })
vue:emit('gf_screen:frame', false)
for _, invalide in ipairs({
    { revision = 0, seq = 1, preset = 'haute' }, { revision = 1, seq = 0, preset = 'haute' },
    { revision = 1, seq = 1, preset = 'inconnu' }, { revision = 1, seq = 1, preset = 'haute', frames = {} },
}) do
    invalide.session = 9
    invalide.frames = invalide.frames or { { ts = 33, key = true, data = cleReseau } }
    vue:emit('gf_screen:frame', invalide)
end
T.equal(#vue.nuiMessages, 1, 'aucune trame incorrecte transmise à la page')
recevoir(9, 1)
recevoir(9, 2)
recevoir(9, 1)
T.equal(#vue.nuiMessages, 3, 'une ancienne qualité ne revient pas')
T.equal(vue.nuiMessages[2].frames[1].data, cleNui, 'la page admin retrouve le base64 original')
vue:emit('gf_screen:viewStop', 9)
recevoir(9, 2)
vue:emit('gf_screen:viewStart', { session = 10, name = 'Autre', preset = 'haute' })
recevoir(9, 2)
vue:emit('gf_screen:viewStop', 9)
recevoir(10, 1)
T.equal(#vue.nuiMessages, 6, 'un paquet ou arrêt tardif ne touche pas la vue suivante')
vue:emit('onResourceStop', 'gf_screen')
T.equal(vue.nuiMessages[7].type, 'viewStop', 'fermeture de la visionneuse au déchargement')
T.equal(#vue.focusCalls, 4, 'chaque vue prend puis rend le curseur une fois')
T.equal(table.concat(vue.couches, ','), '+gf_screen,-gf_screen,+gf_screen,-gf_screen', 'calques équilibrés')
T.check(vue.focus and not vue.focus[1] and not vue.focus[2], 'aucun curseur résiduel au déchargement')

do
    local v = client()
    local function ouvrir(id)
        v:emit('gf_screen:viewStart', { session = id, name = 'Test', preset = 'ultra' })
    end
    T.check(not v:nuiCall('quitter', { session = 6 }).ok, 'aucune fermeture hors visionnage')
    ouvrir(7)
    T.check(v.focus[1] and v.focus[2], 'clavier et souris disponibles avant la première image')
    T.check(not v:nuiCall('panneau', { session = 6 }).ok, 'F10 obsolète ignoré')
    T.check(v:nuiCall('panneau', { session = 7 }).ok, 'F10 reste disponible')
    T.equal(table.concat(v.commandesF10), 'admin', 'ouverture du panneau par sa commande habituelle')
    for _, valeur in ipairs({ false, {}, { session = '7' }, { session = 8 } }) do
        T.check(not v:nuiCall('quitter', valeur).ok, 'demande sans la session courante rejetée')
    end
    T.equal(#v.sent, 0, 'aucune fermeture prématurée')
    T.check(v:nuiCall('quitter', { session = 7 }).ok, 'fermeture au clic')
    T.equal(v.nuiMessages[2].type, 'viewStop', 'arrêt immédiat sans attendre le réseau')
    T.equal(v.nuiMessages[2].session, 7, 'fermeture identifiée')
    T.check(not v.focus[1] and not v.focus[2], 'rendre le focus local après le clic')
    T.check(not v:nuiCall('quitter', { session = 7 }).ok, 'double clic sans effet')
    T.equal(#v.sent, 1, 'une seule demande au serveur')
    T.equal(v.sent[1].nom, 'gf_screen:quitter', 'demande de fin dédiée')
    T.equal(v.sent[1].args[1], 7, 'seul le numéro de vue quitte le client')
    ouvrir(8)
    v:emit('gf_screen:viewStop', 7)
    T.check(not v:nuiCall('quitter', { session = 7 }).ok, 'ancien clic ignoré')
    T.equal(#v.couches, 3, 'la vue suivante reste au premier plan')
    v:emit('onResourceStop', 'gf_screen')
    T.equal(#v.couches, 4, 'aucun calque orphelin')
    T.equal(#v.sent, 1, 'arrêt de ressource sans nouvel ordre du bouton')
end

-- Deux clients isolés et le serveur échangent les vrais messages pendant
-- une minute. Les numéros reviennent à un après chaque relance ou réglage.
local cible, monte = client()
local admin = client()
local screen
local serveur = F.sandbox({ resource = 'gf_screen', source = 3,
    exports = { gf_db = dofile('tests/lua/lib/visites.lua')({
        uid = function(src) return src == 3 and 90003 or src end,
        route = function(uid) return uid == 90003 and 3 or uid end,
    }), gf_core = {
        Peut = function(_, id, droit, sur)
            return id == 1 and droit == 'screen' and (not sur or sur == 3)
        end,
        Notify = function() end,
    } },
    globals = {
        RegisterCommand = function(nom, fn) if nom == 'screen' then screen = fn end end,
        GetPlayerName = function(id) return ({ [1] = 'Admin', [3] = 'Joueur' })[id] end,
        GetConvar = function() return '600' end,
        GetResourceState = function(nom) return nom == 'gf_db' and 'started' or 'stopped' end,
    },
})
serveur:load('server-data/resources/[sol]/gf_db/visites.lua')
for _, nom in ipairs({ 'config.lua', 'flux.lua', 'config_serveur.lua', 'server.lua' }) do serveur:load(base .. nom) end
local lu, accuses, images, active = 0, 0, 0, nil
local function distribuer()
    while lu < #serveur.sent do
        lu = lu + 1
        local msg = serveur.sent[lu]
        if msg.nom == 'gf_screen:captureStart' then
            assert(msg.cible == 3)
            active = msg.args[1]
        elseif msg.nom == 'gf_screen:viewStart' then
            assert(msg.cible == 1 and msg.args[1].target == 90003)
        end
        if msg.nom == 'gf_screen:ack' then accuses = accuses + 1 end
        if msg.nom == 'gf_screen:frame' then
            assert(msg.cible == 1 and msg.args[1] == serveur.env.Config.ForwardBps)
            admin:emit(msg.nom, msg.args[2])
            local recu = admin.nuiMessages[#admin.nuiMessages]
            assert(recu.type == 'frame' and recu.session == active.session and recu.revision == active.revision)
            assert(recu.preset == active.preset and recu.meta.armour == 35)
            assert(recu.frames[1].data == cleNui and recu.frames[3].data == 'EQAA')
            images = images + #recu.frames
        else
            local dest = msg.cible == 3 and cible or admin
            dest:emit(msg.nom, msg.args[1])
        end
    end
end
for n = 1, 600 do
    local i = (n - 1) % 30
    if i == 0 then
        if active then
            screen(1, {})
            distribuer()
            assert(admin.nuiMessages[#admin.nuiMessages].type == 'viewStop')
            assert(cible.nuiMessages[#cible.nuiMessages].type == 'captureStop')
        end
        screen(1, { '90003' })
    elseif i == 15 then
        screen(1, { '90003', 'ultra' })
    end
    distribuer()
    if n > 1 and i % 15 == 0 then
        serveur:emit('gf_screen:frame', monte[n - 1].p)
        assert(#serveur.sent == lu, 'ancien envoi relayé au démarrage suivant')
    end
    local lot = image(active.session, active.revision)
    local ts = (i % 15) * 100
    lot.frames[1].ts = ts
    lot.frames[2] = { ts = ts + 33, key = false, data = 'EQAA' }
    lot.frames[3] = { ts = ts + 67, key = false, data = 'EQAA' }
    assert(cible:nuiCall('frame', lot).ok)
    assert(#monte == n and monte[n].p.seq == i % 15 + 1)
    serveur:emit('gf_screen:frame', monte[n].p)
    distribuer()
    serveur:advance(100)
    cible:advance(100)
    admin:advance(100)
end
screen(1, {})
distribuer()
serveur:emit('gf_screen:frame', monte[#monte].p)
T.equal(#serveur.sent, lu, 'fin sans relance du dernier lot')
T.equal(accuses, 600, 'un accusé par lot sans fuite de crédit sur une minute')
T.equal(images, 1800, '30 images/s pendant 20 ouvertures et 20 changements de qualité')
T.equal(#cible.focusCalls + #cible.couches, 0, 'aucun vol de focus ni calque chez le joueur observé')
T.equal(#admin.focusCalls, 40, 'vingt ouvertures et fermetures chez le seul administrateur')
T.equal(#admin.couches, 40, 'aucun changement de calque au changement de qualité')
for n, focus in ipairs(admin.focusCalls) do
    T.check(focus[1] == (n % 2 == 1) and focus[2] == focus[1], 'clavier et souris équilibrés à chaque cycle')
end
do
    local cible, emis = client()
    start(cible, 80, 1)
    local test = image(80, 1, 22668) -- 17 001 octets, fin de fragment courte
    assert(cible:nuiCall('frame', test).ok)
    local brut = emis[1].p.frames[1].data
    local rempli = emis[1].p.complement or ''
    local cout = cible.env.GFScreenFlux.fragments(#brut)
    local fin = (#brut + #rempli) % cfg.FragmentBytes
    T.check(fin >= 1280 and fin <= cfg.FragmentBytes - cfg.EnvelopeBytes, 'dernier fragment assez rempli')
    T.equal(#rempli, 655, 'seul le complément nécessaire est envoyé')
    T.equal(#brut, 17001, 'aucune modification des octets VP8')
    T.equal(cible.env.GFScreenFlux.fragments(#brut + #rempli), cout, 'aucun fragment supplémentaire')
    T.equal(cout, 9, 'décompte des fragments réservé avant émission')
end

T.finish('screen client')
