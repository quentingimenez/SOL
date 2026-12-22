-- =============================================================================
--  Tests unitaires du module serveur pur gf_core/victimes.lua.
--  Lancement (depuis la racine du dépôt) : lua5.4 tests/lua/victimes_test.lua
--  Le handler complet est testé par core_weapon_damage_test.lua.
-- =============================================================================

package.path = (os.getenv('GF_ROOT') or '.') .. '/tests/lua/lib/?.lua;' .. package.path
local T = require('assert')

dofile((os.getenv('GF_ROOT') or '.') .. '/server-data/resources/[sol]/gf_core/victimes.lua')

local TIREUR = 1

-- Le joueur n a le ped 100 + n et l'identifiant réseau 1000 + n. `lectures`
-- compte les identifiants résolus : c'est le travail demandé au serveur.
local function natives(surcharges)
    local n = { lectures = 0 }
    function n.entite(netId)
        n.lectures = n.lectures + 1
        return netId >= 1000 and netId - 900 or 0
    end
    function n.existe(entite) return entite ~= 0 end
    function n.type() return 1 end
    function n.proprietaire(entite) return entite - 100 end
    function n.ped(src) return src + 100 end
    for cle, valeur in pairs(surcharges or {}) do n[cle] = valeur end
    return n
end

local function collecter(data, limite, n) return Victimes.collecter(data, limite or 16, TIREUR, n or natives()) end

-- Lecture complète : les victimes attendues, et aucune raison de refus.
local function attendre(nom, data, attendu, limite, n)
    local victimes, raison = collecter(data, limite, n)
    T.deepEqual(victimes, attendu, nom)
    T.equal(raison, nil, nom .. ' : lecture complète')
end

-- Lecture refusée : la raison attendue est renvoyée.
local function refuser(nom, data, raisonAttendue, limite, n)
    local _, raison = collecter(data, limite, n)
    T.equal(raison, raisonAttendue, nom .. ' : raison du refus')
end

-- ------------------------------------------------------------- formes de l'événement
attendre('hitGlobalId seul', { hitGlobalId = 1002 }, { 2 })
attendre('liste seule', { hitGlobalIds = { 1002, 1003 } }, { 2, 3 })
attendre('hitGlobalId à 0', { hitGlobalId = 0, hitGlobalIds = { 1002 } }, { 2 })
attendre('forme habituelle', { hitGlobalId = 1002, hitGlobalIds = { 1002 } }, { 2 })
attendre('hitGlobalId absent de la liste', { hitGlobalId = 1002, hitGlobalIds = { 1003 } }, { 2, 3 })
attendre('ordre de l\'événement gardé', { hitGlobalId = 1005, hitGlobalIds = { 1005, 1003, 1004 } }, { 5, 3, 4 })
attendre('rien', {}, {})
attendre('liste vide', { hitGlobalId = 0, hitGlobalIds = {} }, {})
attendre('zéros', { hitGlobalId = 0, hitGlobalIds = { 0, 0 } }, {})
attendre('zéro au milieu', { hitGlobalIds = { 1002, 0, 1003 } }, { 2, 3 })
attendre('arrêt au premier trou', { hitGlobalIds = { 1002, [3] = 1003 } }, { 2 })
-- Un flottant qui vaut un entier désigne cet entier : même joueur, pas de doublon.
attendre('flottant entier', { hitGlobalId = 1002.0, hitGlobalIds = { 1002.0, 1003.0 } }, { 2, 3 })
attendre('flottant et entier identiques', { hitGlobalId = 1002, hitGlobalIds = { 1002.0 } }, { 2 })

-- ------------------------------------------- identifiant qui n'est pas un entier
-- Une valeur qui n'est pas un entier n'est jamais ignorée : elle pourrait nommer
-- un joueur. La lecture s'arrête et l'événement entier est refusé.
for nom, valeur in pairs({
    chaine = '1002', booleen = true, table = { 1002 },
    fraction = 1002.5, nan = 0 / 0, infini = math.huge,
}) do
    refuser(nom .. ' en hitGlobalId', { hitGlobalId = valeur }, 'identifiant-invalide')
    refuser(nom .. ' dans la liste', { hitGlobalId = 1002, hitGlobalIds = { 1002, valeur, 1003 } }, 'identifiant-invalide')
end
for nom, valeur in pairs({ chaine = '1002', booleen = true, nombre = 7 }) do
    refuser(nom .. ' à la place de la liste', { hitGlobalId = 1002, hitGlobalIds = valeur }, 'identifiant-invalide')
