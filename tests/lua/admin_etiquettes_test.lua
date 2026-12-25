-- Texture staff de 64 cases. Le profil de chaque personne est une vue qui
-- compte ses lectures d'UID, pour mesurer la recherche sans chronométrage.
package.path = (os.getenv('GF_ROOT') or '.') .. '/tests/lua/lib/?.lua;' .. package.path
local F = require('fivem')
local function noop() end
local function yes() return 1 end
local function no() return false end
local active, profiles, cards, draws, batches, buffers = {}, {}, {}, {}, {}, {}
local reads, bones, hidden, armour, health, dead = 0,0,{}, {}, {}, {}
local sb = F.sandbox({resource='gf_admin', source=65535, globals={
    GetResourceKvpInt = function() return 0 end,
    IsNuiFocused = no, IsPauseMenuActive = no, NetworkIsInSpectatorMode = no,
    CreateDui = yes, IsDuiAvailable = yes, DestroyDui = noop,
    CreateRuntimeTxd = yes, GetDuiHandle = yes, CreateRuntimeTextureFromDuiHandle = noop,
    GetAspectRatio = function() return 16/9 end,
    PlayerId = function() return 2 end,
    GetActivePlayers = function() return active end,
    NetworkGetEntityIsNetworked = yes,
    NetworkGetNetworkIdFromEntity = function(i) return i+100 end,
    GetPlayerPed = function(i) return i end,
    DoesEntityExist = yes,
    GetPedBoneCoords = function(i) bones=bones+1 return {x=i,y=0,z=100} end,
    GetScreenCoordFromWorldCoord = function(x) return not hidden[x], x, 0.5 end,
    GetEntityMaxHealth = function() return 200 end,
    GetEntityHealth = function(i) return health[i] or 180 end,
    GetPedArmour = function(i) return armour[i] or 50 end,
    IsEntityDead = function(i) return dead[i] end,
    json = { encode = function(t) return t end },
    SendDuiMessage = function(_, data)
        buffers[data]=true
        batches[#batches+1] = #data
        for _, v in ipairs(data) do
            assert(v.slot>=0 and v.slot<64)
            cards[v.slot] = v
        end
    end,
    DrawSpriteUv = function(_, _, x, _, _, _, u, v)
        local slot = (u*4) + (v*16)*4
        local card = assert(cards[slot])
        assert(card.uid==profiles[tostring(x+100)].uidValue, 'case attribuée à une autre personne')
        draws[#draws+1] = x
    end,
    Wait = coroutine.yield,
}})
sb:load('server-data/resources/[sol]/gf_admin/raccourcis.lua')
local tick = coroutine.wrap(sb.threads[1])
local function frame()
    reads, bones, draws = 0,0,{}
    return tick()
end
local function toggle() sb:nuiCall('raccourcis',{action='noms'}) end
local function recevoir()
    local message = assert(sb.sent[#sb.sent])
    assert(message.nom == 'gf_admin:demandeIdentites' and message.args[1] > 0)
    sb:emit('gf_admin:identites',profiles,message.args[1])
end
local function profile(i, uid)
    profiles[tostring(i+100)] = setmetatable({uidValue=uid, nom='J'..i}, {__index=function(t, key)
        if key=='uid' then reads=reads+1 return t.uidValue end
    end})
end
for id=1,65 do active[id]=id profile(id, 1000+id) end
assert(frame()>0)
sb:emit('gf_admin:enService',true,true)
toggle()
sb.env.source=12
sb.env.TriggerEvent('gf_admin:identites',profiles)
frame()
local unknown = bones
assert(#draws==0 and #batches==0 and #sb.sent==1)
recevoir()
frame()
assert(#draws==0 and batches[1]==64, 'une image avant de montrer les nouvelles fiches')
frame()
local cost = reads
assert(#draws==64 and draws[1]==2 and draws[2]==1 and draws[64]==64)
assert(#batches==1, 'fiches inchangées')
-- Une case indisponible est libérée en fin de trame, pas en cours de parcours.
hidden[7]=true
frame()
assert(#draws==63 and #batches==1)
frame()
assert(#draws==63 and batches[2]==1 and cards[6].uid==1065)
frame()
assert(#draws==64 and draws[64]==65)
-- Ordre des joueurs modifié, projection à jour et profil changé sur le même UID.
active[1],active[65]=65,1
armour[1],health[2],dead[3]=11,145,true
profiles['104'].nom='Renommé'
profiles['105'].avatar='photo'
frame()
assert(draws[1]==2 and draws[2]==65 and draws[64]==1 and batches[3]==5)
assert(cards[1].armure==11 and cards[0].vie==45 and cards[2].vie==0)
assert(cards[3].nom=='Renommé' and cards[4].avatar=='photo')
-- Réattribution du numéro serveur à un nouvel UID. Jamais de fiche héritée.
sb:advance(999)
frame()
assert(#batches==3 and #sb.sent==1)
sb:advance(1)
frame()
assert(batches[4]==64 and #sb.sent==1)
sb:advance(1000)
frame()
assert(batches[5]==64 and #sb.sent==2)
profile(5,5005)
recevoir()
frame()
assert(#draws==63)
frame()
assert(#draws==63 and batches[6]==1)
frame()
assert(#draws==64 and cards[4].uid==5005)
local allocations=0
for _ in pairs(buffers) do allocations=allocations+1 end
assert(allocations==1, 'tampons de mises à jour successives : '..allocations)
toggle()
toggle()
frame()
assert(#draws==0)
recevoir()
frame()
assert(#draws==0 and batches[7]==64)
sb:emit('gf_admin:enService',false)
assert(frame()>0 and #draws==0)
print(('Étiquettes, 65 joueurs pour 64 cases : %d lectures UID par image stable, %d projections sans profil')
    :format(cost,unknown))
assert(cost<=65 and unknown==0)
