-- =============================================================================
--  gf_stats - ÉCONOMIE : règles pures des trèfles (sans natif FiveM)
--  Gains, multiplicateur selon le temps de jeu, caisses, boutique et tirage.
--  Testé par tests/lua/economie_test.lua ; utilisé par trefles.lua et boutique.lua.
-- =============================================================================

GFEconomie = {}

-- Gains de base (avant multiplicateur). Ordre de grandeur voulu : environ
-- 5 000 trèfles en une dizaine de parties d'attaque gagnées au multiplicateur
-- x1, en quatre ou cinq au multiplicateur x2,5.
GFEconomie.GAINS = {
    redzone_kill = 5,    -- élimination en redzone
    redzone_win = 200,   -- redzone gagnée (premier du classement)
    attack_kill = 20,    -- élimination en attaque de zone
    attack_win = 500,    -- partie d'attaque de zone gagnée
}

-- Une victoire ne rapporte que face à au moins un autre joueur.
GFEconomie.MIN_JOUEURS_VICTOIRE = 2

-- Multiplicateur selon le temps de jeu continu (secondes).
GFEconomie.PALIERS = {
    { depuis = 0, mult = 1 },
    { depuis = 3600, mult = 1.5 },
    { depuis = 7200, mult = 2 },
    { depuis = 10800, mult = 2.5 },
}

-- Absence au-delà de laquelle le temps de jeu repart de zéro (secondes).
GFEconomie.REPRISE_MAX = 300

-- Une arme déjà possédée gagnée dans une caisse rend cette part du prix.
GFEconomie.PART_REMBOURSEE = 0.5

-- Caisses du lobby (onglet CAISSES). Contenu tiré du catalogue en attendant
-- un contenu choisi : toutes les armes pour la caisse
-- Armes, les véhicules marqués `caisse = true` dans gf_vehicles/config.lua pour
-- la caisse Voitures. Ouverture par 1 ou par 5 (NOMBRES), prix par caisse.
GFEconomie.CAISSES = {
    { id = 'armes', type = 'arme', label = 'Caisse Armes', prix = 1000,
      description = "Une arme au hasard dans tout l'arsenal, avec tous ses coloris." },
    { id = 'voitures', type = 'vehicule', label = 'Caisse Voitures', prix = 1000,
      description = 'Une voiture pour ton garage, à personnaliser dans le casier.' },
}

GFEconomie.NOMBRES = { [1] = true, [5] = true }

-- Packs de la boutique du lobby (v1, sans paiement réel) : catalogue
-- déterministe, le joueur voit le contenu avant d'acheter. Prix et contenu
-- vivent ici, comme les caisses, pas dans boutique.lua. Armes : identifiant
-- de gf_core/config.lua avec le `name` de l'arme ; véhicules : modèle de
-- gf_vehicles/config.lua. Un pack `soon = true` s'affiche sans bouton.
GFEconomie.BOUTIQUE = {
    packs = {
        { id = 'rrc3_achromic', kind = 'arme', label = 'RRC3 Achromic', price = 800,
          description = 'Mitraillette custom chromée, livrée dans ton casier.',
          content = { name = 'WEAPON_RRC3_ACHROMIC' } },
        { id = 'scarh', kind = 'arme', label = 'SCAR-H', price = 1500,
          description = "Fusil d'assaut custom, livré dans ton casier.",
          content = { name = 'WEAPON_SCARH' } },
        { id = 'dbcarrot', kind = 'arme', label = 'DB Carrot', price = 600,
          description = 'Fusil à pompe custom, livré dans ton casier.',
          content = { name = 'WEAPON_DBCARROT' } },
        { id = 'gstbisxl3', kind = 'vehicule', label = 'Bison XL Hellfire', price = 1000,
          description = 'Pickup musclé préparé pour la bagarre, livré dans ton garage.',
          content = { model = 'gstbisxl3' } },
        { id = 'keyhawk', kind = 'vehicule', label = 'Jeep Trackhawk', price = 3000,
          description = 'SUV suralimenté, livré dans ton garage.',
          content = { model = 'keyhawk' } },
        { id = 'astronmans', kind = 'vehicule', label = 'Astron Mansory', price = 1200, soon = true,
          description = 'SUV préparé par Mansory, livré dans ton garage.',
          content = { model = 'astronmans' } },
    },
}

