-- Les vrais événements serveur sont testés avec un moteur transactionnel en mémoire.
-- Une coupure avant commit annule toutes les mutations. Une perte de la réponse
-- après commit laisse les écritures et le reçu disponibles pour la reprise.
local root = os.getenv('GF_ROOT') or '.'
package.path = root .. '/tests/lua/lib/?.lua;' .. package.path
local modele = require('reglements')
local A, B, copie, serveur = modele.A, modele.B, modele.copie, modele.serveur

local function caisse(s) s:envoyer('gf_stats:openCrate', 'armes', 5) end
local function pack(s) s:envoyer('gf_stats:buyPack', 'scarh') end
local function premium(s) s:envoyer('gf_pass:buyPremium') end
local function gain(s) s:envoyer('gf_pass:claim', 1, 'free') end
local function arme(s) s:envoyer('gf_pass:claim', 4, 'free') end
local function vehicule(s) s:envoyer('gf_pass:claim', 20, 'free') end

local function intact(s)
    local d = s.etat
    assert(d.trefles == 10000 and d.coins == 2000 and d.premium == 0 and not next(d.recus))
    assert(not next(d.armes) and not next(d.auto) and #d.ouvertures == 0 and #d.achats == 0 and #d.gains == 0)
    assert(#s.casier == 0)
end

do
    local compte = serveur()
    compte.indisponible = 'gf_vehicles'
    vehicule(compte)
    intact(compte)
    assert(compte:dernier('error') and not compte:dernier('claim'), 'pas de véhicule sans catalogue actif')
end
do
    local compte = serveur()
    local stats = compte.sb.env.exports.gf_stats
    local enregistrer = stats.EnregistrerRecu
    stats.EnregistrerRecu = function(...)
        local accord = enregistrer(...)
        compte.visite = 'autre'
        return accord
    end
    pack(compte)
    assert(compte.etat.recus.boutique and not compte:dernier('boutiqueResult'), 'visite changée au signal du reçu')
end

do
    local compte = serveur()
    pack(compte)
    local _, numero = compte:dernier('boutiqueResult')
    assert(not compte.sb.provided.EnregistrerRecu(7, A, 'precedent', 'boutiqueResult', numero + 100))
    compte:envoyer('gf_stats:confirmerRecu', numero)
    assert(not compte.etat.recus.boutique, 'un ancien signal ne remplace pas le reçu actif')
end
for _, panne in ipairs({ 'exception', 'inconnu', 'aucune_ligne' }) do
    local compte = serveur()
    pack(compte)
    local _, numero = compte:dernier('boutiqueResult')
    local update = compte.sb.env.MySQL.update
    local initial = update.await
    update.await = function()
        if panne == 'exception' then error('indisponible') end
        if panne == 'aucune_ligne' then return 0 end
    end
    compte:envoyer('gf_stats:confirmerRecu', numero)
    assert(compte.etat.recus.boutique)
    update.await = initial
    compte:envoyer('gf_stats:confirmerRecu', numero)
    assert(not compte.etat.recus.boutique, 'confirmation répétable après ' .. panne)
end
do
    local compte = serveur()
    compte.sb.env.exports.gf_core.GetWeaponCatalog = function() compte.visite = 'b' return {} end
    compte:envoyer('gf_stats:crates')
    assert(not compte:dernier('crates'), 'catalogue de caisses après reconnexion')
    compte.sb.env.exports.gf_db.Route = function() error('arrêt') end
    assert(not compte.sb.env.GFReglement.parUid(71), 'annuaire en cours de redémarrage')
end

do
    local compte = serveur()
    caisse(compte)
    local _, premier = compte:dernier('crateResult')
    local update = compte.sb.env.MySQL.update
    local initial = update.await
    local appels = 0
    update.await = function(...)
        appels = appels + 1
        if appels == 1 then
            compte:envoyer('gf_stats:confirmerRecu', premier)
            coroutine.yield()
        end
        return initial(...)
    end
    local co = coroutine.create(function() compte:envoyer('gf_stats:confirmerRecu', premier) end)
    assert(coroutine.resume(co))
    assert(appels == 1, 'deux confirmations simultanées sont regroupées')
    compte.sb:advance(10001)
    compte:envoyer('gf_stats:confirmerRecu', premier)
    assert(appels == 2 and not compte.etat.recus.caisse, 'la tentative muette peut être reprise')
    caisse(compte)
    local _, second = compte:dernier('crateResult')
    assert(second > premier and compte.etat.recus.caisse)
    assert(coroutine.resume(co))
    assert(not compte.sb.provided.EnregistrerRecu(7, A, compte.visite, 'crateResult', premier))
    compte:envoyer('gf_stats:confirmerRecu', second)
    assert(not compte.etat.recus.caisse, 'la réponse du premier reçu ne retire pas la preuve du second')
end

-- Une lecture de reprise peut aboutir après l'acquittement et l'achat
-- suivant, même si ce dernier a lui aussi été confirmé entre-temps.
for _, famille in ipairs({ 'caisse', 'pass' }) do
    local compte = serveur()
    local R = compte.sb.env.GFReglement
    local v = R.visite(7)
    if famille == 'caisse' then caisse(compte) else premium(compte) end
    local genre = famille == 'caisse' and 'crateResult' or 'premium'
    local recu = assert(compte.etat.recus[famille])
    local function reprendre()
        local contenu = copie(compte.sb.env.json.decode(recu.resultat))
        contenu.numero, contenu.reprise = recu.id, true
        R.envoyer(v, contenu)
    end
    local n = #compte.sb.sent
    reprendre()
    assert(#compte.sb.sent == n + 1, 'reprise avant confirmation')
    compte:envoyer('gf_stats:confirmerRecu', recu.id)
    compte.sb:advance(1000)
    if famille == 'caisse' then caisse(compte) else gain(compte) end
    local suivant = assert(compte.etat.recus[famille])
    assert(suivant.id > recu.id and compte:dernier(genre))
    n = #compte.sb.sent
    reprendre()
    assert(#compte.sb.sent == n, 'ancien résultat refusé après le paiement suivant de la famille ' .. famille)
    compte:envoyer('gf_stats:confirmerRecu', suivant.id)
    assert(not compte.etat.recus[famille])
    reprendre()
    assert(#compte.sb.sent == n, 'ancien résultat refusé après le second acquittement')
end

local passages = 0
for _, cas in ipairs({
    { caisse, 'crateResult', 'caisse' }, { pack, 'boutiqueResult', 'boutique' },
    { premium, 'premium', 'pass' }, { gain, 'claim', 'pass' }, { arme, 'claim', 'pass' }, { vehicule, 'claim', 'pass' },
}) do
    local action, genre, famille = table.unpack(cas)
    local temoin = serveur()
    action(temoin)
    local charge, numero = temoin:dernier(genre)
    assert(numero and charge and charge.ok ~= false, 'réponse et reçu après validation : ' .. genre)
    local d = temoin.etat
    assert(d.recus[famille].id == numero)
    if action == caisse then
        assert(d.trefles == 7000 and #d.ouvertures == 5 and d.armes.scarh == 'crate')
        assert(charge.refund == 2000 and #charge.items == 5)
    elseif action == pack then
        assert(d.coins == 500 and d.armes.scarh == 'boutique' and #d.achats == 1 and charge.balance == 500)
    elseif action == premium then
        assert(d.trefles == 5000 and d.premium == 1)
    else
        assert(#d.gains == 1)
        if action == gain then assert(d.trefles == 10100)
        elseif action == arme then assert(d.armes.scarh == 'pass')
        else assert(d.auto.keyhawk == 'pass') end
    end
    for i, q in ipairs(temoin.historique) do
        -- Coupure à chacune des instructions SQL, puis réattribution du numéro
        -- de transport à un autre compte ou à une autre visite du même compte.
        local interrompu = serveur()
        interrompu.coupure = i
        action(interrompu)
        intact(interrompu)
        local retour = interrompu:dernier(genre)
        assert(not retour or retour.ok == false, 'aucune annonce après échec ' .. q)
        for _, compte in ipairs({ A, B }) do
            local parti = serveur()
            parti.apres = function()
                if #parti.historique == i then parti.id, parti.visite, parti.uid = compte, 'remplacement', 82 end
            end
            action(parti)
            intact(parti)
            assert(#parti.sb.sent == 0 and #parti.messages == 0, 'aucune fuite après ' .. q)
        end
        passages = passages + 3
    end
    local tardif = serveur()
    tardif.commit = function()
        tardif.sb:advance(10001)
        tardif.id, tardif.visite, tardif.uid = B, 'remplacement', 82
    end
    action(tardif)
    assert(tardif.etat.recus[famille] and (not tardif:dernier(genre) or tardif:dernier(genre).ok == false))
    local avant = copie(tardif.etat)
    tardif.id, tardif.visite, tardif.uid = A, 'reconnexion', 71
    tardif.commit = nil
    tardif.demarrer()
    action(tardif)
    local reprise, recu = tardif:dernier(genre)
    assert(reprise and recu == numero and reprise.ok ~= false, 'la reprise conserve le premier reçu')
    assert(tardif.etat.coins == avant.coins and tardif.etat.trefles == avant.trefles)
    assert(#tardif.etat.gains == #avant.gains and #tardif.etat.ouvertures == #avant.ouvertures)
    tardif.id = B
    tardif:envoyer('gf_stats:confirmerRecu', numero)
    assert(tardif.etat.recus[famille], 'seul le titulaire peut acquitter')
    tardif.id = A
    tardif:envoyer('gf_stats:confirmerRecu', numero)
    assert(not tardif.etat.recus[famille])
end

for _, fragment in ipairs({ 'spent -', 'INSERT INTO gf_crate_openings', 'UPDATE gf_reglements' }) do
    local s = serveur()
    s.zero = fragment
    caisse(s)
    intact(s)
    assert(not s:dernier('crateResult') and s:dernier('error'))
end
do
    local compte = serveur()
    pack(compte)
    compte.sb:advance(1000)
    compte:envoyer('gf_stats:buyPack', 'autre')
    assert(compte:dernier('error') and compte:dernier('boutiqueResult').id == 'scarh', 'le pack précédent est signalé')
    assert(#compte.etat.achats == 1, 'aucune nouvelle vente implicite')
end
local s = serveur()
s.apres = function() s.sb:advance(10001) end
caisse(s)
intact(s)
assert(s:dernier('error') and not s:dernier('crateResult'))
s.apres = nil
caisse(s)
assert(s.etat.trefles == 7000, 'verrou libéré au délai')
-- Le reçu reprend la vente initiale sans réécrire un solde historique
-- ni accepter implicitement une ouverture d'une autre famille.
do
    local compte = serveur()
    pack(compte)
    compte.etat.coins = 1900
    compte.visite = 'reconnexion'
    compte.demarrer()
    compte:envoyer('gf_stats:economy')
    local retour, numero = compte:dernier('boutiqueResult')
    assert(retour and retour.reprise and retour.balance == 1900 and numero == 1, 'reprise sur le solde courant')
end
do
    local compte = serveur()
    caisse(compte)
    compte.sb:advance(500)
    compte:envoyer('gf_stats:openCrate', 'voitures', 1)
    assert(compte:dernier('error'), 'la demande différente doit être recommencée')
    assert(#compte.etat.ouvertures == 5 and compte.etat.trefles == 7000)
    assert(compte:dernier('crateResult').crate == 'armes')
end
print(('Règlements atomiques et reprise après %d interruptions validés'):format(passages))

do
    local compte = serveur()
    compte:envoyer('gf_stats:economy')
    assert(compte:dernier('economy').balance == 10000)
    compte.commit = function() error('réponse au commit perdue') end
    premium(compte)
    assert(compte.etat.trefles == 5000 and not compte:dernier('premium'))
    compte.commit = nil
    compte.sb:advance(501)
    compte:envoyer('gf_stats:economy')
    assert(compte:dernier('economy').balance == 5000, 'le solde doit être relu après un commit indéterminé')
    assert(compte:dernier('premium').reprise, 'le reçu doit être recherché à nouveau')
end
do
    local compte = serveur()
    pack(compte)
    compte.demarrer()
    local lire = compte.sb.env.MySQL.query.await
    compte.sb.env.MySQL.query.await = function() error('lecture interrompue') end
    compte:envoyer('gf_stats:economy')
    compte.sb.env.MySQL.query.await = lire
    compte.sb:advance(6000)
    compte:envoyer('gf_stats:economy')
    assert(compte:dernier('boutiqueResult').reprise, 'reprise relancée après une erreur de lecture')
end
do
    local compte = serveur()
    local avant, numero
    compte.avantCommit = function()
        compte.sb:advance(11000)
        compte:envoyer('gf_stats:economy')
        avant, numero = compte:dernier('boutiqueResult')
    end
    pack(compte)
    assert(avant and not avant.ok and not numero, 'seul le délai est annoncé avant la validation')
    assert(compte:dernier('boutiqueResult') == avant, 'aucune réponse directe après le délai')
    compte.sb:advance(501)
    compte:envoyer('gf_stats:economy')
    local recu = compte:dernier('boutiqueResult')
    assert(recu and recu.reprise, 'la validation tardive réarme la lecture')
    assert(compte.etat.coins == 500 and #compte.etat.achats == 1)
end
