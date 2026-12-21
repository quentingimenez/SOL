-- Seules les pages NUI échangent du JSON. Conserver les octets VP8 bruts
-- entre les deux clients économise un quart du trafic et des fragments.
local flux = GFScreenFlux
local alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/'
local chiffres = {}
for i = 1, #alphabet do chiffres[alphabet:byte(i)] = i - 1 end

-- Une chaîne par bloc de trois octets, sans convertir chaque bit en texte.
function flux.decoder(texte)
    local n = #texte
    -- Le dernier groupe peut avoir un ou deux caractères de bourrage.
    -- La limite sur les octets décodés est vérifiée par flux.valider.
    if n == 0 or n > 4 * math.ceil(Config.MaxFrameBytes / 3) or n % 4 ~= 0 then return nil end
    local blocs = {}
    for i = 1, n, 4 do
        local a, b, c, d = texte:byte(i, i + 3)
        local dernier = i + 3 == n
        a, b = chiffres[a], chiffres[b]
        c = dernier and c == 61 and d == 61 and 0 or chiffres[c]
        d = dernier and d == 61 and 0 or chiffres[d]
        if not (a and b and c and d) then return nil end
        blocs[#blocs + 1] = string.char((a << 2) | (b >> 4), ((b & 15) << 4) | (c >> 2), ((c & 3) << 6) | d)
    end
    local brut = table.concat(blocs)
    if texte:sub(-2) == '==' then return brut:sub(1, -3) end
    if texte:sub(-1) == '=' then return brut:sub(1, -2) end
    return brut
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
    local blocs = {}
    for i = 1, #brut, 3 do
        local a, b, c = brut:byte(i, i + 2)
        local valeur = (a << 16) | ((b or 0) << 8) | (c or 0)
        blocs[#blocs + 1] = paires[valeur >> 12] .. paires[valeur & 4095]
    end
    local texte = table.concat(blocs)
    if #brut % 3 == 1 then return texte:sub(1, -3) .. '==' end
    if #brut % 3 == 2 then return texte:sub(1, -2) .. '=' end
    return texte
end
