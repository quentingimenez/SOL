-- =============================================================================
--  Tests de gf_stats/economie.lua : gains, multiplicateur, reprise, caisses.
--  Lancement : lua5.4 tests/lua/economie_test.lua
-- =============================================================================

local root = os.getenv('GF_ROOT') or '.'
local base = root .. '/server-data/resources/[sol]/'
dofile(base .. 'gf_stats/economie.lua')
local E = GFEconomie

local reussis, echecs = 0, 0
local function verifier(nom, fonction)
    local ok, erreur = pcall(fonction)
    if ok then reussis = reussis + 1 else echecs = echecs + 1 print(('ECHEC  %s : %s'):format(nom, tostring(erreur))) end
end

verifier('multiplicateur : x1 puis x1,5 à 1 h, x2 à 2 h, x2,5 à 3 h et au-delà', function()
    assert(select(2, E.palier(0)) == 1)
    assert(select(2, E.palier(3599)) == 1)
    assert(select(2, E.palier(3600)) == 1.5)
    assert(select(2, E.palier(7200)) == 2)
    assert(select(2, E.palier(10800)) == 2.5)
    assert(select(2, E.palier(99999)) == 2.5)
end)

verifier('état : prochain palier et début du palier courant', function()
    local e = E.etat(4000)
    assert(e.mult == 1.5 and e.tierStart == 3600 and e.nextAt == 7200 and e.nextMult == 2)
    local fin = E.etat(20000)
    assert(fin.mult == 2.5 and fin.nextAt == nil and fin.nextMult == nil)
end)

verifier('gain : base multipliée et arrondie, jamais négative', function()
    assert(E.gain(5, 1.5) == 8)
    assert(E.gain(500, 2.5) == 1250)
    assert(E.gain(0, 2) == 0 and E.gain(-10, 2) == 0)
end)

verifier('ordre de grandeur : environ 5 000 trèfles en une dizaine de victoires en attaque', function()
    local partie = E.GAINS.attack_win + 5 * E.GAINS.attack_kill
    local parties = math.ceil(5000 / partie)
    assert(parties >= 6 and parties <= 12, 'parties nécessaires au x1 : ' .. parties)
    assert(E.GAINS.redzone_kill < E.GAINS.attack_kill, 'les éliminations en redzone rapportent très peu')
end)

verifier('reprise : temps gardé si absence de 5 min au plus, sinon remis à zéro', function()
    assert(E.reprise({ cumul = 4000, deconnecteA = 1000 }, 1000 + 300) == 4000)
    assert(E.reprise({ cumul = 4000, deconnecteA = 1000 }, 1000 + 301) == 0)
    assert(E.reprise(nil, 1000) == 0)
end)

verifier('tirage : respecte les poids et reste dans la caisse', function()
    local caisse = { armes = { { id = 'a', poids = 75 }, { id = 'b', poids = 25 } } }
    assert(E.tirer(caisse, 0).id == 'a')
    assert(E.tirer(caisse, 0.74).id == 'a')
    assert(E.tirer(caisse, 0.75).id == 'b')
    assert(E.tirer(caisse, 0.999999).id == 'b')
    assert(E.tirer(caisse, 5).id == 'b' and E.tirer(caisse, -1).id == 'a', 'aléa hors bornes')
    assert(E.tirer({ armes = {{ id = 'a', poids = 0 }, { id = 'b', poids = 0 }} }, 0).id == 'b',
        'repli sur la dernière arme lorsque le poids total est nul')
    local c = E.chances(caisse)
    assert(c[1] == 75 and c[2] == 25)
end)

verifier('remboursement : moitié du prix pour une arme déjà possédée', function()
    assert(E.remboursement(1000) == 500 and E.remboursement(2500) == 1250)
end)

verifier('don admin : montant entier de 1 à 1 000 000, sinon refusé', function()
    assert(E.montantOffert(500) == 500 and E.montantOffert('250') == 250)
    assert(E.montantOffert(12.9) == 12, 'arrondi vers le bas')
    assert(E.montantOffert(1000000) == 1000000)
    assert(E.montantOffert(0) == nil and E.montantOffert(-5) == nil)
    assert(E.montantOffert(1000001) == nil and E.montantOffert('abc') == nil and E.montantOffert(nil) == nil)
end)

