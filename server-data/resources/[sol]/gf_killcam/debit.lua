-- =============================================================================
--  gf_killcam - débit d'envoi latent (debit.lua) : débit à demander à FXServer
--  pour qu'un envoi par morceaux reste sous la limite de fragments par seconde
--  (convar rateLimiter_latentEventFlood_rate, 150 par défaut), et durée d'un
--  envoi. Module pur, partagé par le serveur et le client (shared_scripts) :
--  aucune fonction FiveM, aucune lecture de Config.
--  Lancement (racine du dépôt) : lua5.4 tests/lua/killcam_debit_test.lua
-- =============================================================================

GFKillcamDebit = {}

local D = GFKillcamDebit

-- Taille d'un fragment d'événement latent (v2), en octets.
D.OCTETS_FRAGMENT = 2047
-- Part de la limite visée : 60 % des fragments permis, pour garder une marge.
D.MARGE = 0.6
-- Limite de FXServer retenue quand la valeur demandée n'est pas un nombre utilisable.
local LIMITE_DEFAUT = 150

-- Latence réelle d'un débit, comme FXServer la calcule : pps = débit / 2047, puis
-- latence = entier(1000 / pps), au moins 1 ms.
local function latenceReelle(bps)
    return math.max(1, math.floor(1000 / (bps / D.OCTETS_FRAGMENT)))
end

-- Débit en octets par seconde, entier, à demander pour une limite (fragments par
-- seconde) et un plafond (octets par seconde, entier positif). Une limite absente,
-- non numérique, NaN ou nulle ou négative compte comme LIMITE_DEFAUT. Le débit
-- réel reste sous limite × MARGE. Une chaîne numérique n'est pas convertie ici :
-- l'appelant convertit avec tonumber.
function D.sur(limiteParSeconde, plafondBps)
    local limite = limiteParSeconde
    if type(limite) ~= 'number' or limite ~= limite or limite <= 0 then limite = LIMITE_DEFAUT end
    local latence = math.max(1, math.ceil(1000 / (limite * D.MARGE)))
    local bps = math.floor(D.OCTETS_FRAGMENT * 1000 / latence)
    -- Arrondis flottants : 2047000 / latence tombe parfois pile sur un entier
    -- (2300 pour 890 ms), que la division inverse de FXServer ramène juste sous cet
    -- entier. On demande alors un octet de moins, jusqu'à ce que la latence tienne.
    while bps > 1 and latenceReelle(bps) < latence do bps = bps - 1 end
    return math.min(math.max(bps, 1), plafondBps)
end

-- Durée en millisecondes d'un envoi de `octets` octets à `bps` octets par
-- seconde, arrondie au supérieur.
function D.dureeMs(octets, bps)
    return math.ceil(octets * 1000 / bps)
end
