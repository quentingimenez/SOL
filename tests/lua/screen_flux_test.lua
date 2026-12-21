-- Le budget testé est celui du dépôt, y compris le vrai calcul de la killcam.
local root = os.getenv('GF_ROOT') or '.'
package.path = root .. '/tests/lua/lib/?.lua;' .. package.path
local F = require('fivem')
local T = require('assert')
local sol = 'server-data/resources/[sol]/'
local screen = F.sandbox({ resource = 'gf_screen' })
local clip = F.sandbox({ resource = 'gf_killcam' })
screen:load(sol .. 'gf_screen/config.lua')
screen:load(sol .. 'gf_screen/config_serveur.lua')
clip:load(sol .. 'gf_killcam/config.lua')
clip:load(sol .. 'gf_killcam/debit.lua')
local cfg = screen.env.Config
local video = clip.env.Config.Video
local debit = clip.env.GFKillcamDebit
local fichier = assert(io.open(root .. '/server-data/server.cfg'))
local rate = assert(tonumber(fichier:read('*a'):match('set rateLimiter_latentEventFlood_rate (%d+)')))
fichier:close()

-- La pause de FXServer est tronquée à la milliseconde, même à débit élevé.
local function paquets(bps)
    return 1000 / math.max(1, math.floor(1000 / (bps / debit.OCTETS_FRAGMENT)))
end

local function cumul(limite, bps)
    return paquets(bps) + paquets(debit.sur(limite, video.UploadBps))
end

local somme = cumul(rate, cfg.UploadBps)
T.check(somme < rate, ('direct et killcam simultanés : %.1f fragments/s, limite %d'):format(somme, rate))
for _, nom in ipairs({ cfg.DefaultPreset, 'ultra' }) do
    local p = cfg.Presets[nom]
    T.check(p.width >= video.Width and p.fps >= video.Fps, nom .. ' : au moins la cadence et la largeur de la killcam')
end
screen:load(sol .. 'gf_screen/flux.lua')
local flux = screen.env.GFScreenFlux
T.equal(flux.debit(rate), 409400, '600 fragments/s : pause de 5 ms, 200 fragments/s au plus')
T.equal(flux.debit(150), 102350, 'limite FiveM par défaut : 50 fragments/s')
for _, mauvais in ipairs({ 0, -1, 0/0, math.huge, 'six cents', false }) do
    T.equal(flux.debit(mauvais), flux.debit(150), 'limite illisible : repli sûr')
end
T.equal(flux.debit(nil), flux.debit(150), 'convar absente')
for limite = 10, 2000 do
    local bps = flux.debit(limite)
    assert(bps <= cfg.UploadBps and bps > 0 and math.type(bps) == 'integer', limite)
    assert(paquets(bps) <= limite / 3 + 1e-8 and cumul(limite, bps) < limite, limite)
end
T.check(cfg.Presets.ultra.bitrate >= video.Bitrate, 'ultra vise le débit VP8 de la killcam')
T.check(cfg.Presets.ultra.bitrate <= cfg.UploadBps * 5, 'le débit vidéo garde trois bits par octet pour les pointes')
T.equal(cfg.MaxFrameChars, 173992, 'limite des pages en base64 pour la fenêtre de 130496 octets')
T.equal(flux.dureeMs(64, cfg.UploadBps), cfg.MaxWaitMs, 'une pleine fenêtre représente 320 ms')
T.equal(flux.fragments(1), 1, 'un petit lot tient dans un fragment')
T.equal(flux.fragments(2047 - 512), 1, 'frontière avec les en-têtes')
T.equal(flux.fragments(2048 - 512), 2, 'le fragment incomplet compte aussi')
T.equal(flux.fragments(cfg.MaxFrameBytes), 64, 'un lot au plus dans la fenêtre en vol')

-- Parcourir toutes les tailles admises, y compris les frontières exactes.
-- Le remplissage améliore la régularité des gros envois sans dépenser
-- un fragment de plus ni rogner sur la place de l'enveloppe.
for octets = 1, cfg.MaxFrameBytes do
    local n = flux.complement(octets)
    local total = octets + n
    assert(n >= 0 and n < cfg.FragmentBytes and total <= cfg.MaxFrameBytes, octets)
    assert(flux.fragments(total) == flux.fragments(octets), octets)
    if flux.fragments(octets) == 1 then
        assert(n == 0, octets)
    else
        local fin = total % cfg.FragmentBytes
        assert(fin >= 1280 and fin <= cfg.FragmentBytes - cfg.EnvelopeBytes, octets)
        assert(n == 0 or fin == 1280, octets)
    end
end
T.equal(flux.complement(8 * cfg.FragmentBytes - cfg.EnvelopeBytes), 0, 'huit fragments pleins sans surcoût')
T.equal(flux.complement(13310), 252, 'clé de démarrage retardée sur sept fragments')
T.equal(flux.complement(6342), 1079, 'petit delta retardé sur quatre fragments')
T.equal(flux.complement(1536), 1791, 'limite des deux fragments')
T.equal(flux.complement(800), 0, 'pas de remplissage pour un seul fragment')
T.equal(flux.complement(8 * cfg.FragmentBytes - cfg.EnvelopeBytes + 1), 1791, 'premier lot à neuf fragments')
T.equal(flux.complement(cfg.MaxFrameBytes), 0, 'lot plein sans remplissage')
T.equal(flux.complement(8 * cfg.FragmentBytes + 1500), 0, 'fin déjà suffisante sans champ additionnel')

