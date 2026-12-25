-- gf_thumbs:Get : mesurer lectures du state bag et lots à la première ouverture
-- puis quand deux menus demandent simultanément les mêmes photos.
package.path = (os.getenv('GF_ROOT') or '.') .. '/tests/lua/lib/?.lua;' .. package.path
local T, F = require('assert'), require('fivem')
local root = 'server-data/resources/[sol]/'
local sb = F.sandbox({ resource = 'gf_thumbs' })
local env = sb.env
local index = { weapons = {} }
local lectures, fichiers, lots = 0, 0, {}
local delai = false
env.GlobalState = setmetatable({}, { __index = function(_, cle)
    assert(cle == 'gf_thumbs_fichiers')
    lectures = lectures + 1
    return index
end })
env.Config = { AutoCapture = false, Folder = 'thumbs' }
env.GetResourceKvpString = function() end
sb:load(root .. 'gf_thumbs/base64.lua')
local png = assert(env.Base64.decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII='))
env.LoadResourceFile = function(_, fichier)
    fichiers = fichiers + 1
    if fichier == 'thumbs/vehicles/LOCAL.png' then return png end
end
env.promise = { new = function() return { resolve = function(self, v) self.rep = v end } end }
env.Citizen.Await = function(p)
    if not p.rep then sb:advance(30000) end
    return p.rep
end
env.TriggerServerEvent = function(nom, id, famille, liste)
    assert(nom == 'gf_thumbs:request')
    lots[#lots + 1] = liste
    if delai then return end
    local resultat = {}
    for _, cle in ipairs(liste) do
        if cle ~= 'VIDE' then resultat[cle] = 'photo-' .. cle end
    end
    sb:emit('gf_thumbs:data', id, famille, resultat)
end
env.Wait = function(ms) assert(ms == 300, 'délai entre les requêtes') end
env.vector3 = function(x, y, z) return { x = x, y = y, z = z } end
sb:load(root .. 'gf_core/crash_marker.lua')
sb:load(root .. 'gf_thumbs/index.lua')
sb:load(root .. 'gf_thumbs/client.lua')
local get = sb.provided.Get
local ids = {}
for i = 1, 199 do
    ids[i] = 'ARME_' .. i
    index.weapons[ids[i]] = true
end
local photos, complet = get('weapons', ids)
T.check(complet and photos.ARME_199 == 'https://cfx-nui-gf_thumbs/thumbs/weapons/ARME_199.png', 'catalogue local')
T.equal(lectures, 1, 'une lecture de l’index pour les 199 armes')
T.equal(fichiers, 0, 'aucune lecture de PNG avec un index')
T.equal(#lots, 0, 'aucune demande pour le catalogue local')
lectures = 0
photos = get('weapons', ids)
T.equal(lectures, 0, 'aucune lecture de l’index quand tout est en cache')
T.check(photos.ARME_1, 'photo encore visible')
sb:emit('gf_thumbs:updated', 'weapons', 'ARME_1')
photos = get('weapons', { 'ARME_1' })
T.equal(lectures, 0, 'ne pas consulter l’index périmé pour une photo refaite')
T.equal(photos.ARME_1, 'photo-ARME_1', 'photo refaite reçue du serveur')
lots = {}
sb:emit('gf_thumbs:updated', 'weapons', 'ARME_1')
photos = get('weapons', { 'ARME_1', 'ARME_1', 'VIDE', 'VIDE' })
T.equal(photos.ARME_1, 'photo-ARME_1', 'photo refaite à prendre sur le serveur')
T.equal(photos.VIDE, nil, 'photo absente')
T.deepEqual(lots, { { 'ARME_1', 'VIDE' } }, 'un seul exemplaire de chaque identifiant')
T.equal(fichiers, 0, 'index sans photo : ne pas relire les fichiers')

-- Une installation sans index utilise les fichiers locaux. Un nouvel appel
-- retrouve le dictionnaire serveur quand celui-ci devient disponible.
index = nil
lectures, lots = 0, {}
photos = get('vehicles', { 'LOCAL', 'DISTANT' })
T.equal(lectures, 1, 'une seule lecture même si l’index est indisponible')
T.equal(fichiers, 2, 'deux recherches locales sans index')
T.equal(photos.LOCAL, 'https://cfx-nui-gf_thumbs/thumbs/vehicles/LOCAL.png', 'photo livrée sans index')
T.equal(photos.DISTANT, 'photo-DISTANT', 'repli sur une photo distante')
index = { vehicles = { NOUVEAU = true }, weapons = {} }
photos = get('vehicles', { 'NOUVEAU' })
T.equal(fichiers, 2, 'utilisation du nouvel index')
T.equal(photos.NOUVEAU, 'https://cfx-nui-gf_thumbs/thumbs/vehicles/NOUVEAU.png', 'nouvel index visible')
lectures = 0
get('vehicles', { '../interdit', 42 })
T.equal(lectures, 0, 'aucune lecture locale pour les noms invalides')
T.equal(fichiers, 2, 'aucun chemin de fichier issu d’un nom invalide')

local function requete(liste)
    return coroutine.wrap(function() return get('weapons', liste) end)
end
lots = {}
env.Wait = coroutine.yield
local premiere = requete({ 'A', 'B', 'C', 'ABSENTE' })
local suivante = requete({ 'A', 'B', 'C', 'D', 'VIDE' })
T.equal(premiere(), 300, 'premier lot')
T.equal(suivante(), 50, 'seconde ouverture en attente')
local debut = premiere()
T.equal(debut.A, 'photo-A', 'première réponse')
T.equal(suivante(), 300, 'délai du seul lot complémentaire')
photos, complet = suivante()
T.check(complet, 'deuxième menu complet')
T.deepEqual(photos, { A = 'photo-A', B = 'photo-B', C = 'photo-C', D = 'photo-D' }, 'assemblage des deux réponses')
T.deepEqual(lots[2], { 'D' }, 'seules les photos manquantes sont demandées')

-- Une seconde ouverture peut profiter d’un résultat vide, mais un délai dépassé
-- ne fait jamais passer une photo existante pour absente.
sb:emit('gf_thumbs:updated', 'weapons', 'VIDE')
premiere, suivante = requete({ 'E', 'VIDE' }), requete({ 'E', 'VIDE' })
T.equal(premiere(), 300, 'lot partagé')
T.equal(suivante(), 50, 'attente du lot partagé')
premiere()
photos, complet = suivante()
T.check(complet, 'deuxième menu servi sans délai supplémentaire')
T.deepEqual(photos, { E = 'photo-E' }, 'photo et absence toutes deux réutilisées')
T.equal(#lots, 3, 'aucune nouvelle demande')
if not complet then suivante() end
delai = true
premiere, suivante = requete({ 'LENTE' }), requete({ 'LENTE' })
T.equal(premiere(), 300, 'requête lente')
T.equal(suivante(), 50, 'deuxième menu en attente')
photos, complet = premiere()
T.check(not complet and photos.LENTE == nil, 'le délai reste signalé')
delai = false
T.equal(suivante(), 300, 'nouvel essai après le délai')
photos, complet = suivante()
T.check(complet and photos.LENTE == 'photo-LENTE', 'reprise correcte')

-- Une photo refaite pendant le trajet de la réponse invalide aussi le lot en
-- vol. Le deuxième menu ne doit pas mémoriser l'ancienne image pour la session.
local envoyer = env.TriggerServerEvent
env.TriggerServerEvent = function(_, id, famille)
    sb:emit('gf_thumbs:updated', famille, 'EDITION')
    sb:emit('gf_thumbs:data', id, famille, { EDITION = 'ancienne' })
end
premiere, suivante = requete({ 'EDITION' }), requete({ 'EDITION' })
T.equal(premiere(), 300, 'demande avant mise à jour')
T.equal(suivante(), 50, 'demande concurrente pendant mise à jour')
photos, complet = premiere()
T.check(not complet and photos.EDITION == nil, 'premier menu prévenu du transfert périmé')
env.TriggerServerEvent = envoyer
T.equal(suivante(), 300, 'photo redemandée après mise à jour pendant le transfert')
photos = get('weapons', { 'ARME_2' })
T.check(photos.ARME_2, 'les images en cache restent disponibles pendant une requête')
photos, complet = suivante()
T.check(complet and photos.EDITION == 'photo-EDITION', 'dernière photo dans le second menu')
-- Pendant l’attente, même une photo déjà lue dans le cache peut changer.
premiere = requete({ 'AUTRE' })
suivante = requete({ 'AUTRE', 'ARME_2' })
T.equal(premiere(), 300, 'requête parallèle avant nouvelle photo')
T.equal(suivante(), 50, 'menu mixte en attente')
sb:emit('gf_thumbs:updated', 'weapons', 'ARME_2')
premiere()
T.equal(suivante(), 300, 'la photo locale périmée est redemandée')
photos, complet = suivante()
T.check(complet and photos.ARME_2 == 'photo-ARME_2', 'aucune photo périmée malgré le cache partagé')
T.finish('Catalogue des photos')
