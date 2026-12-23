-- Écritures synchrones propres à la ressource qui inclut ce module.
-- Les chemins sont choisis par le serveur, jamais fournis par un client.
GfStockage = {}
local M = GfStockage
local res = GetCurrentResourceName()
local prefixe = '@' .. res .. '/'

local suffixe = '.sol.tmp'

local function etat(chemin)
    local sousDossier, nom = chemin:match('^(.*)/([^/]+)$')
    local dossier = assert(io.readdir(prefixe .. sousDossier))
    local present, provisoire = false, false
    for fichier in dossier:lines() do
        if fichier == nom then present = true end
        if fichier == nom .. suffixe then provisoire = true end
    end
    dossier:close()
    return present, provisoire
end

-- Un fichier manquant peut être créé. Un fichier présent mais illisible
-- doit rester intact, même si LoadResourceFile a aussi renvoyé nil.
local function lire(chemin)
    local brut = LoadResourceFile(res, chemin)
    if brut ~= nil then
        if type(brut) ~= 'string' then error('lecture impossible') end
        return brut
    end
    if etat(chemin) then error('fichier illisible') end
end

function M.lire(chemin)
    return pcall(lire, chemin)
end

-- Le remplacement reste dans le dossier du fichier final, sur le même
-- volume. En cas d'échec de l'écriture le fichier précédent reste intact.
local function remplacer(chemin, avant, contenu)
    if type(contenu) ~= 'string' or #contenu == 0 or lire(chemin) ~= avant then return false end
    local attente = chemin .. suffixe
    local sauve = SaveResourceFile(res, attente, contenu, #contenu)
    if (sauve ~= true and sauve ~= 1) or LoadResourceFile(res, attente) ~= contenu then return false end
    if lire(chemin) ~= avant then return false end
    -- Le fichier temporaire a déjà été vérifié. Cfx peut pourtant signaler
    -- EACCES après avoir remplacé le fichier. La preuve utile est le contenu
    -- final, sans dépendre d'une seconde ouverture du répertoire.
    local ok, renomme = pcall(os.rename, prefixe .. attente, prefixe .. chemin)
    for _ = 1, 3 do
        local lu, actuel = M.lire(chemin)
        if lu and actuel ~= nil then return actuel == contenu end
    end
    print(('[%s] Relecture de %s impossible après renommage.'):format(res, chemin))
    if ok and renomme == true then return true end
    -- Le temporaire existait et contenait les octets attendus juste avant
    -- la bascule. On peut encore contrôler les deux noms en une seule lecture.
    local accessible, final, provisoire = pcall(etat, chemin)
    if accessible and final and not provisoire then return true end
    if accessible and provisoire then return false end
    return false, 'Résultat incertain. Vérifie le stockage et recharge la ressource avant de réessayer.'
end

function M.remplacer(chemin, avant, contenu)
    local ok, fait, message = pcall(remplacer, chemin, avant, contenu)
    return ok and fait == true, message
end

-- Ne publier que des données dont le fichier initial et la sérialisation
-- sont lisibles. Un fichier externe modifié entre-temps doit être rechargé.
function M.ouvrirJson(chemin, valider)
    local function decoder(brut)
        if type(brut) ~= 'string' or not utf8.len(brut) then return nil end
        local valeur = json.decode(brut)
        if type(valeur) == 'table' and valider(valeur) then return valeur end
    end
    local ok, original = M.lire(chemin)
    local donnees
    if ok and original ~= nil then
        ok, donnees = pcall(decoder, original)
        ok = ok and donnees ~= nil
    end
    if not ok then
        print(('[%s] %s illisible. Fichier préservé en lecture seule.'):format(res, chemin))
        return nil, function() return false end
    end

    local incertain
    local function sauvegarder(valeur)
        if incertain then return false end
        local texte = json.encode(valeur)
        if not decoder(texte) then return false end
        local fait, message = M.remplacer(chemin, original, texte)
        if not fait then
            incertain = message
            return false
        end
        original = texte
        return true
    end
    return donnees, function(valeur)
        local encode, fait = pcall(sauvegarder, valeur)
        return encode and fait == true, incertain
    end
end
