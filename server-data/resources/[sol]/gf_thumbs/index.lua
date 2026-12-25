-- =============================================================================
--  gf_thumbs - LISTE DES PHOTOS LIVRÉES (module pur, partagé)
--  Au démarrage, le serveur liste les photos présentes dans thumbs/<famille>/
--  et les publie (GlobalState.gf_thumbs_fichiers). Ce sont celles que le jeu
--  télécharge avec la ressource : le client donne alors leur adresse
--  https://cfx-nui-gf_thumbs/... sans relire chaque PNG pour savoir s'il existe.
--  Testé par tests/lua/thumbs_index_test.lua.
-- =============================================================================

ThumbsIndex = {}

--- Entrées du dossier -> { [id] = true } pour les fichiers <id>.png valides.
function ThumbsIndex.depuisListe(lignes)
    local index = {}
    for _, ligne in ipairs(lignes or {}) do
        local id = type(ligne) == 'string' and ligne:match('^([%w_]+)%.png$')
        if id and #id <= 64 then index[id] = true end
    end
    return index
end

--- true : photo livrée avec la ressource ; false : absente au démarrage ;
--- nil : pas de liste pour cette famille (ancienne vérification par lecture).
function ThumbsIndex.livree(publie, kind, id)
    if type(publie) ~= 'table' or type(publie[kind]) ~= 'table' then return nil end
    return publie[kind][id] == true
end

-- Contrôle du conteneur PNG. La seule signature laisse passer un fichier
-- interrompu juste après l'en-tête. Valider aussi les limites et le CRC de
-- chaque bloc, jusqu'à la fin des données, sans décompresser l'image en Lua.
local crc = {}
for i=0,255 do
    local v=i
    for _=1,8 do v = (v >> 1) ~ ((v & 1 == 1) and 0xEDB88320 or 0) end
    crc[i]=v
end
local function somme(texte,debut,fin)
    local v=0xFFFFFFFF
    for i=debut,fin do v=(v >> 8) ~ crc[(v ~ texte:byte(i)) & 255] end
    return v ~ 0xFFFFFFFF
end

function ThumbsIndex.pngValide(texte)
    if type(texte) ~= 'string' or texte:sub(1,8) ~= '\137PNG\r\n\26\n' then return false end
    local i,donnees = 9,0
    while i+11 <= #texte do
        local n,nom = string.unpack('>I4c4',texte,i)
        local fin = i+11+n
        if fin > #texte or somme(texte,i+4,fin-4) ~= string.unpack('>I4',texte,fin-3) then return false end
        if i==9 then
            if nom~='IHDR' or n~=13 then return false end
            local largeur,hauteur=string.unpack('>I4I4',texte,i+8)
            if largeur==0 or hauteur==0 or largeur>8192 or hauteur>8192 then return false end
        elseif nom=='IHDR' then
            return false
        elseif nom=='IDAT' then
            donnees=donnees+n
        elseif nom=='IEND' then
            return donnees>=6 and n==0 and fin==#texte
        end
        i=fin+1
    end
    return false
end
