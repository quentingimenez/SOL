-- La réception des photos ne bloque pas les munitions et ne répète pas la requête.
local handlers, messages, calls, timers = {}, {}, {}, {}
local relais, reponse = {}, nil
local available, loading, checks = true, true, 0
local env = setmetatable({
    joaat = function() return 1 end,
    RegisterNetEvent = function(name, fn) handlers[name] = fn end,
    AddEventHandler = function(name, fn) handlers[name] = fn end,
    RegisterNUICallback = function() end,
    RegisterCommand = function() end,
    RegisterKeyMapping = function() end,
    SetNuiFocus = function() end,
    SetNuiFocusKeepInput = function() end,
    GetResourceKvpString = function() return nil end,
    SendNUIMessage = function(message) messages[#messages + 1] = message end,
    TriggerEvent = function(nom, msg)
        if nom == 'gf_ui:hudMessage' then relais[#relais + 1] = { msg = msg, nui = #messages } end
    end,
    GetResourceState = function() checks=checks+1 return available and 'started' or 'stopped' end,
    CreateThread = function(fn) if not loading then fn() end end,
    SetTimeout = function(_, fn) timers[#timers + 1] = fn end,
    exports = {},
}, { __index = _G })

local provided = {}
setmetatable(env.exports, {
    __call = function(_, name, fn) provided[name] = fn end,
})
env.exports.gf_thumbs = { Get = function(_, kind, names)
    calls[#calls + 1] = { kind = kind, names = names }
    return reponse or { WEAPON_GHOSTFAIR = 'data:image/png;base64,photo' }
end }

local root = os.getenv('GF_ROOT') or '.'
local layersChunk, layersErr = loadfile(root .. '/server-data/resources/[sol]/gf_ui/layers.lua', 't', env)
assert(layersChunk, layersErr)
layersChunk()
-- prefs.lua : module pur des préférences d'affichage, chargé avant client.lua.
assert(loadfile(root .. '/server-data/resources/[sol]/gf_ui/prefs.lua', 't', env))()
local chunk, err = loadfile(root .. '/server-data/resources/[sol]/gf_ui/client.lua', 't', env)
assert(chunk, err)
chunk()
loading = false
local weapons = {
    { key = '1', name = 'WEAPON_GHOSTFAIR', active = true, clip = 30 },
    { key = '2', name = 'WEAPON_PISTOL', active = false },
}
handlers['gf_ui:weapons'](weapons)
assert(#calls == 1 and #calls[1].names == 2)
assert(messages[1].type == 'weapons' and messages[2].type == 'weapon_photos')
-- La vidéo de killcam reçoit la même photo, après la page du jeu.
assert(relais[2].msg == messages[2] and relais[2].nui == 2)
local photos = provided.GetHudState().photos
assert(photos.WEAPON_GHOSTFAIR == 'data:image/png;base64,photo')
photos.WEAPON_GHOSTFAIR = nil
assert(provided.GetHudState().photos.WEAPON_GHOSTFAIR, 'copie indépendante')
weapons[1].clip = 29
handlers['gf_ui:weapons'](weapons)
assert(#calls == 1 and messages[#messages].data[1].clip == 29)
checks=0
for i=1,100 do
    weapons[1].clip = i%30
    handlers['gf_ui:weapons'](weapons)
    assert(messages[#messages].data[1].clip==i%30)
end
assert(checks==0 and #calls==1,'relectures de la ressource pendant les tirs : '..checks)
handlers['gf_ui:weapons']({{name='arme/../invalide'},{},{name=false}})
assert(checks==0 and #calls==1)
handlers['gf_ui:weapons'](weapons)
reponse = { WEAPON_GHOSTFAIR = false, WEAPON_PISTOL = 'data:image/png;base64,pistolet' }
handlers['gf_thumbs:updated']('weapons', 'WEAPON_GHOSTFAIR')
timers[#timers]()
assert(#calls == 2 and calls[2].names[1] == 'WEAPON_GHOSTFAIR')
assert(checks==1)
photos = provided.GetHudState().photos
assert(photos.WEAPON_GHOSTFAIR == nil and photos.WEAPON_PISTOL == 'data:image/png;base64,pistolet')
reponse = nil
handlers['gf_ui:weapons'](nil)
available = false
handlers['gf_ui:weapons']({ { name = 'WEAPON_SMG' } })
assert(#calls == 2)
available = true
handlers['gf_ui:loadout_open']({ weapons = { { name = 'WEAPON_SMG' } } })
assert(#calls == 3 and calls[3].names[1] == 'WEAPON_SMG')
handlers['gf_ui:loadout_close']()
local previous=env.exports.gf_thumbs.Get
env.exports.gf_thumbs.Get=function() error('redémarrage') end
local autre={{name='TEST'},{name='TEST'},{name='TEST2'}}
handlers['gf_ui:weapons'](autre)
env.exports.gf_thumbs.Get=previous
checks=0
handlers['gf_ui:weapons'](autre)
assert(#calls==4 and table.concat(calls[4].names,',')=='TEST,TEST2' and checks==1)
print('Photos du HUD : chargement, cache, actualisation et munitions vérifiés')
