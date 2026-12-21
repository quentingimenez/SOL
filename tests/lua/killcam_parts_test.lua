-- =============================================================================
--  gf_killcam - morceaux de clip vidéo (parts.lua) : découpage, validation et
--  rassemblement par index. Module pur, partagé par le serveur et le client.
--  Lancement (racine du dépôt) : lua5.4 tests/lua/killcam_parts_test.lua
--  GF_ROOT = racine du dépôt si le script est lancé depuis ailleurs.
-- =============================================================================

local RACINE = os.getenv('GF_ROOT') or '.'
package.path = RACINE .. '/tests/lua/lib/?.lua;' .. package.path

local F = require('fivem')
local T = require('assert')

local RESSOURCE = 'server-data/resources/[sol]/gf_killcam/'

local sb = F.sandbox({ resource = 'gf_killcam' })
sb:load(RESSOURCE .. 'parts.lua')
local P = sb.env.GFKillcamParts
if type(P) ~= 'table' then
    T.check(false, 'GFKillcamParts absent de parts.lua')
    T.finish('killcam parts')
end

local PARTIE = 65536
local MAX = 32
local META = { durationMs = 8000, killerId = 2, admin = false }

-- ---------------------------------------------------------------- split
T.deepEqual(P.split('abcdefgh', 3), { 'abc', 'def', 'gh' }, 'split : morceaux de 3, reste en dernier')
T.deepEqual(P.split('abcdef', 3), { 'abc', 'def' }, 'split : multiple exact')
T.deepEqual(P.split('abc', 3), { 'abc' }, 'split : taille exacte, un seul morceau')
T.deepEqual(P.split('ab', 3), { 'ab' }, 'split : chaine plus courte que la taille')
T.equal(#P.split(string.rep('A', PARTIE), PARTIE), 1, 'split : 65536 caractères tiennent en un morceau')
T.equal(#P.split(string.rep('A', PARTIE + 1), PARTIE), 2, 'split : 65537 caractères font deux morceaux')

T.equal(P.split('', 3), nil, 'split : chaîne vide refusée')
T.equal(P.split(nil, 3), nil, 'split : chaîne absente refusée')
T.equal(P.split(42, 3), nil, 'split : nombre refusé')
T.equal(P.split('abc', 0), nil, 'split : taille nulle refusée')
T.equal(P.split('abc', -2), nil, 'split : taille négative refusée')
T.equal(P.split('abc', 2.5), nil, 'split : taille non entière refusée')
T.equal(P.split('abc', '2'), nil, 'split : taille en chaîne refusée')
T.equal(P.split('abc', nil), nil, 'split : taille absente refusée')

do
    local grand = string.rep('\x1a\x45\xdf\xa3\0\255+=', 20000)
    local morceaux = P.split(grand, PARTIE)
    T.equal(#morceaux, 3, 'split : 160000 caractères en 3 morceaux')
    T.equal(#morceaux[1], PARTIE, 'split : premier morceau plein')
    T.equal(#morceaux[3], 160000 - 2 * PARTIE, 'split : dernier morceau = reste')
    T.equal(table.concat(morceaux), grand, 'split : la concaténation redonne la chaîne')
end

-- ---------------------------------------------------------------- WebM
local magie = '\x1a\x45\xdf\xa3'
if type(P.webm) == 'function' then
    T.equal(P.webm(magie), true, 'signature complète')
    T.equal(P.webm(magie .. '\0\255'), true, 'le binaire garde les octets nuls')
    T.equal(P.webm('GkXfoA=='), false, 'ancien transport texte refusé')
    T.equal(P.webm(magie:sub(1, 3)), false, 'signature tronquée')
    T.equal(P.webm(magie:sub(1, 3) .. '\0'), false, 'quatrième octet invalide')
    T.equal(P.webm(''), false, 'vide')
    T.equal(P.webm(55), false, 'type incorrect')
    T.equal(P.webm(nil), false, 'aucune donnée')
else
    T.check(false, 'validation WebM absente')
end

-- ---------------------------------------------------------------- valide
T.equal(P.valide(1, 1, magie, MAX, PARTIE), true, 'valide : morceau minimal accepté')
T.equal(P.valide(32, 32, string.rep('A', PARTIE), MAX, PARTIE), true,
    'valide : dernier index possible, morceau plein')
T.equal(P.valide(2.0, 3, magie, MAX, PARTIE), true, 'valide : index entier exprimé en flottant accepté')
T.equal(P.valide(1, 1, magie .. '\0\255/==', MAX, PARTIE), true, 'valide : charge binaire acceptée')

local refus = {
    { 'index nul', 0, 1, magie },
    { 'index au-delà du total', 2, 1, magie },
    { 'index non entier', 1.5, 2, magie },
    { 'index en chaîne', '1', 1, magie },
    { 'index absent', nil, 1, magie },
    { 'total nul', 1, 0, magie },
    { 'total au-delà de MaxParts', 1, 33, magie },
    { 'total non entier', 1, 2.5, magie },
    { 'données vides', 1, 1, '' },
    { 'données absentes', 1, 1, nil },
    { 'données non chaîne', 1, 1, 42 },
    { 'données trop longues', 1, 1, string.rep('A', PARTIE + 1) },
    { 'longueur négative', 0, -1, magie },
    { 'index NaN', 0/0, 1, magie },
    { 'total infini', 1, math.huge, magie },
    { 'table', 1, 1, {} },
}
for _, cas in ipairs(refus) do
    T.equal(P.valide(cas[2], cas[3], cas[4], MAX, PARTIE), false, 'valide refuse : ' .. cas[1])
end
T.equal(P.valide(1, 1, magie, nil, PARTIE), false, 'valide : MaxParts absent, refusé (fermé par défaut)')
T.equal(P.valide(1, 1, magie, MAX, nil), false, 'valide : PartBytes absent, refusé (fermé par défaut)')

-- ---------------------------------------------------------------- assembleur
-- Arrivée dans l'ordre : complet au dernier morceau, concaténé, meta du morceau 1.
do
    local a = P.assembleur()
    T.equal(a:recevoir(0, 'k1-abc', 1, 3, 'AAA', META), nil, 'assemblage : morceau 1 seul, pas complet')
    T.equal(a:recevoir(10, 'k1-abc', 2, 3, 'BBB'), nil, 'assemblage : morceau 2 seul, pas complet')
    local clip = a:recevoir(20, 'k1-abc', 3, 3, 'CC')
    T.check(clip ~= nil, 'assemblage : complet au dernier morceau')
    T.equal(clip and clip.data, 'AAABBBCC', 'assemblage : concaténation dans l ordre des index')
    T.equal(clip and clip.id, 'k1-abc', 'assemblage : id conservé')
    T.deepEqual(clip and clip.meta, META, 'assemblage : meta du morceau 1')
    T.equal(a:encours(), false, 'assemblage : rien en cours après complétion')
end

-- Arrivée désordonnée : le rassemblement se fait quel que soit l'ordre.
do
    local a = P.assembleur()
    T.equal(a:recevoir(0, 'k2-abc', 3, 3, 'CC'), nil, 'ordre : morceau 3 arrive en premier')
    T.equal(a:recevoir(0, 'k2-abc', 2, 3, 'BB'), nil, 'ordre : morceau 2 ensuite')
    local clip = a:recevoir(0, 'k2-abc', 1, 3, 'AA', META)
    T.equal(clip and clip.data, 'AABBCC', 'ordre : rassemblement quel que soit l ordre d arrivée')
end

-- La meta n'est prise que sur le morceau 1 : un autre morceau porteur de meta ne suffit pas.
do
    local a = P.assembleur()
    T.equal(a:recevoir(0, 'k3-abc', 2, 2, 'BB', { durationMs = 1 }), nil,
        'meta : morceau 2 porteur d une meta seul, pas complet')
    T.equal(a:recevoir(0, 'k3-abc', 1, 2, 'AA'), nil, 'meta : pas de clip sans la meta du morceau 1')
end

-- Doublon d'index : ignoré, sans double comptage.
do
    local a = P.assembleur()
    a:recevoir(0, 'k4-abc', 1, 2, 'AA', META)
    T.equal(a:recevoir(0, 'k4-abc', 1, 2, 'XX', META), nil, 'doublon : morceau 1 répété ignoré')
    local clip = a:recevoir(0, 'k4-abc', 2, 2, 'BB')
    T.equal(clip and clip.data, 'AABB', 'doublon : le premier morceau est gardé')
end

-- Total incohérent pour un même id : morceau ignoré, le clip d'origine reste.
do
    local a = P.assembleur()
    a:recevoir(0, 'k5-abc', 1, 2, 'AA', META)
    T.equal(a:recevoir(0, 'k5-abc', 2, 3, 'BB'), nil, 'total : morceau annonçant un autre total ignoré')
    local clip = a:recevoir(0, 'k5-abc', 2, 2, 'BB')
    T.equal(clip and clip.data, 'AABB', 'total : le clip d origine se complète')
end

-- Un nouvel id remplace le clip en cours ; le reste de l'ancien ne se complète plus.
do
    local a = P.assembleur()
    a:recevoir(0, 'k6-aaa', 1, 2, 'AA', META)
    local clip = a:recevoir(5, 'k6-bbb', 1, 1, 'BB', META)
    T.equal(clip and clip.id, 'k6-bbb', 'remplacement : un nouvel id remplace le clip en cours')
    T.equal(a:recevoir(6, 'k6-aaa', 2, 2, 'AA2'), nil, 'remplacement : le reste de l ancien clip ne se complète pas')
end

-- Délai de 15 s depuis le premier morceau : 15 s pile acceptées, au-delà jetées.
do
    local a = P.assembleur()
    a:recevoir(0, 'k7-abc', 1, 2, 'AA', META)
    local clip = a:recevoir(15000, 'k7-abc', 2, 2, 'BB')
    T.equal(clip and clip.data, 'AABB', 'délai : 15 s pile acceptées')
end
do
    local a = P.assembleur()
    a:recevoir(0, 'k8-abc', 1, 2, 'AA', META)
    T.equal(a:recevoir(15001, 'k8-abc', 2, 2, 'BB'), nil, 'délai : au-delà de 15 s, clip jeté')
    T.equal(a:encours(), false, 'délai : aucun clip en cours après expiration')
    T.equal(a:recevoir(15002, 'k8-abc', 1, 2, 'AA', META), nil,
        'délai : les morceaux tardifs ne ressuscitent pas le clip expiré')
end
do
    local court = P.assembleur({ delaiMs = 100 })
    court:recevoir(0, 'k8-court', 1, 2, 'AA', META)
    T.equal(court:recevoir(101, 'k8-court', 2, 2, 'BB'), nil, 'délai : delaiMs passé à l assembleur respecté')
end

-- Abandon : seul le clip de l'id annoncé est jeté ; ses morceaux tardifs restent ignorés.
do
    local a = P.assembleur()
    a:recevoir(0, 'k9-abc', 1, 2, 'AA', META)
    T.equal(a:abandonner('autre-id'), false, 'abandon : autre id, rien à jeter')
    T.equal(a:encours(), true, 'abandon : clip d un autre id conservé')
    T.equal(a:abandonner('k9-abc'), true, 'abandon : clip en cours jeté')
    T.equal(a:encours(), false, 'abandon : plus rien en cours')
    T.equal(a:recevoir(1, 'k9-abc', 2, 2, 'BB'), nil, 'abandon : morceaux tardifs de l id abandonné ignorés')
end

-- Arguments invalides : jamais de clip ouvert.
do
    local a = P.assembleur()
    T.equal(a:recevoir(0, 'a b', 1, 1, 'AA', META), nil, 'arguments : id avec espace refusé')
    T.equal(a:recevoir(0, '', 1, 1, 'AA', META), nil, 'arguments : id vide refusé')
    T.equal(a:recevoir(0, 42, 1, 1, 'AA', META), nil, 'arguments : id nombre refusé')
    T.equal(a:recevoir(0, string.rep('k', 49), 1, 1, 'AA', META), nil, 'arguments : id de 49 caractères refusé')
    T.equal(a:recevoir(0, 'k10-abc', 0, 1, 'AA', META), nil, 'arguments : index nul refusé')
    T.equal(a:recevoir(0, 'k10-abc', 2, 1, 'AA', META), nil, 'arguments : index au-delà du total refusé')
    T.equal(a:recevoir(0, 'k10-abc', 1.5, 2, 'AA', META), nil, 'arguments : index non entier refusé')
    T.equal(a:recevoir(0, 'k10-abc', 1, 0, 'AA', META), nil, 'arguments : total nul refusé')
    T.equal(a:recevoir(0, 'k10-abc', 1, 1, '', META), nil, 'arguments : données vides refusées')
    T.equal(a:recevoir(0, 'k10-abc', 1, 1, nil, META), nil, 'arguments : données absentes refusées')
    T.equal(a:encours(), false, 'arguments : aucun clip ouvert par des arguments invalides')
end

-- Tous les octets peuvent apparaître sur le réseau, dans n'importe quel ordre.
do
    local octets = {}
    for i = 0, 255 do octets[#octets + 1] = string.char(i) end
    for taille = 5, 37 do
        local data = magie .. table.concat(octets)
        local ordre = P.split(data, taille)
        local a = P.assembleur({ maxParts = 60, partBytes = taille, maxBytes = #data })
        local clip
        for i = #ordre, 1, -1 do
            clip = a:recevoir(i, 'k-test', i, #ordre, ordre[i], i == 1 and META or nil)
        end
        T.equal(clip and clip.data, data, 'intégrité binaire avec une découpe à ' .. taille .. ' octets')
    end
    local a = P.assembleur({ maxBytes = 5 })
    a:recevoir(0, 'k-test', 2, 2, '\0\255')
    T.equal(a:recevoir(1, 'k-test', 1, 2, magie, META), nil, 'dépassement du plafond cumulé')
    T.equal(a:encours(), false, 'dépassement libère les morceaux')
end

T.finish('killcam parts')