end
do
    local n = natives()
    local victimes, raison = collecter({ hitGlobalIds = { 1002, 0 / 0, 1003 } }, 16, n)
    T.equal(raison, 'identifiant-invalide', 'NaN au milieu : refus')
    T.deepEqual(victimes, { 2 }, 'NaN au milieu : victimes lues avant')
    T.equal(n.lectures, 1, 'NaN au milieu : la suite n\'est pas lue')
end

-- ------------------------------------------------------------------------- doublons
attendre('doublons', { hitGlobalId = 1002, hitGlobalIds = { 1002, 1002, 1003, 1002, 1003 } }, { 2, 3 })
do
    local n = natives()
    attendre('doublon', { hitGlobalId = 1002, hitGlobalIds = { 1002, 1002 } }, { 2 }, 16, n)
    T.equal(n.lectures, 1, 'un identifiant répété n\'est lu qu\'une fois')
end

-- Sur un tir ordinaire, la cible figure aussi en tête de liste. Chaque
-- résultat reste indépendant, sans table de dédoublonnage par impact.
do
    local n = natives()
    local environnement = setmetatable({
        NetworkGetEntityFromNetworkId = n.entite,
        DoesEntityExist = n.existe,
        GetEntityType = n.type,
        NetworkGetEntityOwner = n.proprietaire,
        GetPlayerPed = n.ped,
    }, { __index = _G })
    local chemin = (os.getenv('GF_ROOT') or '.') .. '/server-data/resources/[sol]/gf_core/victimes.lua'
    assert(loadfile(chemin, 't', environnement))()
    local lire = environnement.Victimes.collecter
    local evenement = { hitGlobalId = 1002, hitGlobalIds = { 1002 } }
    local premier = lire(evenement, 16, TIREUR)
    local nombre = 4096
    collectgarbage('collect')
    collectgarbage('stop')
    local debut = collectgarbage('count')
    local somme = 0
    for _ = 1, nombre do somme = somme + lire(evenement, 16, TIREUR)[1] end
    local octets = (collectgarbage('count') - debut) * 1024 / nombre
    collectgarbage('restart')
    T.equal(somme, 2 * nombre, 'même victime résolue sur chaque tir')
    T.equal(n.lectures, nombre + 1, 'une résolution par impact sans réutiliser les entités')
    T.check(octets < 128, ('%.1f octets Lua alloués par impact simple'):format(octets))
    local suivant = lire({ hitGlobalId = 1003 }, 16, TIREUR)
    T.deepEqual(premier, { 2 }, 'une touche suivante ne remplace pas la liste précédente')
    T.deepEqual(suivant, { 3 }, 'une autre cible est résolue')
end

do
    local n = natives()
    local victimes, raison, nombre, inconnue = collecter({
        hitGlobalId = 0, hitGlobalIds = { 0, 1002, 1002.0, 5, 5, 1001, 1002, 1001, false, 1003 },
    }, 3, n)
    T.deepEqual(victimes, { 1, 2 }, 'cible unique puis liste mêlée, tireur replacé en tête')
    T.equal(raison, 'identifiant-invalide', 'false reste un identifiant invalide après les doublons')
    T.equal(nombre, 3, 'toutes les entités distinctes avant le refus, y compris celle sans joueur')
    T.equal(inconnue, true, 'le refus conserve la présence de la cible inconnue')
    T.equal(n.lectures, 3, 'arrêt avant la cible suivant la valeur invalide')
end

-- -------------------------------------------------------------- tireur touché
attendre('tireur en premier', { hitGlobalIds = { 1001, 1002 } }, { 1, 2 })
attendre('tireur en dernier', { hitGlobalIds = { 1002, 1003, 1001 } }, { 1, 2, 3 })
attendre('tireur seul', { hitGlobalId = 1001 }, { 1 })

-- ------------------------------------------------------ ce qui n'est pas un joueur
for nom, surcharge in pairs({
    ['entité inconnue'] = { entite = function() return 0 end },
    ['entité nil'] = { entite = function() return nil end, existe = function() error('native appelée avec nil') end },
    ['entité 0'] = { entite = function() return 0 end, existe = function() error('native appelée avec 0') end },
    ['entité disparue'] = { existe = function() return false end, type = function() error('entité disparue lue') end },
    ['objet'] = { type = function() return 3 end },
    ['véhicule'] = { type = function() return 2 end },
    ['PNJ d\'un joueur'] = { ped = function() return 999 end },
    ['sans propriétaire'] = { proprietaire = function() return 0 end, ped = function() return 102 end },
    ['propriétaire négatif'] = { proprietaire = function() return -1 end, ped = function() return 102 end },
    ['propriétaire nil'] = { proprietaire = function() return nil end },
}) do
    attendre(nom, { hitGlobalId = 1002 }, {}, 16, natives(surcharge))