-- Caisses Armes et Voitures : contenu tiré du catalogue (aléatoire en attendant
-- un contenu choisi), rareté par catégorie, ouverture par 1 ou par 5.
verifier('caisses : deux caisses, armes et voitures, à 1 000 trèfles', function()
    assert(#E.CAISSES == 2)
    assert(E.caisse('armes').type == 'arme' and E.caisse('voitures').type == 'vehicule')
    assert(E.caisse('armes').prix == 1000 and E.caisse('voitures').prix == 1000)
    assert(E.caisse('inconnue') == nil)
end)

verifier('ouverture : par 1 ou par 5 seulement', function()
    assert(E.nombreOuvertures(1) == 1 and E.nombreOuvertures(5) == 5 and E.nombreOuvertures('5') == 5)
    assert(E.nombreOuvertures(2) == nil and E.nombreOuvertures(0) == nil and E.nombreOuvertures(nil) == nil)
end)

verifier('armes : catalogue avec départ et partage par famille', function()
    local catalogue = {
        { id = 'p1', name = 'WEAPON_P1', label = 'P1', category = 'Pistolet' },
        { id = 'p2', name = 'WEAPON_P2', label = 'P2', category = 'Pistolet' },
        { id = 'm1', name = 'WEAPON_M1', label = 'M1', category = 'Mitraillette' },
        { id = 'f1', name = 'WEAPON_F1', label = 'F1', category = "Fusil d'assaut" },
        { id = 's1', name = 'WEAPON_S1', label = 'S1', category = 'Précision' },
        { id = 'special', name = 'WEAPON_SP', label = 'Spé', category = 'Spéciale', rarete = 'mythique' },
    }
    local contenu = E.contenuArmes(catalogue)
    local parId = {}
    for _, item in ipairs(contenu) do parId[item.id] = item end
    assert(parId.special.poids == 5 and parId.special.rarete == 'mythique')
    assert(parId.p1.rarete == 'commun' and parId.m1.rarete == 'rare')
    assert(parId.f1.rarete == 'epique' and parId.s1.rarete == 'legendaire')
    -- Chaque rareté garde sa part, quel que soit le nombre d'armes : 2 pistolets
    -- se partagent la part commune, le fusil seul a toute la part épique.
    assert(math.abs(parId.p1.poids * 2 - parId.f1.poids * E.PARTS_ARMES.commun / E.PARTS_ARMES.epique) < 1e-6)
    local total = 0
    for _, item in ipairs(contenu) do total = total + item.poids end
    assert(total == 10000 and parId.special.poids / total == 0.0005)
    local couleurs = E.contenuArmes({ { id = 'x', famille = 'a' }, { id = 'y', famille = 'a' }, { id = 'z' } })
    assert(couleurs[1].poids + couleurs[2].poids == couleurs[3].poids)
    assert(parId.p1.label == 'P1' and parId.p1.name == 'WEAPON_P1' and parId.p1.kind == 'arme')
end)

verifier('voitures : seuls les véhicules marqués « caisse » entrent', function()
    local contenu = E.contenuVehicules({
        { model = 'base', label = 'Base' },
        { model = 'gt', label = 'GT', caisse = true },
        { model = 'hyper', label = 'Hyper', caisse = true, rarete = 'legendaire' },
    })
    assert(#contenu == 2 and contenu[1].id == 'gt' and contenu[1].kind == 'vehicule')
    assert(contenu[1].rarete == 'rare' and contenu[2].rarete == 'legendaire')
    assert(#E.contenuVehicules({}) == 0 and #E.contenuVehicules(nil) == 0)
end)

verifier('tirages : n résultats pris dans le contenu', function()
    local contenu = { { id = 'a', poids = 1 }, { id = 'b', poids = 1 } }
    local suite = { 0.1, 0.9, 0.4, 0.6, 0.0 }
    local i = 0
    local res = E.tirages(contenu, 5, function() i = i + 1 return suite[i] end)
    assert(#res == 5 and res[1].id == 'a' and res[2].id == 'b' and res[5].id == 'a')
    assert(#E.tirages({}, 5, math.random) == 0)
end)

verifier('tirages : une seule somme des poids pour cinq caisses', function()
    local lectures, aleas, contenu = 0, 0, {}
    local mt = { __index = function(_, k)
        if k == 'poids' then lectures = lectures + 1 return 1 end
    end }
    for i = 1, 300 do contenu[i] = setmetatable({ id = i }, mt) end
    local res = E.tirages(contenu, 5, function() aleas = aleas + 1 return 0 end)
    assert(aleas == 5 and #res == 5)
    for _, r in ipairs(res) do assert(r == contenu[1]) end
    assert(lectures == 305, 'lectures des poids : ' .. lectures)
end)

verifier('tirages : même ordre des soustractions et même départage aux bornes', function()
    local contenu = {{ poids = 1/3 }, { poids = 1/3 }, { poids = 1/3 }, { poids = 1 }}
    local aleas = { 0, 1/6, 1/3, 0.5, 1 }
    local i = 0
    local res = E.tirages(contenu, 5, function() i = i + 1 return aleas[i] end)
    for j, a in ipairs(aleas) do
        local seuil = math.min(a, 0.999999) * 2
        for _, item in ipairs(contenu) do
            seuil = seuil - item.poids
            if seuil < 0 then assert(res[j] == item) break end
        end
    end
end)

-- Boutique du lobby (v1) : catalogue déterministe servi par gf_stats, décision
-- d'achat pure. Le débit atomique reste dans boutique.lua.
verifier('boutique : six packs, ids uniques, prix entiers > 0, kinds valides', function()
    local packs = E.BOUTIQUE and E.BOUTIQUE.packs
    assert(type(packs) == 'table' and #packs == 6, 'six packs attendus')
    local vus, armes, vehicules, aVenir = {}, 0, 0, 0
    for _, pack in ipairs(packs) do
        assert(type(pack.id) == 'string' and #pack.id > 0, 'id manquant')
        assert(vus[pack.id] == nil, 'id en double : ' .. pack.id)
        vus[pack.id] = true
        assert(pack.kind == 'arme' or pack.kind == 'vehicule', 'kind invalide : ' .. tostring(pack.kind))
        if pack.kind == 'arme' then
            armes = armes + 1
            assert(type(pack.content.name) == 'string' and #pack.content.name > 0, 'content.name manquant pour ' .. pack.id)
        else
            vehicules = vehicules + 1
            assert(type(pack.content.model) == 'string' and #pack.content.model > 0, 'content.model manquant pour ' .. pack.id)
        end
        assert(math.type(pack.price) == 'integer' and pack.price > 0, 'prix non entier pour ' .. pack.id)
        assert(type(pack.label) == 'string' and #pack.label > 0, 'label manquant pour ' .. pack.id)
        assert(type(pack.description) == 'string' and #pack.description > 0, 'description manquante pour ' .. pack.id)
        if pack.soon then aVenir = aVenir + 1 end
    end
    assert(armes == 3 and vehicules == 3, 'trois armes et trois véhicules attendus')
    assert(aVenir == 1, 'un seul pack à venir attendu')
end)

verifier('boutique : prix arrêtés (armes 800/1500/600, véhicules 1000/3000/1200)', function()
    local armes, vehicules = {}, {}
    for _, pack in ipairs(E.BOUTIQUE.packs) do
        local cible = pack.kind == 'arme' and armes or vehicules
        cible[#cible + 1] = pack.price
    end
    table.sort(armes)
    table.sort(vehicules)
    assert(armes[1] == 600 and armes[2] == 800 and armes[3] == 1500, 'prix des armes non conformes')
    assert(vehicules[1] == 1000 and vehicules[2] == 1200 and vehicules[3] == 3000, 'prix des véhicules non conformes')
end)

verifier('boutique : packParId trouve chaque pack, nil sinon', function()
    for _, pack in ipairs(E.BOUTIQUE.packs) do
        assert(E.packParId(pack.id) == pack, 'pack introuvable : ' .. pack.id)
    end
    assert(E.packParId('pack_inconnu') == nil and E.packParId(nil) == nil)
end)

verifier('boutique : achat ok au prix exact, funds un coin en dessous', function()
    local pack = E.BOUTIQUE.packs[1]
    assert(E.achat(pack, pack.price, false) == 'ok', 'achat au prix exact refusé')
    assert(E.achat(pack, pack.price - 1, false) == 'funds', 'achat à un coin près accepté')
    assert(E.achat(pack, 0, false) == 'funds' and E.achat(pack, nil, false) == 'funds', 'solde nul ou inconnu accepté')
    assert(E.achat(pack, pack.price + 999999, false) == 'ok', 'solde confortable refusé')
end)

verifier('boutique : achat refusé si possédé, à venir ou inconnu', function()
    local pack = E.BOUTIQUE.packs[1]
    assert(E.achat(pack, pack.price, true) == 'owned', 'achat d\'un pack possédé accepté')
    local futur = nil
    for _, p in ipairs(E.BOUTIQUE.packs) do if p.soon then futur = p end end
    assert(futur, 'aucun pack à venir dans le catalogue')
    assert(E.achat(futur, math.huge, false) == 'soon', 'achat d\'un pack à venir accepté')
    assert(E.achat(futur, math.huge, true) == 'soon', 'à venir passe avant possédé')
    assert(E.achat(nil, math.huge, false) == 'unknown', 'pack inconnu accepté')
end)

print(('Économie : %d test(s) réussi(s), %d échec(s)'):format(reussis, echecs))
if echecs > 0 then os.exit(1) end
