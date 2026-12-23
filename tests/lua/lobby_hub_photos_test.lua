-- Les lectures de gf_thumbs peuvent attendre plusieurs réponses réseau.
-- Rejouer les changements d'onglet et les nouveaux inventaires pendant Get.
package.path = (os.getenv('GF_ROOT') or '.') .. '/tests/lua/lib/?.lua;' .. package.path
local T = require('assert')
local F = require('fivem')

local scar, pistolet = { name = 'WEAPON_SCARH' }, { name = 'WEAPON_PISTOL' }
local voiture = { model = 'keyhawk' }
local complet = { weapons = { scar }, vehicles = { voiture } }
local photos = { WEAPON_SCARH = 'weapons/WEAPON_SCARH' }
local garage = { keyhawk = 'vehicles/keyhawk' }
local coloris = { WEAPON_SCARH = { famille = 'scar' } }
local function lobby()
    local lectures, journal = {}, {}
    local sb = F.sandbox({
        resource = 'gf_lobby', source = 65535,
        exports = {
            gf_thumbs = { Get = function(_, famille, noms)
                lectures[#lectures + 1] = { famille, noms }
                if lectures[famille] then
                    local action = lectures[famille]
                    lectures[famille] = nil
                    action()
                end
                local urls = {}
                for _, nom in ipairs(noms) do urls[nom] = famille .. '/' .. nom end
                return urls
            end },
        },
        globals = {
            GetResourceState = function(nom) return nom == 'gf_thumbs' and 'started' or 'missing' end,
            json = { decode = function() return coloris end },
            print = function(ligne) journal[#journal + 1] = ligne end,
        },
    })
    sb:load('server-data/resources/[sol]/gf_lobby/hub.lua')
    function sb:casier(data)
        local avant = #self.threads
        self:emit('gf_inventory:locker', data)
        if #self.threads > avant then self:runThread(avant + 1) end
    end
    sb:nuiCall('hubLocker', {})
    return sb, lectures, journal
end

local function message(data, armes, vehicules, nuances)
    return { type = 'hubLocker', data = {
        locker = data, photos = armes, vehiclePhotos = vehicules, coloris = nuances,
    } }
end

do
    local sb, lectures = lobby()
    sb:casier(complet)
    T.deepEqual(sb.nuiMessages[1], message(complet, photos, garage, coloris), 'premier affichage complet')
    local avant = #sb.threads
    for _ = 1, 30 do sb:casier(complet) end
    T.equal(#sb.threads - avant, 0, 'aucun fil pour 30 casiers dont la page garde les images')
    T.equal(#lectures, 2, 'aucune lecture supplémentaire à chaud')
    T.equal(#sb.nuiMessages, 31, 'les 30 confirmations serveur parviennent à la page')
    T.deepEqual(sb.nuiMessages[31], message(complet, {}, {}), 'photos et coloris envoyés une seule fois')
    local nouveau = { weapons = { scar, pistolet }, vehicles = { voiture } }
    sb:casier(nouveau)
    T.deepEqual(lectures[3], { 'weapons', { pistolet.name } }, 'seule la nouvelle photo est demandée')
    T.deepEqual(sb.nuiMessages[32], message(nouveau, { WEAPON_PISTOL = 'weapons/WEAPON_PISTOL' }, {}),
        'casier à jour, pas de réémission des photos déjà affichées')
end

for _, famille in ipairs({ 'weapons', 'vehicles' }) do
    local sb, lectures = lobby()
    lectures[famille] = function() sb:nuiCall('hubLockerClosed', {}) end
    sb:casier(complet)
    T.equal(#sb.nuiMessages, 0, 'fermeture pendant ' .. famille)
    T.equal(#lectures, famille == 'weapons' and 1 or 2, 'arrêt dès la fermeture pendant ' .. famille)
    sb:nuiCall('hubLocker', {})
    sb:casier(complet)
    T.deepEqual(sb.nuiMessages, { message(complet, photos, garage, coloris) },
        'réouverture après interruption pendant ' .. famille .. ' sans perte d’image')
end

do
    local sb, lectures = lobby()
    sb:emit('gf_inventory:locker', complet)
    sb:nuiCall('hubLockerClosed', {})
    sb:runThread(1)
    sb:casier(complet)
    T.equal(#sb.threads, 1, 'aucun fil supplémentaire une fois le casier fermé')
    T.equal(#lectures, 0, 'aucune lecture après fermeture')
    T.equal(#sb.nuiMessages, 0, 'aucun casier après fermeture')
end

do
    local sb, lectures = lobby()
    lectures.weapons = function()
        sb:nuiCall('hubLockerClosed', {})
        sb:nuiCall('hubLocker', {})
    end
    sb:casier(complet)
    T.equal(#sb.nuiMessages, 0, 'la réouverture ne reprend pas une lecture abandonnée')
    sb:casier(complet)
    T.deepEqual(sb.nuiMessages, { message(complet, photos, garage, coloris) },
        'la nouvelle ouverture reçoit ses propres photos')
    sb:emit('gf_thumbs:updated', 'weapons', scar.name)
    sb:casier(complet)
    T.deepEqual(sb.nuiMessages[#sb.nuiMessages], message(complet, photos, {}),
        'une arme photographiée à nouveau retrouve sa vignette')
    sb:emit('gf_thumbs:updated', 'vehicles', voiture.model)
    sb:casier(complet)
    T.deepEqual(sb.nuiMessages[#sb.nuiMessages], message(complet, {}, garage),
        'seule la vignette du véhicule est renouvelée')
end

do
    local sb, lectures = lobby()
    lectures.vehicles = function() sb:emit('gf_thumbs:updated', 'weapons', scar.name) end
    sb:casier(complet)
    T.deepEqual(sb.nuiMessages[1], message(complet, {}, garage, coloris),
        'aucune ancienne arme affichée après la lecture du garage')
    sb:casier(complet)
    T.deepEqual(sb.nuiMessages[2], message(complet, photos, {}),
        'seule la photo remplacée reste à envoyer')
end

for _, moment in ipairs({ 'avant', 'weapons', 'vehicles' }) do
    local sb, lectures = lobby()
    local actuel = { weapons = { pistolet } }
    local function remplacer() sb:casier(actuel) end
    if moment == 'avant' then
        sb:emit('gf_inventory:locker', complet)
        remplacer()
        sb:runThread(1)
    else
        lectures[moment] = remplacer
        sb:casier(complet)
    end
    local attendu = { avant = 1, weapons = 2, vehicles = 3 }
    T.equal(#lectures, attendu[moment], 'aucune lecture après remplacement ' .. moment)
    T.deepEqual(sb.nuiMessages, {
        message(actuel, { WEAPON_PISTOL = 'weapons/WEAPON_PISTOL' }, {}, coloris),
    }, 'le casier courant reste affiché après remplacement ' .. moment)
    sb:casier(complet)
    T.deepEqual(sb.nuiMessages[#sb.nuiMessages], message(complet, photos, garage),
        'les images du casier remplacé ne sont pas marquées livrées')
end

do
    local sb, lectures = lobby()
    lectures.weapons = function() sb:nuiCall('hubLocker', {}) end
    sb:casier(complet)
    T.deepEqual(sb.nuiMessages, { message(complet, photos, garage, coloris) },
        'un deuxième clic sans réponse serveur ne fait pas perdre le premier casier')
end

do
    local sb, lectures, journal = lobby()
    sb:casier(false)
    local vide = { weapons = 'absent', vehicles = { false, { model = 4 }, {} } }
    sb:casier(vide)
    sb.env.GetResourceState = function() return 'missing' end
    sb:casier(complet)
    T.equal(#sb.threads, 0, 'pas de fil pour un casier vide ou une ressource arrêtée')
    T.equal(#lectures, 0, 'aucune miniature disponible')
    T.deepEqual(sb.nuiMessages, { message(vide, {}, {}, coloris), message(complet, {}, {}) },
        'casier disponible sans miniatures')
    sb.env.GetResourceState = function() return 'started' end
    local get = sb.env.exports.gf_thumbs.Get
    sb.env.exports.gf_thumbs.Get = function(_, famille)
        if famille == 'weapons' then error('arrêt en cours') end
        return 'invalide'
    end
    sb:casier(complet)
    T.deepEqual(sb.nuiMessages[3], message(complet, {}, {}), 'erreurs de lecture sans blocage')
    T.check(#journal == 1 and journal[1]:find('arrêt en cours', 1, true), 'erreur de la ressource conservée au journal')
    sb.env.exports.gf_thumbs.Get = get
    sb:casier(complet)
    T.deepEqual(sb.nuiMessages[4], message(complet, photos, garage), 'nouvel essai après échec des deux familles')
end

T.finish('Miniatures du hub du lobby')
