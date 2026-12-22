-- Comparaison indépendante du Base64 utilisé pour transporter les images VP8.
package.path = (os.getenv('GF_ROOT') or '.') .. '/tests/lua/lib/?.lua;' .. package.path
local T = require('assert')
local F = require('fivem')
local base = 'server-data/resources/[sol]/gf_screen/'

-- Compter les morceaux construits pour un flux, sans chronométrage en CI.
-- Les paires de deux caractères déjà mises en cache ne sont pas des créations.
local compte
local function concat(t, sep, debut, fin)
    if compte then
        for i = debut or 1, fin or #t do
            if #t[i] > 2 then compte.blocs = compte.blocs + 1 end
        end
    end
    return table.concat(t, sep, debut, fin)
end
local function compter(fn)
    return function(...)
        if compte then
            compte.appels = compte.appels + 1
            if fn == string.pack then compte.triplets = compte.triplets + select('#', ...) - 1 end
        end
        return fn(...)
    end
end
local sb = F.sandbox({ resource = 'gf_screen', globals = {
    table = setmetatable({ concat = concat }, { __index = table }),
    string = setmetatable({ char = compter(string.char), pack = compter(string.pack) }, { __index = string }),
} })
for _, nom in ipairs({ 'config.lua', 'flux.lua', 'base64.lua' }) do sb:load(base .. nom) end
local flux, cfg = sb.env.GFScreenFlux, sb.env.Config
local alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/'
local max = cfg.MaxFrameBytes
local limite = ((max + 2) // 3) * 4

-- Référence par accumulation des chiffres en base 256 et en base 64.
-- Les bits de bourrage résiduels du dernier chiffre sont ignorés au décodage.
local function convertir(s, entree, sortie, lire, ecrire)
    local acc, bits, morceaux = 0, 0, {}
    for i = 1, #s do
        acc = acc * 2 ^ entree + lire(s, i)
        bits = bits + entree
        while bits >= sortie do
            bits = bits - sortie
            morceaux[#morceaux + 1] = ecrire(acc // 2 ^ bits)
            acc = acc % 2 ^ bits
        end
    end
    if entree == 8 and bits > 0 then morceaux[#morceaux + 1] = ecrire(acc * 2 ^ (sortie - bits)) end
    return table.concat(morceaux)
end
local function encoder(s)
    local texte = convertir(s, 8, 6, string.byte, function(v) return alphabet:sub(v + 1, v + 1) end)
    return texte .. ('='):rep((-#texte) % 4)
end
local function decoder(s)
    if #s == 0 or #s > limite or #s % 4 ~= 0 then return nil end
    local chiffres, fin = s:match('^([A-Za-z0-9+/]+)(=*)$')
    if not chiffres or #fin > 2 then return nil end
    return convertir(chiffres, 6, 8, function(t, i)
        return alphabet:find(t:sub(i, i), 1, true) - 1
    end, string.char)
end

local function comparer(brut)
    local texte = encoder(brut)
    assert(flux.encoder(brut) == texte, 'encodage de ' .. #brut .. ' octets')
    assert(flux.decoder(texte) == (brut ~= '' and brut or nil), 'décodage de ' .. #brut .. ' octets')
    return texte
end
local function verifier(s)
    assert(flux.decoder(s) == decoder(s), 'acceptation ou décodage différent sur ' .. #s .. ' caractères')
end

math.randomseed(20261222)
local function alea(n)
    local t = {}
    for i = 1, n do t[i] = string.char(math.random(0, 255)) end
    return table.concat(t)
end
local long = '\1' .. alea(max + 3)
for _, taille in ipairs({ 0, 1, 2, 3, 4, 5, 6, 7, 45, 93, 192, 384, 768, 1536, 3072, 8333, max }) do
    for n = math.max(0, taille - 3), taille + 1 do comparer(long:sub(1, n)) end
end
T.equal(flux.decoder('//=='), '\255', 'quatre bits de bourrage non nuls tolérés')
T.equal(flux.decoder('///='), '\255\255', 'deux bits de bourrage non nuls tolérés')
T.equal(flux.decoder(encoder(long:sub(1, max + 2))), nil, 'premier groupe au-delà du plafond arrondi')
local excedent = encoder(long:sub(1, max + 1))
T.equal(#excedent, limite, 'dernier groupe encore autorisé au décodage')
T.equal(flux.valider({ { ts = 0, key = false, data = excedent } }, flux.decoder), nil,
    'la validation du lot reste responsable du plafond binaire')

-- Chaque octet possible aux quatre positions, au milieu et à la fin.
for _, texte in ipairs({ 'AAAA', 'AA==', 'AAA=', 'AAAAAA==', 'AAAAAAA=' }) do
    for i = 1, #texte do
        for octet = 0, 255 do
            verifier(texte:sub(1, i - 1) .. string.char(octet) .. texte:sub(i + 1))
        end
    end
end
for _ = 1, 500 do
    local texte = comparer(alea(math.random(1, 2000)))
    local pos = math.random(1, #texte)
    verifier(texte:sub(1, pos - 1) .. alea(math.random(0, 5)) .. texte:sub(pos + 1))
end
for _, texte in ipairs({ '', '====', 'A===', 'AA=A', 'AA==AAA=', 'AA\nA', ' A==', 'AAAA====',
    ('A'):rep(1022) .. '==AAAA', ('A'):rep(2047) .. '=AAA=', ('A'):rep(limite - 1) .. '!' }) do
    verifier(texte)
end

-- Une seconde d'Ultra simulée avec une clé et 29 images intercalaires.
local fps, octets = cfg.Presets.ultra.fps, cfg.Presets.ultra.bitrate // 8
local cle = octets // 5
local reste = octets - cle
local brut, texte, groupes = {}, {}, 0
for i = 1, fps do
    local taille = i == 1 and cle or reste * (i - 1) // (fps - 1) - reste * (i - 2) // (fps - 1)
    brut[i] = long:sub(i, i + taille - 1)
    texte[i] = flux.encoder(brut[i])
    groupes = groupes + #texte[i] // 4
end
for _, sens in ipairs({ 'encoder', 'decoder' }) do
    compte = { blocs = 0, appels = 0, triplets = 0 }
    for i = 1, fps do
        if sens == 'encoder' then assert(flux.encoder(brut[i]) == texte[i])
        else assert(flux.decoder(texte[i]) == brut[i]) end
    end
    local plafond = octets // 256 + fps
    T.check(compte.blocs <= plafond, sens .. ' morceaux par seconde ' .. compte.blocs .. ' > ' .. plafond)
    T.check(compte.appels <= plafond, sens .. ' constructions binaires par seconde ' .. compte.appels .. ' > ' .. plafond)
    if sens == 'decoder' then
        -- string.pack ignore les arguments en trop, mais les copier sur la pile
        -- à chaque fin d'image gaspille le travail du dernier bloc incomplet.
        T.check(compte.triplets <= groupes, 'triplets transmis en trop ' .. (compte.triplets - groupes))
    end
    compte = nil
end

T.finish('Base64 du direct')
