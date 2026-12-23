-- Registre local à chaque ressource, rattaché à la visite du compte.
package.path = (os.getenv('GF_ROOT') or '.') .. '/tests/lua/lib/?.lua;' .. package.path
local T, F = require('assert'), require('fivem')
local visites = { { 'fivem:32', 'a', 4821 }, { 'fivem:79', 'b', 7842 } }
local db = require('comptes')({}, function(route)
    if visites[route] then return table.unpack(visites[route]) end
end)
local sb = F.sandbox({ exports = { gf_db = db } })
sb:load('server-data/resources/[sol]/gf_db/visites.lua')
local V = sb.env.GfVisites
local a, b = V.lire(1), V.lire(2)
T.check(a and b and a ~= b and a.presente() and b.presente(), 'deux visites distinctes')
T.check(a == V.lire(1) and a == V.chercher(4821), 'même objet, les actions restent sur la visite')
T.check(a.route == 1 and a.uid == 4821 and a.compte == 'fivem:32', 'identifiants séparés')
T.check(not V.chercher(1) and not V.chercher(false) and not V.chercher(-1), 'pas de repli sur la route')
T.check(not V.lire(0) and not V.lire(nil) and not V.lire(1.5), 'seules les routes joueur sont admises')
local session = db.Session
db.Session = function() error('essai de redémarrage') end
T.check(not V.lire(1) and not a.presente() and not V.chercher(4821), 'indisponibilité sans accès')
db.Session = session
T.check(a.presente() and a == V.lire(1), 'retour de la visite confirmée')
visites[1][2] = 'c'
T.check(not a.presente(), 'jeton remplacé')
local c = V.lire(1)
T.check(c ~= a and c.presente(), 'nouvelle visite du même compte')
visites[2] = { 'fivem:32', 'd', 4821 }
local d = V.lire(2)
T.check(not c.presente() and not b.presente() and d.presente(), 'les deux anciennes références sont retirées')
T.check(not V.contact(1) and V.contact(2) == d, 'la seule route de transport est à jour')
V.oublier(1)
T.check(d.presente(), 'un départ tardif sur un autre numéro ne retire pas le compte')
V.oublier(2)
T.check(not d.presente() and not V.contact(2), 'le départ invalide les opérations en attente')
for _, ligne in ipairs({ { 'license:ab', 'secret', 1 }, { 'fivem:012', 'a', 12 },
    { 'fivem:12', '', 12 }, { 'fivem:12', 'a', -2 }, { 'fivem:12', 'a', 4294967296 } }) do
    db.Session = function() return table.unpack(ligne) end
    T.check(not V.lire(1), 'triplet invalide')
end
for _, cas in ipairs({ 'présence', 'sortie', 'nom absent', 'autre compte', 'identifiants ambigus', 'natif en panne' }) do
    local contact = { 'fivem:32', 'avant', 4821 }
    local registre = require('comptes')({}, function()
        if contact then return table.unpack(contact) end
    end)
    local test = F.sandbox({ exports = { gf_db = registre }, globals = {
        GetPlayerName = function() if cas ~= 'nom absent' then return 'Présent' end end,
        GetPlayerIdentifiers = function()
            if cas == 'sortie' then return {} end
            if cas == 'autre compte' then return {'fivem:33'} end
            if cas == 'identifiants ambigus' then return {'fivem:32','fivem:33'} end
            if cas == 'natif en panne' then error('indisponible') end
            return {'license:abc','fivem:32'}
        end,
    } })
    test:load('server-data/resources/[sol]/gf_db/visites.lua')
    local w, retraits = test.env.GfVisites, 0
    w.auRetrait(function() retraits = retraits + 1 end)
    local v = w.lire(1)
    test:emit('onResourceStop', 'gf_db')
    contact = nil
    w.depart(1)
    test:advance(1)
    T.check(not v.presente() and not w.lire(1), 'pas de droit sans le registre, ' .. cas)
    if cas == 'présence' then
        contact = { 'fivem:32', 'après', 4821 }
        local nouvelle, avant = w.rouvrir(1, 'fivem:32', 'après')
        T.check(avant == v and nouvelle.presente() and retraits == 0, 'ancienne présence préservée pendant la reprise')
        contact = nil
        w.depart(1)
        test:advance(1)
    end
    T.check(retraits == 1 and not w.contact(1), 'une seule suppression, ' .. cas)
