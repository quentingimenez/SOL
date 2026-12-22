-- Le casier du hub et le menu Échap reçoivent le même événement d'inventaire.
-- Les fils sont différés pour simuler un changement de page avant ou pendant Get.
package.path = (os.getenv('GF_ROOT') or '.') .. '/tests/lua/lib/?.lua;' .. package.path
local T = require('assert')
local F = require('fivem')

local scar = { id = 'scar', name = 'WEAPON_SCARH', accessories = { sight = {} } }
local neuf = { id = 'neuf', name = 'WEAPON_PISTOL', accessories = { clip = {} } }
local ancien = { weapons = { scar }, equipped = { scar.id } }
local actuel = { weapons = { neuf, scar }, equipped = { neuf.id } }
local function rien() end

local function menu()
    local appels = {}
    local sb = F.sandbox({
        resource = 'gf_menu',
        exports = {
            gf_ui = { PushLayer = rien, PopLayer = rien },
            gf_thumbs = { Get = function(_, famille, noms)
                appels[#appels + 1] = { famille, noms }
                if appels.pendant then
                    local action = appels.pendant
                    appels.pendant = nil
                    action()
                end
                return { [noms[1]] = 'photo' }
            end },
        },
        globals = {
            LocalPlayer = { state = { gf_mode = 'lobby' } },
            DisableFrontendThisFrame = rien, DisableControlAction = rien, SetNuiFocusKeepInput = rien,
            IsDisabledControlJustPressed = function() return true end,
            GetResourceState = function(nom) return nom == 'gf_thumbs' and 'started' or 'missing' end,
        },
    })
    sb:load('server-data/resources/[sol]/gf_menu/config.lua')
    sb:load('server-data/resources/[sol]/gf_menu/client.lua')
    sb:nuiCall('ready', {})

    function sb:casier()
        self:advance(self.env.Config.ReopenDelayMs)
        self:runThread(1)
        T.check(self:nuiCall('locker', {}).ok, 'casier autorisé')
    end
    function sb:catalogues()
        local affiches = {}
        for _, msg in ipairs(self.nuiMessages) do
            if msg.type == 'locker' or msg.type == 'armory' then affiches[#affiches + 1] = msg end
        end
        return affiches
    end
    function sb:demandes()
        local n = 0
        for _, msg in ipairs(self.sent) do
            if msg.nom == 'gf_inventory:requestLocker' then n = n + 1 end
        end
        return n
    end
    return sb, appels
end

do
    local sb, appels = menu()
    sb:nuiCall('locker', {}) -- un clic NUI en retard ne doit pas réactiver le casier
    T.equal(sb:demandes(), 0, 'aucune requête au serveur une fois le menu fermé')
    sb:emit('gf_inventory:locker', ancien)
    sb:emit('gf_inventory:locker', actuel)
    sb:emit('gf_inventory:adminData', { scar })
    T.equal(#sb.threads, 1, 'menu fermé, seule la boucle Échap existe')
    for i = 2, #sb.threads do sb:runThread(i) end
    T.equal(#appels, 0, 'aucune demande de photos en double avec le hub')
    sb:emit('gf_menu:openAccessories', neuf.id)
    T.equal(sb.nuiMessages[1].data.accessoire, neuf, 'le hub ouvre les accessoires du dernier casier')
    sb:emit('gf_inventory:locker', ancien)
    sb:emit('gf_inventory:adminData', { scar })
    T.equal(#sb.threads, 1, 'aucun chargement au-dessus des accessoires du hub')
    sb:nuiCall('close', {})
    sb:emit('gf_menu:openAccessories', neuf.id)
    T.equal(sb.nuiMessages[#sb.nuiMessages].type, 'close', 'une arme sortie du casier reste inaccessible')
end

-- Le serveur peut ignorer le second clic dans la fenêtre de 300 ms.
-- Ne pas invalider la seule réponse pendant le chargement de ses photos.
for _, quand in ipairs({ 'avant', 'pendant' }) do
    local sb, appels = menu()
    sb:casier()
    sb:emit('gf_inventory:locker', ancien)
    local function doubleClic()
        sb:advance(100)
        T.check(sb:nuiCall('locker', {}).ok, 'clic accepté ' .. quand .. ' Get')
    end
    if quand == 'avant' then doubleClic() else appels.pendant = doubleClic end
    sb:runThread(2)
    T.equal(sb:demandes(), 1, 'aucune requête supplémentaire ' .. quand .. ' Get')
    T.deepEqual(sb:catalogues(), { { type = 'locker', data = ancien, photos = { [scar.name] = 'photo' } } },
        'casier affiché après le double clic ' .. quand .. ' Get')
    sb:advance(300)
    T.check(sb:nuiCall('locker', {}).ok, 'nouvel accès après réponse')
    T.equal(sb:demandes(), 2, 'nouvelle demande après réponse')
    sb:emit('gf_inventory:locker', actuel)
    sb:runThread(3)
    T.deepEqual(sb:catalogues()[2], { type = 'locker', data = actuel, photos = { [neuf.name] = 'photo' } },
        'aucun cache de l’ancien équipement')
end

do
    local sb, appels = menu()
    sb:emit('gf_inventory:openAdmin', { scar })
    appels.pendant = function()
        sb:advance(300)
        T.check(sb:nuiCall('locker', {}).ok, 'passage au casier pendant la lecture des photos admin')
        sb:emit('gf_inventory:locker', actuel)
    end
    sb:runThread(2)
    T.equal(sb:demandes(), 1, 'les photos de l’armurerie ne bloquent pas le casier')
    sb:runThread(3)
    T.deepEqual(sb:catalogues(), { { type = 'locker', data = actuel, photos = { [neuf.name] = 'photo' } } },
        'le casier remplace l’armurerie')
end

-- Un clic à chaud recrée le panneau « Chargement » même si les photos
-- viennent du cache. Regrouper les clics suivants sur un seul envoi utile.
do
    local sb = menu()
    sb:casier()
    sb:advance(40)
    sb:emit('gf_inventory:locker', ancien)
    sb:runThread(2)
    local delais = #sb.timeouts
    for _ = 1, 29 do
        sb:advance(10)
        T.check(sb:nuiCall('locker', {}).ok, 'chaque clic obtient son accusé')
    end
    T.equal(sb:demandes(), 1, 'aucune requête prématurée après une réponse en cache')
    T.equal(#sb.timeouts - delais, 1, 'les clics partagent un seul délai')
    sb:advance(9)
    T.equal(sb:demandes(), 1, 'le délai démarre à la réception de la réponse')
    sb:advance(1)
    T.equal(sb:demandes(), 2, 'un seul rafraîchissement dès 300 ms')
    sb:emit('gf_inventory:locker', actuel)
    sb:runThread(3)
    T.equal(sb:catalogues()[2].data, actuel, 'la nouvelle sélection est affichée')
    sb:advance(1000)
    T.equal(sb:demandes(), 2, 'aucune répétition automatique')
end

for _, action in ipairs({ 'fermer', 'admin', 'mode', 'réponse', 'interdit' }) do
    local sb = menu()
    sb:casier()
    sb:nuiCall('locker', {})
    if action == 'fermer' then sb:nuiCall('close', {})
    elseif action == 'admin' then sb:emit('gf_inventory:openAdmin', { scar })
    elseif action == 'mode' then sb:emit('gf_core:modeChanged', 'domination')
    elseif action == 'réponse' then sb:emit('gf_inventory:locker', actuel)
    else sb.env.LocalPlayer.state.gf_mode = 'attack' end
    sb:advance(300)
    T.equal(sb:demandes(), 1, 'aucune demande différée devenue inutile ou interdite : ' .. action)
    if action == 'interdit' then
        sb.env.LocalPlayer.state.gf_mode = 'domination'
        T.check(sb:nuiCall('locker', {}).ok, 'le casier redevient accessible')
        T.equal(sb:demandes(), 2, 'le refus du rappel ne bloque pas la consultation suivante')
    end
end

do
    local sb = menu()
    sb:casier()
    sb:nuiCall('locker', {})
    sb:advance(300)
    T.equal(sb:demandes(), 2, 'un second clic relance si la première demande est sans réponse')
    sb:nuiCall('locker', {})
    sb:advance(100)
    sb:emit('gf_inventory:adminData', { scar })
    sb:advance(299)
    T.equal(sb:demandes(), 2, 'une attribution récente repousse la prochaine consultation')
    sb:advance(1)
    T.equal(sb:demandes(), 3, 'la demande reste unique après une attribution')
end

do
    local sb, appels = menu()
    sb:casier()
    sb:emit('gf_inventory:locker', ancien)
    sb:emit('gf_inventory:locker', actuel)
    sb:runThread(3)
    sb:runThread(2)
    T.deepEqual(appels, { { 'weapons', { neuf.name, scar.name } } }, 'seul le dernier lot est demandé')
    T.deepEqual(sb:catalogues(), { { type = 'locker', data = actuel, photos = { [neuf.name] = 'photo' } } },
        'casier actif complet, ancienne réponse ignorée')
end

do
    local sb, appels = menu()
    sb:emit('gf_inventory:openAdmin', { scar })
    appels.pendant = function()
        sb:emit('gf_inventory:adminData', { neuf })
        sb:runThread(3)
    end
    sb:runThread(2)
    T.equal(#appels, 2, 'nouvel inventaire admin pendant le chargement du premier')
    T.deepEqual(sb:catalogues(), { { type = 'armory', data = { neuf }, photos = { [neuf.name] = 'photo' } } },
        'seule la dernière réponse admin est affichée')
end

do
    local sb, appels = menu()
    sb:casier()
    sb:emit('gf_inventory:locker', ancien)
    appels.pendant = function()
        sb.env.LocalPlayer.state.gf_mode = 'domination'
        sb:emit('gf_core:modeChanged', 'domination')
        sb:casier()
    end
    sb:runThread(2)
    T.equal(#sb:catalogues(), 0, 'réouverture du casier pendant Get, aucun affichage périmé')
    sb:emit('gf_inventory:locker', actuel)
    sb:runThread(3)
    T.equal(sb:catalogues()[1].data, actuel, 'réouverture suivie du casier courant')
end

do
    local sb, appels = menu()
    sb:emit('gf_inventory:openAdmin', { scar })
    sb:nuiCall('close', {})
    sb:runThread(2)
    T.equal(#appels, 0, 'fermeture avant le début du chargement')
    sb:casier()
    sb:emit('gf_inventory:adminData', { neuf })
    T.equal(#sb.threads, 2, 'une réponse admin tardive ne remplace pas le casier')
    sb:emit('gf_inventory:locker', { weapons = {} })
    T.equal(#sb.threads, 2, 'aucun fil pour un casier vide')
    T.equal(#appels, 0, 'casier vide, aucun appel de miniatures')
    T.deepEqual(sb:catalogues(), { { type = 'locker', data = { weapons = {} }, photos = {} } },
        'un casier vide efface la liste')
    sb.env.GetResourceState = function() return 'missing' end
    sb:emit('gf_inventory:locker', actuel)
    T.equal(#sb.threads, 2, 'aucun fil quand les miniatures sont indisponibles')
    T.deepEqual(sb:catalogues()[2], { type = 'locker', data = actuel, photos = {} },
        'les données restent disponibles si gf_thumbs est arrêté')
end

do
    local sb = menu()
    sb:casier()
    sb.env.exports.gf_thumbs.Get = function() error('arrêt de gf_thumbs') end
    sb:emit('gf_inventory:locker', ancien)
    sb:runThread(2)
    sb:nuiCall('locker', {})
    sb:advance(300)
    T.equal(sb:demandes(), 2, 'une erreur de photos ne bloque pas une nouvelle demande')
    sb.env.exports.gf_thumbs.Get = function() return false end
    sb:emit('gf_inventory:locker', actuel)
    sb:runThread(3)
    T.deepEqual(sb:catalogues(), {
        { type = 'locker', data = ancien, photos = {} },
        { type = 'locker', data = actuel, photos = {} },
    }, 'catalogue transmis même si la lecture échoue ou rend une réponse invalide')
end

T.finish('Miniatures du menu')
