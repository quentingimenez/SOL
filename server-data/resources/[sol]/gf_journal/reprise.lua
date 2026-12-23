-- Deux générations dans un volume privé de la ressource serveur. Une
-- écriture incomplète ne remplace jamais la dernière copie relue.
local CHEMINS = { 'reprise/a.json', 'reprise/b.json' }

local function entier(x, minimum, maximum)
    return type(x) == 'number' and math.tointeger(x) ~= nil and x >= minimum and x <= maximum
end

local function liste(t, limite)
    if type(t) ~= 'table' or #t > limite then return false end
    local n = 0
    for i in pairs(t) do
        if not entier(i, 1, #t) then return false end
        n = n + 1
    end
    return n == #t
end

local function champ(s, maximum)
    return type(s) == 'string' and #s <= maximum and s:match('^[%w_%-]+$') ~= nil
end

function Journal.valide(l)
    return type(l) == 'table' and champ(l.mode, 16) and champ(l.type, 24)
        and (l.match_id == nil or champ(l.match_id, 40))
        and (l.manche == nil or entier(l.manche, 0, 65535))
        and entier(l.t_ms, math.mininteger, math.maxinteger)
        and type(l.donnees) == 'string' and l.donnees:sub(1,1) == '{' and utf8.len(l.donnees) ~= nil
end

local function lire(texte, maxLignes, maxLot)
    local archive = json.decode(texte)
    if type(archive) ~= 'table' or archive.format ~= 1 or not entier(archive.version, 1, 9007199254740991)
        or not liste(archive.lots, maxLignes) then return end
    local n, cles = 0, {}
    for _, lot in ipairs(archive.lots) do
        if type(lot) ~= 'table' or not champ(lot.cle, 64) or cles[lot.cle]
            or not liste(lot.lignes, maxLot) or #lot.lignes == 0 then return end
        cles[lot.cle] = true
        n = n + #lot.lignes
        if n > maxLignes then return end
        for _, l in ipairs(lot.lignes) do
            if not Journal.valide(l) or type(json.decode(l.donnees)) ~= 'table' then return end
        end
    end
    if n ~= archive.nombre then return end
    return archive
end

function Journal.reprise(maxLignes, maxLot)
    local ressource = GetCurrentResourceName()
    local dernier, position, erreur = nil, 2, false
    for i, chemin in ipairs(CHEMINS) do
        local ok, texte = pcall(LoadResourceFile, ressource, chemin)
        if not ok or texte ~= nil then
            local lu, archive = pcall(lire, ok and texte or '', maxLignes, maxLot)
            if not lu or not archive then
                print('[gf_journal] copie de reprise illisible dans ' .. chemin)
                erreur = true
            elseif not dernier or archive.version > dernier.version then
                dernier, position = archive, i
            end
        end
    end
    local bloque = erreur and not dernier
    if bloque then print('[gf_journal] reprise à vérifier, fichiers conservés sans écrasement') end
    local version = dernier and dernier.version or 0
    local function enregistrer(lots, nombre)
        if bloque then return false end
        local autre = 3 - position
        local chemin = CHEMINS[autre]
        local contenu = json.encode({format = 1, version = version + 1, lots = lots, nombre = nombre})
        if type(contenu) ~= 'string' or not SaveResourceFile(ressource, chemin, contenu, #contenu)
            or LoadResourceFile(ressource, chemin) ~= contenu then return false end
        position, version = autre, version + 1
        return true
    end
    local function sauver(lots, nombre)
        local ok, fait = pcall(enregistrer, lots, nombre)
        if not ok or not fait then
            print('[gf_journal] enregistrement de la reprise impossible')
            return false
        end
        return true
    end
    return dernier and dernier.lots or {}, dernier and dernier.nombre or 0, sauver
end