end
attendre('objet puis joueur', { hitGlobalId = 1002, hitGlobalIds = { 1002, 1003 } }, { 3 }, 16, natives({
    type = function(entite) return entite == 102 and 3 or 1 end,
}))

-- --------------------------------------------------------------------------- limite
do
    local function suite(n)
        local ids = {}
        for i = 1, n do ids[i] = 1001 + i end
        return ids
    end
    attendre('juste à la limite', { hitGlobalId = 1002, hitGlobalIds = suite(3) }, { 2, 3, 4 }, 3)
    attendre('zéro hors limite', { hitGlobalId = 0, hitGlobalIds = { 0, 1002 } }, { 2 }, 1)
    attendre('doublons hors limite', { hitGlobalIds = { 1002, 1002, 1002, 1003 } }, { 2, 3 }, 2)

    local n = natives()
    local victimes, raison = collecter({ hitGlobalId = 1002, hitGlobalIds = suite(4) }, 3, n)
    T.equal(raison, 'trop-de-victimes', 'un de trop : refus')
    T.deepEqual(victimes, { 2, 3, 4 }, 'un de trop : victimes déjà lues')

    n = natives()
    victimes, raison = collecter({ hitGlobalIds = suite(255) }, 3, n)
    T.equal(raison, 'trop-de-victimes', 'liste énorme : refus')
    T.equal(#victimes, 3, 'liste énorme : arrêt à la limite')
    T.equal(n.lectures, 3, 'liste énorme : le serveur ne lit pas la suite')

    -- Les entités qui ne sont pas des joueurs comptent aussi : le travail est borné.
    n = natives({ type = function() return 3 end })
    victimes, raison = collecter({ hitGlobalIds = suite(4) }, 3, n)
    T.equal(raison, 'trop-de-victimes', 'objets en masse : refus')
    T.equal(#victimes, 0, 'objets en masse : aucune victime')

    victimes, raison = collecter({ hitGlobalId = 1002, hitGlobalIds = { 1003 } }, 1)
    T.equal(raison, 'trop-de-victimes', 'hitGlobalId compte dans la limite')
    T.deepEqual(victimes, { 2 }, 'hitGlobalId lu en premier')
    victimes, raison = collecter({ hitGlobalId = 1002 }, 0)
    T.equal(raison, 'trop-de-victimes', 'limite à zéro : hitGlobalId refusé')
    T.equal(#victimes, 0, 'limite à zéro : aucune victime')
end

-- ------------------------------------------------- propriété : rien n'est oublié (V5)
do
    local graine = 20261202
    math.randomseed(graine)
    for tour = 1, 500 do
        local ids, attendu, vus = {}, {}, {}
        for i = 1, math.random(0, 16) do
            local src = math.random(2, 20)
            ids[i] = math.random(4) == 1 and math.random(1, 50) or 1000 + src
            if ids[i] >= 1000 and not vus[src] then
                vus[src] = true
                attendu[#attendu + 1] = src
            end
        end
        local victimes, raison = collecter({ hitGlobalId = ids[1] or 0, hitGlobalIds = ids })
        if raison or table.concat(victimes, ',') ~= table.concat(attendu, ',') then
            T.check(false, ('graine %d tour %d : %s (%s) au lieu de %s'):format(
                graine, tour, table.concat(victimes, ','), tostring(raison), table.concat(attendu, ',')))
        end
    end
    T.check(true, '500 listes aléatoires')
end

-- ---------------------------------------------------- trier : décision pour un tir
-- Un refus propre à une victime ne touche qu'elle, sauf si aucune n'est permise
-- (annulé). Un refus du tir entier annule tout, même si toutes les victimes sont permises.
do
    local A, B = 2, 3
    local decision, permises, refusees, motif = Victimes.trier({ A, B }, TIREUR, {}, nil)
    T.equal(decision, 'laisser', 'tout permis : laissé tel quel')
    T.deepEqual(permises, { A, B }, 'tout permis : permises')
    T.equal(#refusees, 0, 'tout permis : aucune refusée')

    decision, permises, refusees, motif = Victimes.trier({ A, B }, TIREUR, { [B] = 'equipe' }, nil)
    T.equal(decision, 'mixte', 'une permise, une refusée : mixte')
    T.deepEqual(permises, { A }, 'mixte : la permise')
    T.deepEqual(refusees, { { victime = B, raison = 'equipe' } }, 'mixte : la refusée avec son motif')

    decision, permises, refusees, motif = Victimes.trier({ A, B }, TIREUR, { [A] = 'mode', [B] = 'protege' }, nil)
    T.equal(decision, 'annuler', 'aucune permise : annulé')
    T.equal(motif, 'mode', 'aucune permise : motif de la première')
    T.equal(#refusees, 2, 'aucune permise : les deux refusées')

    decision, permises, refusees, motif = Victimes.trier({ A, B }, TIREUR, {}, 'arme-hors-loadout')
    T.equal(decision, 'annuler', 'refus du tir : annulé même si tout est permis')
    T.equal(motif, 'arme-hors-loadout', 'refus du tir : son motif')

    decision, permises, refusees, motif = Victimes.trier({ A, B }, TIREUR, { [B] = 'equipe' }, 'cadence')
    T.equal(decision, 'annuler', 'refus du tir prime sur un mélange')
    T.equal(motif, 'cadence', 'refus du tir : motif du tir')

    decision, permises, refusees, motif = Victimes.trier({ B, A }, TIREUR, { [B] = 'mode' }, nil)
    T.equal(decision, 'mixte', 'ordre gardé : mixte')
    T.deepEqual(permises, { A }, 'ordre gardé : la permise')

    decision, permises, refusees, motif = Victimes.trier({}, TIREUR, {}, 'cadence')
    T.equal(decision, 'laisser', 'aucune victime joueur : laissé tel quel')
    T.equal(motif, nil, 'aucune victime joueur : aucun motif')

    -- Le tireur dans sa propre liste n'est jamais permis : il ne reçoit pas le dégât rendu.
    decision, permises = Victimes.trier({ TIREUR, A }, TIREUR, {}, nil)
    T.equal(decision, 'laisser', 'tireur et une victime : laissé tel quel')
    T.deepEqual(permises, { A }, 'tireur et une victime : le tireur n\'est pas permis')
    decision, permises = Victimes.trier({ TIREUR, A, B }, TIREUR, { [B] = 'equipe' }, nil)
    T.equal(decision, 'mixte', 'tireur, permise, refusée : mixte')
    T.deepEqual(permises, { A }, 'tireur, permise, refusée : seule A est permise')
    local decision2, _, _, motif2 = Victimes.trier({ TIREUR, B }, TIREUR, { [B] = 'equipe' }, nil)
    T.equal(decision2, 'annuler', 'tireur et refusée seulement : annulé')
    T.equal(motif2, 'equipe', 'tireur et refusée seulement : motif de la refusée')
end

-- ----------------------------- montant : dégât rendu à une victime permise d'un tir mêlé
-- Cas normal : weaponDamage positif, rendu tel quel, borné au plafond de l'arme ou à
-- degatMax (une touche mortelle annonce 484 à 730 ; 200 = vie et gilet pleins).
-- Exception (weaponDamage absent ou non valide) : le repli de l'arme, borné à degatMax.
do
    local REPLI, MAX = 30, 200
    T.equal(Victimes.montant(80, REPLI, nil, MAX), 80, 'weaponDamage positif : rendu tel quel')
    T.equal(Victimes.montant(41.9, REPLI, nil, MAX), 41, 'weaponDamage décimal : partie entière')
    T.equal(Victimes.montant(484, REPLI, nil, MAX), MAX, 'touche mortelle 484 : borné à degatMax')
    T.equal(Victimes.montant(572, REPLI, nil, MAX), MAX, 'touche mortelle 572 : borné à degatMax')
    T.equal(Victimes.montant(730, REPLI, nil, MAX), MAX, 'touche mortelle 730 : borné à degatMax')
    T.equal(Victimes.montant(5000, REPLI, nil, MAX), MAX, 'weaponDamage énorme : degatMax')
    T.equal(Victimes.montant(45, REPLI, 40, MAX), 40, 'plafond de l\'arme prime')
    T.equal(Victimes.montant(484, REPLI, 600, MAX), MAX, 'plafond au-dessus de degatMax : degatMax reste la borne')
    T.equal(Victimes.montant(0.4, REPLI, nil, MAX), 1, 'fraction positive : au moins 1')
    T.equal(Victimes.montant(0, REPLI, nil, MAX), REPLI, 'weaponDamage nul : repli de l\'arme')
    T.equal(Victimes.montant(nil, 128, nil, MAX), 128, 'weaponDamage absent : repli du fusil à pompe')
    T.equal(Victimes.montant(-5, REPLI, nil, MAX), REPLI, 'négatif : repli')
    T.equal(Victimes.montant(0 / 0, REPLI, nil, MAX), REPLI, 'NaN : repli')
    T.equal(Victimes.montant(math.huge, REPLI, nil, MAX), REPLI, 'infini : repli')
    T.equal(Victimes.montant('80', REPLI, nil, MAX), REPLI, 'texte : repli')
    T.equal(Victimes.montant(0, 320, nil, MAX), MAX, 'repli de fusil à pompe borné à degatMax')
    T.equal(math.type(Victimes.montant(41.9, REPLI, nil, MAX)), 'integer', 'résultat entier')
    T.equal(math.type(Victimes.montant(0, 30.0, nil, MAX)), 'integer', 'repli flottant : résultat entier')
end

-- Journal de la console : seuls les refus du tir (arme, dégât, cadence, identifiants)
-- s'écrivent ; les refus propres à une victime ne s'écrivent jamais (gf:hit les garde).
do
    local ecrits = { 'arme-interdite', 'arme-invalide', 'arme-hors-loadout', 'degat-invalide',
        'degat-plafond', 'cadence', 'identifiant-invalide', 'trop-de-victimes', 'distance', 'tireur-mort',
        'loadout-inconnu', 'poing-degat', 'poing-cadence' }
    for _, raison in ipairs(ecrits) do
        T.equal(Victimes.refusJournalise(raison), true, raison .. ' : écrit sur la console')
    end
    for _, raison in ipairs({ 'mode', 'protege', 'equipe', 'regle-mode', 'victime-inconnue' }) do
        T.equal(Victimes.refusJournalise(raison), false, raison .. ' : jamais écrit sur la console')
    end
    T.equal(Victimes.refusJournalise(nil), false, 'aucun motif : rien à écrire')
end

-- ------------------------------------------ cible que le serveur ne reconnaît pas
do
    -- Entité 102 : joueur 2. 110 : ped sans joueur. 120 : véhicule. 130 : supprimée.
    local n = natives({
        existe = function(entite) return entite ~= 130 end,
        type = function(entite) return entite == 120 and 2 or 1 end,
        ped = function(src) return src == 2 and 102 or 0 end,
    })
    local function lire(...)
        local victimes, raison, entites, inconnue = collecter({ hitGlobalIds = { ... } }, 16, n)
        return ('%d %s %d %s'):format(#victimes, tostring(raison), entites, tostring(inconnue))
    end
    T.equal(lire(1002), '1 nil 1 false', 'joueur reconnu')
    T.equal(lire(1020), '0 nil 1 false', 'véhicule : ne peut pas être un joueur')
    T.equal(lire(1010), '0 nil 1 true', 'ped sans joueur')
    T.equal(lire(1030), '0 nil 1 true', 'entité supprimée')
    T.equal(lire(5), '0 nil 1 true', 'identifiant sans entité')
    T.equal(lire(), '0 nil 0 false', 'aucune cible')
    T.equal(lire(0, 0), '0 nil 0 false', 'zéros : aucune cible')
    T.equal(lire(1010, 1002), '1 nil 2 true', 'inconnue en premier, gardée')
    T.equal(lire(1002, 1010), '1 nil 2 true', 'inconnue en second')
    T.equal(lire(1010, 1010, 1020), '0 nil 2 true', 'doublon compté une fois')

    local decision, permises, refusees, motif = Victimes.trier({ 2 }, TIREUR, {}, nil, 'victime-inconnue')
    T.equal(decision, 'mixte', 'joueur permis et inconnue : mêlé')
    T.deepEqual(permises, { 2 }, 'joueur permis et inconnue : permises')
    T.deepEqual(refusees, { { raison = 'victime-inconnue' } }, 'joueur permis et inconnue : refusées')
    T.equal(motif, nil, 'joueur permis et inconnue : sans motif')
    decision, permises, refusees, motif = Victimes.trier({ 2 }, TIREUR, { [2] = 'equipe' }, nil, 'victime-inconnue')
    T.equal(decision, 'annuler', 'coéquipier et inconnue : annulé')
    T.equal(motif, 'equipe', 'coéquipier et inconnue : motif du premier refus')
    T.equal(#refusees, 2, 'coéquipier et inconnue : deux refus')
    decision, _, _, motif = Victimes.trier({ TIREUR }, TIREUR, {}, nil, 'victime-inconnue')
    T.equal(decision, 'annuler', 'tireur et inconnue : annulé')
    T.equal(motif, 'victime-inconnue', 'tireur et inconnue : motif')
end

T.finish('gf_core victimes')