local cle = '\16\0\0\157\1\42\0\5\208\2'
local delta = '\17\0\0'
local function image(ts, texte)
    return { ts = ts, key = ts == 0, data = texte or (ts == 0 and cle or delta) }
end
local function taille(lot)
    local _, n = flux.valider(lot)
    return n
end
T.equal(taille({ image(0), image(33, delta .. '\0'), image(67, delta .. '\255') }), 18, 'poids binaire')
local plein = cle .. ('A'):rep(cfg.MaxFrameBytes - #cle)
T.equal(taille({ image(0, plein) }), cfg.MaxFrameBytes, 'lot plein')
for _, invalide in ipairs({
    false, {}, { 1 }, { image(0), image(0) }, { image(2), image(1) },
    { [2] = image(0) }, { image(0), autre = true }, { image(0), image(1), image(2), image(3) },
    { image(-1) }, { image(0.1) }, { image(math.huge) }, { image('0') }, { image(0/0) },
    { { ts = 0, key = 1, data = 'AA==' } }, { { ts = 0, key = false, data = {} } },
    { { ts = 0, key = false, data = 1 } }, { { ts = 0, key = false } },
    { image(0, '') }, { image(0, 'AAAAA') }, { image(0, '==xx') }, { image(0, '123!') },
    { image(0, delta) }, { image(1, cle) }, { image(0, cle:sub(1, 9)) }, { image(0, plein .. 'x') },
    { image(0, plein), image(1) }, { image(0, cle:sub(1, 6) .. string.pack('<I2I2', 1281, 720)) },
    { image(0, cle:sub(1, 6) .. string.pack('<I2I2', 1280, 4097)) }, { image(600001) },
}) do
    T.equal(flux.valider(invalide), nil, 'lot invalide refusé')
    T.equal(taille(invalide), nil, 'un refus ne renvoie pas de volume partiel')
end
local danger = image(0)
danger.extra = ('x'):rep(cfg.MaxFrameBytes + 1)
local nettoye = flux.valider({ danger })
T.deepEqual(nettoye, { image(0) }, 'aucun champ arbitraire transmis à la visionneuse')
local r = flux.reserve(1000, 30, cfg.UploadBps)
for _ = 1, 64 do
    local _, confirmer = flux.accepter(r, 1000, 1, 1)
    assert(confirmer)
end
local transmettre, confirmer = flux.accepter(r, 1000, 1, 1)
T.equal(transmettre, false, 'pas de relais sans crédit d’accusé')
T.equal(confirmer, false, 'pas de réponse à un dépassement du plafond des accusés')
local _, reconstitue = flux.accepter(r, 1016, 1, 1)
T.equal(reconstitue, true, 'un nouveau crédit après 16 ms')

screen:load(sol .. 'gf_screen/base64.lua')
T.equal(flux.decoder(('A'):rep(cfg.MaxFrameChars + 8)), nil, 'surplus de base64 bien formé rejeté avant décodage')
for brut, b64 in pairs({ f = 'Zg==', fo = 'Zm8=', foo = 'Zm9v', foob = 'Zm9vYg==', fooba = 'Zm9vYmE=',
    foobar = 'Zm9vYmFy', ['\255\254\0'] = '//4A', ['\251\255'] = '+/8=' }) do
    T.equal(flux.encoder(brut), b64, 'encodage pour la page admin')
    T.equal(flux.decoder(b64), brut, 'décodage sans altération')
end
for _, mauvais in ipairs({ '', 'AAAAA', '==xx', '123!', 'A==B', 'x===', 'AA==AAAA', 'AA=A', 'AA?A', 'AAAA====' }) do
    T.equal(flux.decoder(mauvais), nil, 'base64 invalide refusé')
end

-- Toutes les valeurs possibles d'octets, les trois cas de bourrage et des
-- données arbitraires reproductibles, y compris les zéros en milieu de chaîne.
math.randomseed(24122026)
local octets = {}
for i = 0, 255 do octets[#octets + 1] = string.char(i) end
for i = 1, 300 do
    octets[math.random(1, #octets)] = string.char(math.random(0, 255))
    local texte = table.concat(octets)
    assert(flux.decoder(flux.encoder(texte)) == texte)
    local nul = math.random(1, #texte)
    assert(flux.decoder(texte:sub(1, nul - 1) .. '\0' .. texte:sub(nul + 1)) == nil)
    octets[#octets + 1] = string.char(i % 256)
end
T.check(flux.decoder(flux.encoder(plein)) == plein, 'lot maximal sans corruption')
print(('Direct + killcam : %.1f fragments/s sur %d, avant retransmissions'):format(somme, rate))
T.finish('screen flux')
