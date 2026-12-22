-- Seules les pages NUI échangent du JSON. Conserver les octets VP8 bruts
-- entre les deux clients économise un quart du trafic et des fragments.
local flux = GFScreenFlux
local alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/'
local chiffres = {}
for i = 1, #alphabet do chiffres[alphabet:byte(i)] = i - 1 end

-- Un groupe représente trois octets, soit quatre chiffres Base64. On traite
-- 256 groupes à la fois pour borner les arguments de string.pack et les
-- tables temporaires, même sur une image de taille maximale.
local GROUPES = 256
local byte, pack, unpack, concat = string.byte, string.pack, table.unpack, table.concat
local TRIPLETS = '>' .. ('I3'):rep(GROUPES) -- entiers de 24 bits, octet fort en premier
local BOURRAGE, ZERO = byte('='), byte('A')

function flux.decoder(texte)
    local n = #texte
    -- La limite sur les octets décodés est vérifiée par flux.valider.
    if n == 0 or n > 4 * math.ceil(Config.MaxFrameBytes / 3) or n % 4 ~= 0 then return nil end
    local blocs, valeurs = {}, {}
    for debut = 1, n, 4 * GROUPES do
        local k, retrait = 0, 0
        for i = debut, math.min(debut + 4 * GROUPES - 1, n), 4 do
            local a, b, c, d = byte(texte, i, i + 3)
            -- Un ou deux '=' seulement à la toute fin. Les bits inutilisés
            -- du chiffre précédent ne sont pas imposés à zéro.
            if d == BOURRAGE and i + 3 == n then
                d, retrait = ZERO, 1
                if c == BOURRAGE then c, retrait = ZERO, 2 end
            end
            a, b, c, d = chiffres[a], chiffres[b], chiffres[c], chiffres[d]
            if not (a and b and c and d) then return nil end
            k = k + 1
            valeurs[k] = (a << 18) | (b << 12) | (c << 6) | d
        end
        local format = k == GROUPES and TRIPLETS or '>' .. ('I3'):rep(k)
        local morceau = pack(format, unpack(valeurs, 1, k))
        blocs[#blocs + 1] = retrait == 0 and morceau or morceau:sub(1, -retrait - 1)
    end
    return concat(blocs)
end

-- Ne construire la table de paires que chez un spectateur.
local paires
function flux.encoder(brut)
    if not paires then
        paires = {}
        for i = 0, 4095 do
            local a, b = (i >> 6) + 1, (i & 63) + 1
            paires[i] = alphabet:sub(a, a) .. alphabet:sub(b, b)
        end
    end
    -- Concaténer directement les paires du cache évite une chaîne par groupe.
    local n, blocs, morceaux = #brut, {}, {}
    for debut = 1, n, 3 * GROUPES do
        local k = 0
        local fin = math.min(debut + 3 * GROUPES - 1, n)
        for i = debut, fin, 3 do
            local a, b, c = byte(brut, i, i + 2)
            local valeur = (a << 16) | ((b or 0) << 8) | (c or 0)
            morceaux[k + 1], morceaux[k + 2] = paires[valeur >> 12], paires[valeur & 4095]
            k = k + 2
        end
        if fin == n then
            if n % 3 == 1 then morceaux[k] = '=='
            elseif n % 3 == 2 then morceaux[k] = morceaux[k]:sub(1, 1) .. '=' end
        end
        blocs[#blocs + 1] = concat(morceaux, '', 1, k)
    end
    return concat(blocs)
end