-- Part de chaque rareté dans les tirages (relative), quel que soit le nombre
-- d'objets qu'elle contient : elle est partagée entre eux.
GFEconomie.RARETES = { commun = 50, rare = 30, epique = 15, legendaire = 5 }

GFEconomie.PARTS_ARMES = { commun = 7000, rare = 2300, epique = 600, legendaire = 95, mythique = 5 }

local RARETE_CATEGORIE = {
    ['Pistolet'] = 'commun',
    ['Mitraillette'] = 'rare',
    ['Fusil à pompe'] = 'rare',
    ["Fusil d'assaut"] = 'epique',
    ['Mitrailleuse'] = 'legendaire',
    ['Précision'] = 'legendaire',
}

--- Nombre d'ouvertures demandé -> 1 ou 5, sinon nil.
function GFEconomie.nombreOuvertures(valeur)
    local n = math.tointeger(tonumber(valeur))
    return n and GFEconomie.NOMBRES[n] and n or nil
end

-- Poids de chaque objet : la part de sa rareté divisée par le nombre d'objets
-- de cette rareté.
local function ponderer(contenu)
    local parRarete = {}
    for _, item in ipairs(contenu) do parRarete[item.rarete] = (parRarete[item.rarete] or 0) + 1 end
    for _, item in ipairs(contenu) do
        item.poids = (GFEconomie.RARETES[item.rarete] or 1) / parRarete[item.rarete]
    end
    return contenu
end

--- Une famille débloque tous ses coloris. Sa part est donc répartie entre ses variantes.
function GFEconomie.contenuArmes(catalogue)
    local contenu, familles, variantes = {}, {}, {}
    for _, arme in ipairs(type(catalogue) == 'table' and catalogue or {}) do
        if type(arme) == 'table' and arme.id then
            local rarete = GFEconomie.PARTS_ARMES[arme.rarete] and arme.rarete
                or RARETE_CATEGORIE[arme.category] or 'commun'
            local famille = rarete .. ':' .. (arme.famille or arme.id)
            if not variantes[famille] then familles[rarete] = (familles[rarete] or 0) + 1 end
            variantes[famille] = (variantes[famille] or 0) + 1
            contenu[#contenu + 1] = { id = arme.id, name = arme.name, label = arme.label or arme.id,
                kind = 'arme', rarete = rarete, famille = famille }
        end
    end
    for _, item in ipairs(contenu) do
        item.poids = GFEconomie.PARTS_ARMES[item.rarete] / familles[item.rarete] / variantes[item.famille]
    end
    return contenu
end

--- Contenu de la caisse Voitures : véhicules de gf_vehicles marqués
--- `caisse = true` (rareté facultative, rare par défaut).
function GFEconomie.contenuVehicules(vehicules)
    local contenu = {}
    for _, v in ipairs(type(vehicules) == 'table' and vehicules or {}) do
        if type(v) == 'table' and v.caisse == true and type(v.model) == 'string' then
            contenu[#contenu + 1] = { id = v.model, name = v.model, label = v.label or v.model, kind = 'vehicule',
                rarete = GFEconomie.RARETES[v.rarete] and v.rarete or 'rare' }
        end
    end
    return ponderer(contenu)
end

local function poidsTotal(contenu)
    local total = 0
    for _, arme in ipairs(contenu) do total = total + arme.poids end
    return total
end

