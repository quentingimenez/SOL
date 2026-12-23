-- Réaffectations sans départ préalable, puis signaux du moteur en retard.
-- L'ancien occupant ne touche ni à la durée, ni aux reçus, ni à la cadence.
local root = os.getenv('GF_ROOT') or '.'
package.path = root .. '/tests/lua/lib/?.lua;' .. package.path
local T, modele = require('assert'), require('reglements')

local function ouvrir(ancien)
    local s, temps = modele.serveur(), 100000
    s.sb.env.os = setmetatable({time = function() return temps end}, {__index=os})
    function s:avancer(secondes)
        temps = temps + secondes
        self.sb:advance(secondes * 1000)
    end
    if ancien ~= 'sans contact' then
        if ancien == 'autre compte' then s.id, s.uid = modele.B, 99 end
        s.visite = 'avant'
        s:envoyer('playerJoining')
        s:avancer(13)
    end
    s.id, s.visite, s.uid = modele.A, 'après', 71
    s.reaffectee = ancien == 'sans contact'
    s:envoyer('playerJoining')
    return s
end

local function retard(s)
    s:envoyer('playerDropped')
    s.sb:advance(1)
end

for _, cas in ipairs({ 'même compte', 'autre compte', 'sans contact' }) do
    local s = ouvrir(cas)
    local temps = cas == 'même compte' and 13 or 0
    s:avancer(3599 - temps)
    retard(s)
    s:avancer(2)
    s:envoyer('gf_stats:economy')
    local info = s:dernier('economy') or {}
    T.equal(info.mult, 1.5, 'multiplicateur après un ancien départ, ' .. cas)
    T.equal(info.active, 3601, 'durée après un ancien départ, ' .. cas)
    T.equal(info.balance, s.etat.trefles, 'bon solde ' .. cas)
    local cadence = s.sb.env.GFReglement.cadence()
    T.check(not cadence(7, 'demande'), 'première action autorisée')
    retard(s)
    T.check(cadence(7, 'demande'), 'délai maintenu pour la même visite, ' .. cas)
    s:avancer(1)
    T.check(not cadence(7, 'demande'), 'action autorisée après le délai')
    s:envoyer('gf_stats:openCrate', 'armes', 5)
    local _, numero = s:dernier('crateResult')
    T.check(numero and s.etat.recus.caisse, 'résultat de la visite en attente')
    retard(s)
    s:envoyer('gf_stats:confirmerRecu', numero)
    T.check(not s.etat.recus.caisse, 'preuve conservée après le signal tardif, ' .. cas)
    T.equal(#s.etat.ouvertures, 5, 'pas de second paiement')
end

for _, pause in ipairs({ 25, 301 }) do
    local s = ouvrir('autre compte')
    s:avancer(123)
    s:envoyer('gf_stats:openCrate', 'armes', 5)
    local _, numero = s:dernier('crateResult')
    s:envoyer('playerDropped')
    s.id = nil
    s.sb:advance(1)
    s:avancer(pause)
    s.id, s.visite = modele.A, 'retour'
    s:envoyer('playerJoining')
    s:envoyer('gf_stats:confirmerRecu', numero)
    T.check(s.etat.recus.caisse, 'pas de confirmation avant réception par la nouvelle visite')
    s:avancer(3)
    s:envoyer('gf_stats:economy')
    local etat = s:dernier('economy') or {}
    T.equal(etat.active, pause < 300 and 126 or 3, 'vraie interruption de ' .. pause .. ' secondes')
    s:envoyer('gf_stats:confirmerRecu', numero)
    T.check(not s.etat.recus.caisse, 'reprise confirmée pour la visite actuelle')
end

do
    local s = ouvrir('autre compte')
    s:avancer(17)
    s:envoyer('onResourceStop', 'gf_db')
    s.sb.env.GetPlayerIdentifiers = function() return {modele.A} end
    s.id = nil
    retard(s)
    s:avancer(5)
    s.id, s.visite = modele.A, 'reprise'
    s:envoyer('gf_db:sessionRouverte', 7, s.id, s.visite)
    s:avancer(10)
    s:envoyer('gf_stats:economy')
    T.equal((s:dernier('economy') or {}).active, 32, 'présence continue pendant la réouverture')
end

do
    local s = ouvrir('autre compte')
    s:envoyer('gf_stats:openCrate', 'armes', 5)
    local _, numero = s:dernier('crateResult')
    local ancien = s.sb.env.GFReglement.visite(7)
    s.visite = 'renouvelée'
    s:envoyer('gf_db:sessionRouverte', 7, s.id, s.visite)
    s:envoyer('gf_stats:confirmerRecu', numero)
    T.check(s.etat.recus.caisse and not s.sb.env.GFReglement.actuelle(ancien),
        'ancien acquittement refusé après renouvellement')
    local messages = #s.sb.sent
    s:envoyer('gf_stats:economy')
    local _, nouveau = s:dernier('crateResult')
    T.check(#s.sb.sent >= messages + 2 and nouveau == numero, 'reçu présenté à nouveau après la reprise')
    s:envoyer('gf_stats:confirmerRecu', nouveau)
    T.check(not s.etat.recus.caisse and #s.etat.ouvertures == 5, 'une seule livraison')
end

-- Le solde est attaché au compte. La consultation et les notifications
-- appartiennent uniquement à la visite qui les a demandées.
for _, cas in ipairs({ 'don', 'caisse', 'boutique' }) do
    local s, retours = ouvrir('autre compte'), {}
    local boutique = cas == 'boutique'
    local genre = boutique and 'boutique' or 'economy'
    local ox = s.sb.env.exports.oxmysql
    local don, co
    function ox:scalar(_, params, suite)
        assert(params[1] == modele.A)
        retours[#retours + 1] = suite
    end
    if cas == 'don' then
        function ox:execute(_, params, suite)
            assert(params[1] == modele.A)
            don = suite
        end
        s.sb.provided.OffrirTrefles({71}, 100, function() end)
        assert(don)
    else
        s.apres = function(q)
            if q:find(boutique and 'UPDATE gf_coins' or 'UPDATE gf_trefles', 1, true) then coroutine.yield() end
        end
        co = coroutine.create(function()
            if boutique then s:envoyer('gf_stats:buyPack', 'scarh')
            else s:envoyer('gf_stats:openCrate', 'armes', 5) end
        end)
        assert(coroutine.resume(co))
        assert(coroutine.status(co) == 'suspended')
        s:avancer(9)
    end
    s.visite = 'reconnexion'
    s:envoyer('playerJoining')
    s:envoyer('gf_stats:' .. genre)
    assert(#retours == 1)
    if don then don({affectedRows = 1}) else s:avancer(2) end
    retours[1](500)
    if retours[2] then retours[2](600) end
    if co then
        assert(coroutine.resume(co))
        T.equal(s.annulations, 1, cas .. ' annulée après perte de la visite')
    end
    T.equal((s:dernier(genre) or {}).balance, 600, cas .. ' solde relu après le retour tardif')
    T.equal(#s.sb.sent, 1, cas .. ' une seule réponse à la nouvelle consultation')
    T.equal(#retours, 2, cas .. ' une seule relecture')
    T.equal(#s.messages, 0, cas .. ' sans notification de la visite précédente')
end

T.finish('Économie et départs différés')