end

-- Libérer un service peut déplacer son invité puis rendre la main à une
-- autre ressource. La demande suspendue ne doit pas écraser le dernier titulaire.
for _, cas in ipairs({ 'identique', 'commande', 'autre visite', 'autre compte', 'parti', 'changement de route' }) do
    local ids = { {'fivem:32', 'a', 4821}, {'fivem:79', 'b', 7842} }
    local registre = require('comptes')({}, function(route)
        if ids[route] then return table.unpack(ids[route]) end
    end)
    local test = F.sandbox({exports = { gf_db = registre }})
    test:load('server-data/resources/[sol]/gf_db/visites.lua')
    local w, retraits = test.env.GfVisites, {}
    local ancien = w.lire(1)
    w.lire(2)
    w.auRetrait(function(v)
        retraits[v] = (retraits[v] or 0) + 1
        if v == ancien then coroutine.yield() end
    end)
    local route = cas == 'changement de route' and 2 or 1
    ids[1] = nil
    ids[route] = {'fivem:32', 'c', 4821}
    local resultat
    local lecture = cas == 'commande' and w.commencer or w.lire
    local co = coroutine.create(function() resultat = lecture(route) end)
    assert(coroutine.resume(co))
    assert(coroutine.status(co) == 'suspended')
    if cas == 'parti' then ids[route] = nil
    elseif cas == 'autre visite' then ids[route][2] = 'd'
    elseif cas ~= 'identique' and cas ~= 'commande' then ids[route] = {'fivem:81', 'nouveau', 4931} end
    local arrive = w.lire(route)
    assert(coroutine.resume(co))
    T.check(coroutine.status(co) == 'dead', 'un seul retrait de l’ancienne visite, ' .. cas)
    T.equal(retraits[ancien], 1, 'au plus un retrait, ' .. cas)
    T.check(w.contact(route) == arrive and (not arrive or (arrive.presente() and not retraits[arrive])),
        'le dernier occupant reste valide, ' .. cas)
    T.check(cas == 'identique' and resultat == arrive or cas ~= 'identique' and not resultat,
        'le retour ne livre que la visite demandée, ' .. cas)
    if cas == 'commande' then T.equal(w.commencer(route), arrive, 'la commande suivante reste possible') end
end

-- Pendant le tick de confirmation d'un départ tardif, la vérification
-- peut échouer alors que le registre connaît toujours la bonne visite.
for _, departReel in ipairs({ false, true }) do
    local compte = { 'fivem:32', 'retour', 4821, true }
    local registre = require('comptes')({}, function()
        if compte then return table.unpack(compte) end
    end)
    local test = F.sandbox({exports = { gf_db = registre }})
    test:load('server-data/resources/[sol]/gf_db/visites.lua')
    local w, retraits = test.env.GfVisites, 0
    w.auRetrait(function() retraits = retraits + 1 end)
    local v = w.lire(1)
    w.depart(1)
    local meme = registre.MemeSession
    registre.MemeSession = function() error('coupure brève') end
    if departReel then compte = nil end
    test:advance(1)
    T.check(not v.presente(), 'aucun usage pendant la coupure')
    registre.MemeSession = meme
    T.equal(retraits, departReel and 1 or 0, 'nettoyage limité à la vraie sortie')
    T.equal(v.presente(), not departReel, 'le registre tranche la présence après coupure')
end

T.finish('Visites des ressources')