local function tirer(contenu, total, alea)
    local seuil = math.min(math.max(tonumber(alea) or 0, 0), 0.999999) * total
    for _, arme in ipairs(contenu) do
        seuil = seuil - arme.poids
        if seuil < 0 then return arme end
    end
    return contenu[#contenu]
end

--- `n` tirages dans `contenu` ; alea() rend un nombre dans [0, 1[.
function GFEconomie.tirages(contenu, n, alea)
    local resultats = {}
    if type(contenu) ~= 'table' or #contenu == 0 then return resultats end
    local total = poidsTotal(contenu)
    for i = 1, n do resultats[i] = tirer(contenu, total, alea()) end
    return resultats
end

--- Palier atteint après `secondes` de jeu : index, multiplicateur.
function GFEconomie.palier(secondes)
    secondes = math.max(0, tonumber(secondes) or 0)
    local index = 1
    for i, palier in ipairs(GFEconomie.PALIERS) do
        if secondes >= palier.depuis then index = i end
    end
    return index, GFEconomie.PALIERS[index].mult
end

--- État affiché du multiplicateur : multiplicateur, temps de jeu, début du
--- palier, prochain palier (nil au dernier).
function GFEconomie.etat(secondes)
    secondes = math.max(0, math.floor(tonumber(secondes) or 0))
    local index, mult = GFEconomie.palier(secondes)
    local suivant = GFEconomie.PALIERS[index + 1]
    return {
        mult = mult,
        active = secondes,
        tierStart = GFEconomie.PALIERS[index].depuis,
        nextAt = suivant and suivant.depuis or nil,
        nextMult = suivant and suivant.mult or nil,
    }
end

--- Trèfles réellement gagnés : base × multiplicateur, arrondi.
function GFEconomie.gain(base, mult)
    base, mult = tonumber(base) or 0, tonumber(mult) or 1
    if base <= 0 then return 0 end
    return math.floor(base * mult + 0.5)
end

--- Temps de jeu repris à la connexion : conservé si l'absence est courte.
--- session = { cumul, deconnecteA } (secondes) ou nil.
function GFEconomie.reprise(session, maintenant)
    if type(session) ~= 'table' or not session.deconnecteA then return 0 end
    if maintenant - session.deconnecteA > GFEconomie.REPRISE_MAX then return 0 end
    return math.max(0, session.cumul or 0)
end

-- Don d'un administrateur (commande trefles, panneau F10) : 1 à 1 000 000.
GFEconomie.DON_MAX = 1000000

--- Montant offert par un admin -> entier dans [1, DON_MAX], ou nil.
function GFEconomie.montantOffert(valeur)
    local montant = tonumber(valeur)
    if not montant or montant ~= montant then return nil end
    montant = math.floor(montant)
    if montant < 1 or montant > GFEconomie.DON_MAX then return nil end
    return montant
end

function GFEconomie.caisse(id)
    for _, caisse in ipairs(GFEconomie.CAISSES) do
        if caisse.id == id then return caisse end
    end
    return nil
end

--- Pack de la boutique par identifiant, ou nil.
function GFEconomie.packParId(id)
    for _, pack in ipairs(GFEconomie.BOUTIQUE.packs) do
        if pack.id == id then return pack end
    end
    return nil
end

--- Décision d'achat pure pour un pack, un solde et un état de possession :
--- 'unknown' (pack absent), 'soon' (pas encore en vente), 'owned' (déjà
--- possédé), 'funds' (solde insuffisant), 'ok'. Elle ne prouve pas le solde
--- au moment du débit : le débit reste atomique dans boutique.lua.
function GFEconomie.achat(pack, balance, owned)
    if type(pack) ~= 'table' then return 'unknown' end
    if pack.soon then return 'soon' end
    if owned then return 'owned' end
    if (tonumber(balance) or 0) < pack.price then return 'funds' end
    return 'ok'
end

--- Arme tirée dans la caisse ; alea dans [0, 1[.
function GFEconomie.tirer(caisse, alea)
    return tirer(caisse.armes, poidsTotal(caisse.armes), alea)
end

--- Trèfles rendus pour une arme déjà possédée.
function GFEconomie.remboursement(prix)
    return math.floor((tonumber(prix) or 0) * GFEconomie.PART_REMBOURSEE)
end

--- Chances d'une caisse en pourcentage, pour l'affichage.
function GFEconomie.chances(caisse)
    local total = poidsTotal(caisse.armes)
    local resultat = {}
    for i, arme in ipairs(caisse.armes) do
        resultat[i] = math.floor(arme.poids * 1000 / total + 0.5) / 10
    end
    return resultat
end
