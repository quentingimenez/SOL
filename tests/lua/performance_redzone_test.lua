-- Boucle du vrai client Redzone. On compte les appels natifs sur une image
-- avec 47 autres joueurs et on contrôle chaque protection sur cette image.
package.path = (os.getenv('GF_ROOT') or '.') .. '/tests/lua/lib/?.lua;' .. package.path
local T, F = require('assert'), require('fivem')
local function vec(x, y, z)
    return setmetatable({x=x, y=y, z=z or 0}, {
        __sub = function(a, b) return vec(a.x-b.x, a.y-b.y, a.z-b.z) end,
        __len = function(a) return math.sqrt(a.x^2 + a.y^2 + a.z^2) end,
    })
end
local actifs, x, vitesse, vehicule, touche, ejecte = {}, {}, {}, 0, nil, false
for id = 0, 47 do actifs[id+1] = id end
local lectures, vitesses, protections, controles, morts, enVoiture, consigne, garage
local sb = F.sandbox({
    resource = 'gf_redzone',
    exports = { gf_core = {
        GiveModeVehicle = function() vehicule = 500 return vehicule end,
        DeleteModeVehicle = function() vehicule = 0 end,
    } },
    globals = {
        vector2 = vec, vector3 = vec, PlayerId = function() return 0 end, PlayerPedId = function() return 100 end,
        GetActivePlayers = function() return actifs end,
        GetPlayerPed = function(id) return 100 + id end,
        GetEntityCoords = function(ped)
            if ped > 100 and ped < 500 then lectures = lectures + 1 end
            return vec(200 + (x[ped] or 10), 50, 20)
        end,
        GetEntityVelocity = function(ped)
            vitesses = vitesses + 1
            return vec(vitesse[ped] or 0, 0)
        end,
        SetEntityCanBeDamaged = function(ped, oui) protections[ped] = oui end,
        IsEntityDead = function() morts = morts + 1 return false end,
        IsPedInAnyVehicle = function() enVoiture = enVoiture + 1 return not ejecte and vehicule ~= 0 end,
        GetVehiclePedIsIn = function() return ejecte and 0 or vehicule end,
        IsPedInVehicle = function(_, id) return not ejecte and vehicule == id end,
        DoesEntityExist = function(id) return id == vehicule end,
        GetEntitySpeed = function() return 0 end,
        DisableControlAction = function(_, id) controles[id] = true end,
        IsControlJustPressed = function(_, id) return touche == id end,
        IsDisabledControlJustPressed = function(_, id) return touche == id end,
        DrawMarker = function(id) if id == 36 then garage = true end end,
        AddTextComponentSubstringPlayerName = function(msg)
            if msg:find('Rejoins', 1, true) then consigne = true end
        end,
    },
})
local function noop() end
for _, nom in ipairs({
    'AddBlipForRadius', 'AddBlipForCoord', 'SetBlipColour', 'SetBlipSprite', 'SetBlipAlpha', 'SetBlipScale',
    'SetBlipRoute', 'SetBlipRouteColour', 'SetBlipAsShortRange', 'BeginTextCommandSetBlipName',
    'EndTextCommandSetBlipName', 'RemoveBlip',
    'SetTextFont', 'SetTextScale', 'SetTextColour', 'SetTextOutline', 'SetTextCentre', 'BeginTextCommandDisplayText',
    'EndTextCommandDisplayText', 'DisablePlayerFiring', 'SetEntityCoords',
}) do sb.env[nom] = noop end
for _, fichier in ipairs({'regles', 'client'}) do
    sb:load('server-data/resources/[sol]/gf_redzone/' .. fichier .. '.lua')
end
sb:advance(5000)
local prochainFil = 2
local function image()
    lectures, vitesses, protections, controles, morts, enVoiture = 0, 0, {}, {}, 0, 0
    consigne, garage = false, false
    sb:runThread(1)
    while sb.threads[prochainFil] do
        sb:runThread(prochainFil)
        prochainFil = prochainFil + 1
    end
end
local function tousProteges()
    for ped = 101, 147 do T.equal(protections[ped], false, 'protection de la cible ' .. ped) end
    T.equal(lectures, 0, 'aucune position distante si le tir est interdit')
end

sb:emit('gf_redzone:map', {
    name = 'Test', center = vec(200, 50, 20), radius = 50, vehicle = 'bison', garages = { vec(263, 50, 20) },
})
x[100] = 60
image()
tousProteges()
T.equal(vitesses, 0, 'hors zone, aucune vitesse nécessaire')
T.equal(morts, 1, 'une seule lecture de la mort à pied')
T.equal(enVoiture, 1, 'une seule lecture du véhicule à pied')
T.check(controles[24] and not protections[100] and sb.provided.CasierAutorise(), 'hors zone, tir bloqué et casier ouvert')
T.check(garage and consigne, 'à pied devant le garage, icône et consigne de retour')

-- E au bord exact du point véhicule, puis F dans la zone. La protection de
-- la victime locale est indépendante de son droit de tirer depuis la voiture.
touche = 38
image()
T.equal(vehicule, 500, 'E à la limite du garage')
touche = nil
image()
T.check(not garage and not consigne, 'en voiture hors zone, ni garage ni consigne piétonne')
touche, x[100] = nil, 10
image()
tousProteges()
T.equal(vitesses, 1, 'en voiture dans la zone, seule ma vitesse est lue')
T.check(controles[69] and protections[100] and not sb.provided.CasierAutorise(), 'en voiture, touchable sans tirer')
touche = 75
image()
T.check(controles[75] and vehicule == 0 and protections[101], 'F rétablit le tir sur la même image')
T.check(not controles[69], 'aucun blocage de conduite après F')

touche, x[100] = 38, 60
sb:advance(1999)
image()
T.equal(vehicule, 0, 'E reste limité pendant deux secondes')
sb:advance(1)
image()
T.equal(vehicule, 500, 'E fonctionne à la fin exacte du délai')
touche, ejecte = nil, true
image()
T.equal(vehicule, 0, 'la voiture disparaît aussi en cas d’éjection')
ejecte = false

-- Le tireur sur la ligne peut tirer, la victime sur la ligne reste protégée.
touche, x[100], x[101], x[102], x[103], x[104] = nil, 50, 49.5, 49.5, 50, 0
vitesse[101], vitesse[102], vitesse[104] = 7, -7, 500
image()
T.equal(lectures, 47, 'une position par cible quand le tir est permis')
T.equal(vitesses, 45, 'ni le centre, ni la ligne ne nécessitent la vitesse')
T.check(not controles[24] and not protections[100], 'limite exacte du tireur')
T.check(not protections[101] and protections[102], 'sortie et entrée en sprint')
T.check(not protections[103] and protections[104], 'limite et centre de la zone')
x[100] = 50.01
image()
tousProteges()
T.check(not sb.provided.CasierAutorise(), 'pas de casier dans la marge')
sb:emit('gf_redzone:clear')
for ped = 100, 147 do T.equal(protections[ped], true, 'sortie du mode, joueur ' .. ped) end
image()
T.check(not next(protections) and lectures == 0 and vitesses == 0, 'aucun traitement hors du mode')
T.finish('Redzone, client à 48 joueurs')
