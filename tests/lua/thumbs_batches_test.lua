-- Les délais réseau ne doivent jamais faire passer une photo existante pour absente.
-- Une photo livrée avec la ressource (fichier local) ne passe jamais par le serveur,
-- sauf si elle a été refaite pendant la session (gf_thumbs:updated).
local root = os.getenv('GF_ROOT') or '.'
local path = root .. '/server-data/resources/[sol]/gf_thumbs/'
local handlers, exported, batches = {}, {}, {}
local timeout, fail, perime = nil, false, false
local fichiers = { ['thumbs/weapons/VIDE.png'] = '' }
local stub = function() end
local env = setmetatable({
    Config = { AutoCapture = false, Folder = 'thumbs' },
    GetCurrentResourceName = function() return 'gf_thumbs' end,
    LoadResourceFile = function(res, chemin) return res == 'gf_thumbs' and fichiers[chemin] or nil end,
    LocalPlayer = { state = {} },
    exports = setmetatable({}, { __call = function(_, name, fn) exported[name] = fn end }),
    RegisterNetEvent = function(name, fn) handlers[name] = fn end,
    RegisterNUICallback = stub, CreateThread = stub,
    GetResourceKvpString = stub,
    vector3 = function(x, y, z) return { x = x, y = y, z = z } end,
    Wait = stub,
    promise = { new = function()
        return { resolve = function(self, value) self.value = value end }
    end },
    SetTimeout = function(_, fn) timeout = fn end,
    Citizen = { Await = function(p)
        if not p.value then timeout() end
        return p.value
    end },
    TriggerServerEvent = function(name, req, kind, ids)
        if name ~= 'gf_thumbs:request' then return end
        batches[#batches + 1] = #ids
        if fail then return end
        local result = {}
        for _, id in ipairs(ids) do result[id] = 'photo-' .. id end
        if perime then
            handlers['gf_thumbs:updated'](kind, ids[1])
            result[ids[1]]=perime=='remplacee' and 'ancienne' or nil
        end
        handlers['gf_thumbs:data'](req, kind, result)
    end,
}, { __index = _G })
-- FiveM utilise p:resolve(...), la fonction stockée reçoit implicitement p.
assert(loadfile(root .. '/server-data/resources/[sol]/gf_core/crash_marker.lua', 't', env))()
env.GetGameTimer = env.GetGameTimer or function() return 0 end
env.GlobalState = env.GlobalState or {}
assert(loadfile(root .. '/server-data/resources/[sol]/gf_thumbs/index.lua', 't', env))()
assert(loadfile(path .. 'base64.lua', 't', env))()
fichiers['thumbs/weapons/LOCAL1.png']=assert(env.Base64.decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII='))
fichiers['thumbs/weapons/COUPE.png']=fichiers['thumbs/weapons/LOCAL1.png']:sub(1,21)
assert(loadfile(path .. 'client.lua', 't', env))()
local ids = {}
for i = 1, 20 do ids[i] = tostring(i) end
local photos, complete = exported.Get('weapons', ids)
assert(complete and photos['20'] == 'photo-20', 'toutes les photos')
assert(#batches == 3 and batches[1] == 8 and batches[2] == 8 and batches[3] == 4, 'lots limités')
fail = true
local missing, ok = exported.Get('weapons', { 'late' })
assert(not ok and not missing.late, 'délai signalé')
fail = false
local retried, success = exported.Get('weapons', { 'late' })
assert(success and retried.late == 'photo-late', 'nouvel essai après délai')
batches = {}
local locales = exported.Get('weapons', { 'LOCAL1' })
assert(locales.LOCAL1 == 'https://cfx-nui-gf_thumbs/thumbs/weapons/LOCAL1.png', 'photo locale : ' .. tostring(locales.LOCAL1))
assert(#batches == 0, 'photo locale servie sans requête')
handlers['gf_thumbs:updated']('weapons', 'LOCAL1')
local refaite = exported.Get('weapons', { 'LOCAL1' })
assert(refaite.LOCAL1 == 'photo-LOCAL1' and #batches == 1, 'photo refaite demandée au serveur')
local reparer=exported.Get('weapons',{'VIDE','COUPE'})
assert(reparer.VIDE=='photo-VIDE' and reparer.COUPE=='photo-COUPE','fichiers absents du cache local s’ils sont illisibles')
for _,nom in ipairs({'absente','remplacee'}) do
    perime=nom
    local images,termine=exported.Get('weapons',{nom,nom..'OK'})
    assert(not termine and not images[nom],'réponse antérieure écartée pour '..nom)
    assert(images[nom..'OK']=='photo-'..nom..'OK','réponse valable du même lot')
    perime=false
    local essais=#batches
    images,termine=exported.Get('weapons',{nom,nom..'OK'})
    assert(termine and images[nom]=='photo-'..nom,'nouvelle photo demandée après mise à jour')
    assert(#batches==essais+1 and batches[#batches]==1,'seule la photo remplacée est redemandée')
end
print('Photos : lots, reprise après délai et photos locales vérifiés')
