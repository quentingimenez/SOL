-- Règles partagées du direct. Aucune native ni horloge implicite.
GFScreenFlux = {}
local F = GFScreenFlux
local FRAGMENT = Config.FragmentBytes
local DUREE_MS = Config.MaxSeconds * 1000

function F.entier(n, min, max)
    return type(n) == 'number' and n >= min and n <= max and n % 1 == 0
end

function F.identifiant(n)
    return F.entier(n, 1, 2147483647)
end

function F.sequence(n)
    -- Même en expédiant les images une par une à 30 i/s pendant dix minutes.
    return F.entier(n, 1, Config.MaxSeconds * 31)
end

-- FXServer tronque la pause à la milliseconde. Partir d'une pause entière,
-- avec au plus 1/3 de la limite, puis vérifier l'arrondi inverse (ADR 0024).
function F.debit(limite)
    if type(limite) ~= 'number' or not (limite >= 1 and limite < math.huge) then limite = 150 end
    local pause = math.ceil(3000 / limite)
    local bps = math.min(Config.UploadBps, math.floor(FRAGMENT * 1000 / pause))
    if math.floor(1000 / (bps / FRAGMENT)) < pause then bps = bps - 1 end
    return bps
end

function F.fragments(octets)
    return math.ceil((octets + Config.EnvelopeBytes) / FRAGMENT)
end

-- Sur les envois montants fragmentés, les fins de lot très courtes coïncident
-- avec des retards de plusieurs centaines de ms (mesures de l'ADR 0027).
-- Remplir seulement la place déjà réservée, hors enveloppe et hors VP8.
function F.complement(octets)
    local fragments = F.fragments(octets)
    if fragments == 1 then return 0 end
    local cible = (fragments - 1) * FRAGMENT + 1280
    return math.max(0, cible - octets)
end

-- Compter aussi les en-têtes et le dernier fragment, même partiellement rempli.
function F.dureeMs(fragments, bps)
    return math.ceil(fragments * FRAGMENT * 1000 / bps)
end

-- RFC 6386 § 9.1. Contrôler le type réel et les dimensions avant le relais.
local function entete(brut, cle)
    if #brut < 3 or (brut:byte(1) & 1 == 0) ~= cle then return false end
    if not cle then return true end
    if #brut < 10 or brut:sub(4, 6) ~= '\x9d\x01\x2a' then return false end
    local w, h = string.unpack('<I2I2', brut, 7)
    return w > 0 and w <= 1280 and h > 0 and h <= 4096
end

-- Un lot est une liste dense. Ne transmettre que les champs du protocole,
-- jamais une sous-table fournie telle quelle par un client.
function F.valider(frames, decoder)
    if type(frames) ~= 'table' then return nil end
    local count = 0
    for i in pairs(frames) do
        if not F.entier(i, 1, Config.Batch) then return nil end
        count = count + 1
    end
    if count == 0 then return nil end

    local lot, octets, dernier = {}, 0, -1
    for i = 1, count do
        local f = frames[i]
        if type(f) ~= 'table' or not F.entier(f.ts, dernier + 1, DUREE_MS)
            or type(f.key) ~= 'boolean' or type(f.data) ~= 'string' then return nil end
        local brut = f.data
        if decoder then brut = decoder(brut) end
        if not brut or not entete(brut, f.key) then return nil end
        octets = octets + #brut
        if octets > Config.MaxFrameBytes then return nil end
        dernier = f.ts
        lot[i] = { ts = f.ts, key = f.key, data = brut }
    end
    return lot, octets
end

-- Réserves du relais serveur. Un lot coûte son nombre d'images ET son
-- poids. Aucun effet de bord de fenêtre à cheval sur deux secondes.
function F.reserve(now, fps, bps)
    return {
        at = now, fps = fps, bps = bps, images = fps + 1,
        fragments = Config.MaxInFlight, accuses = Config.MaxInFlight,
    }
end

function F.accepter(r, now, images, fragments)
    local secondes = math.max(now - r.at, 0) / 1000
    r.at = now
    r.images = math.min(r.fps + 1, r.images + secondes * r.fps)
    r.fragments = math.min(Config.MaxInFlight, r.fragments + secondes * r.bps / FRAGMENT)
    -- Accuser la réception même si la gigue épuise le budget du relais.
    -- Une réponse par lot au maximum, bornée elle aussi en cas d'abus.
    r.accuses = math.min(Config.MaxInFlight, r.accuses + secondes * Config.MaxInFlight)
    if r.accuses < 1 then return false, false end
    r.accuses = r.accuses - 1
    if r.images < images or r.fragments < fragments then return false, true end
    r.images = r.images - images
    r.fragments = r.fragments - fragments
    return true, true
end
