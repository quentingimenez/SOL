-- =============================================================================
--  gf_pass - RÈGLES : pass de combat v1 (sans natif FiveM)
--  XP, paliers, saison civile UTC, récompenses et conditions de retrait.
--  Testé par tests/lua/pass_regles_test.lua ; lu par server.lua.
-- =============================================================================

GFPass = {}

-- Durée des mois civils (index = mois UTC, 1 = janvier). Février passe à 29
-- les années bissextiles.
local DUREES_MOIS = { 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 }

--- Année bissextile : divisible par 4, sauf par 100, sauf par 400.
local function anneeBissextile(annee)
    return (annee % 4 == 0 and annee % 100 ~= 0) or annee % 400 == 0
end

--- XP accordée par action -> montant, ou nil si l'action est inconnue
--- ('kill', 'played', 'win').
function GFPass.xp(action)
    if type(action) ~= 'string' then return nil end
    return Config.Pass.XP[action]
end

--- XP cumulée totale pour atteindre `niveau` : somme des coûts des paliers
--- 1..niveau, le palier i coûtant base + (i - 1) * croissance.
--- Hors bornes ou non entier -> nil.
function GFPass.seuil(niveau)
    local paliers = Config.Pass.Paliers
    local n = math.tointeger(tonumber(niveau))
    if not n or n < 1 or n > paliers.nombre then return nil end
    return n * paliers.base + (n * (n - 1) // 2) * paliers.croissance
end

--- Plus grand n tel que seuil(n) <= xp ; 0 sous le premier palier, plafonné
--- au nombre de paliers. XP invalide ou négative -> 0.
function GFPass.niveauAtteint(xp)
    local total = tonumber(xp)
    if not total or total ~= total or total < 0 then return 0 end
    local niveau, haut = 0, GFPass.totalNiveaux()
    while niveau < haut do
        local milieu = (niveau + haut + 1) // 2
        if total >= GFPass.seuil(milieu) then niveau = milieu else haut = milieu - 1 end
    end
    return niveau
end

--- État du pass pour l'interface : niveau atteint, XP, prochain seuil et
--- XP restantes (nil au dernier palier), progression du palier courant dans
--- [0, 1] (1 au niveau maximum).
function GFPass.etat(xp)
    local total = tonumber(xp) or 0
    if total ~= total or total < 0 then total = 0 end
    local niveau = GFPass.niveauAtteint(total)
    local prochainSeuil = niveau < GFPass.totalNiveaux() and GFPass.seuil(niveau + 1) or nil
    local debutPalier = niveau >= 1 and GFPass.seuil(niveau) or 0
    local progression = 1
    if prochainSeuil then
        progression = math.min(math.max((total - debutPalier) / (prochainSeuil - debutPalier), 0), 1)
    end
    return {
        niveau = niveau,
        xp = total,
        prochainSeuil = prochainSeuil,
        reste = prochainSeuil and prochainSeuil - total or nil,
        progression = progression,
    }
end

--- Mois civil UTC contenant `maintenant` -> { id = 'AAAA-MM', debut, fin },
--- ou nil si `maintenant` n'est pas un nombre positif. Les limites viennent
--- d'os.date('!*t') : jamais d'os.time(table), qui dépend de la timezone.
function GFPass.saison(maintenant)
    local t = tonumber(maintenant)
    if not t or t ~= t or t <= 0 then return nil end
    local utc = os.date('!*t', t)
    local jours = DUREES_MOIS[utc.month]
    if utc.month == 2 and anneeBissextile(utc.year) then jours = 29 end
    local debut = t - ((utc.day - 1) * 86400 + utc.hour * 3600 + utc.min * 60 + utc.sec)
    return {
        id = ('%04d-%02d'):format(utc.year, utc.month),
        debut = debut,
        fin = debut + jours * 86400,
    }
end

-- La configuration ne change qu'au démarrage de la ressource.
local recompenses = {}
for _, r in ipairs(Config.Pass.Rewards) do
    local palier = recompenses[r.niveau] or {}
    palier[r.piste] = r
    recompenses[r.niveau] = palier
end

--- Récompense d'un palier et d'une piste -> entrée de Config.Pass.Rewards
--- (la table de la config), ou nil.
function GFPass.recompense(niveau, piste)
    local palier = recompenses[niveau]
    return palier and palier[piste]
end

--- Vérifie une récompense existante avec le niveau déjà établi par le serveur.
function GFPass.disponible(recompense, niveauAtteint, premium, prise)
    if niveauAtteint < recompense.niveau then return false end
    if recompense.piste == 'premium' and premium ~= true then return false end
    return not prise
end

--- Une récompense est-elle récupérable : palier atteint, piste premium
--- réservée aux joueurs premium, jamais déjà prise. joueur = { xp, premium,
--- pris } avec pris['<niveau>:<piste>'] = true pour les récompenses remises.
function GFPass.recuperable(joueur, niveau, piste)
    if type(joueur) ~= 'table' then return false end
    local r = GFPass.recompense(niveau, piste)
    if r == nil then return false end
    local pris = type(joueur.pris) == 'table' and joueur.pris or {}
    local prise = pris[tostring(niveau) .. ':' .. tostring(piste)]
    return GFPass.disponible(r, GFPass.niveauAtteint(joueur.xp), joueur.premium, prise)
end

--- Un joueur peut-il encore acheter la piste premium.
function GFPass.achatPremiumPossible(joueur)
    return type(joueur) == 'table' and joueur.premium ~= true
end

--- Nombre total de paliers du pass.
function GFPass.totalNiveaux()
    return Config.Pass.Paliers.nombre
end
