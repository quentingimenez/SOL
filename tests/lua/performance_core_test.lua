local dir = (os.getenv('GF_ROOT') or '.') .. '/server-data/resources/[sol]/gf_core/'
local threads, handlers = {}, {}
local reads, lists, peds, hits, collisions, speeds, vehicles = 0,0,0,0,0,0,0
local mode, vehicle, speed = 'attack', 20, 10
local distance,passenger,absent = 1,nil,nil
local firing=0
local contacts = {}
local function noop() end
local env = setmetatable({
    Config = {WeaponSlots=0, Weapons={a={name='A',label='Arme A'},b={name='B',label='Arme B'},
        d={name='D',label='Arme B'}}, DisableVehicleCollisions=true},
    joaat = function(name) return name == 'A' and 1 or name == 'B' and 2 or name == 'D' and 4 or 3 end,
    CrashMarker = {new=function() return {recover=noop} end},
    GFChute = {appliquer=noop},
    CreateThread = function(fn) threads[#threads+1] = coroutine.wrap(fn) end,
    RegisterNetEvent = function(name, fn) handlers[name] = fn end,
    Wait = coroutine.yield,
    LocalPlayer = {state=setmetatable({}, {__index=function()
        reads = reads+1
        return mode
    end})},
    PlayerId = function() return 1 end,
    PlayerPedId = function() return 11 end,
    GetActivePlayers = function() lists = lists+1 return {1,2,3} end,
    GetPlayerPed = function(id) peds = peds+1 return id==absent and 0 or id+10 end,
    SetPedSuffersCriticalHits = function(_, on) assert(not on) hits = hits+1 end,
    GetVehiclePedIsIn = function(id, last) assert(id==11 and last==false) vehicles = vehicles+1 return vehicle end,
    GetGamePool = function() return {20, 21} end,
    GetEntitySpeed = function() speeds = speeds+1 return speed end,
    IsPedInAnyVehicle = function(id, entering) assert(entering==false) return id == passenger or id == 11 and vehicle ~= 0 end,
    DisablePlayerFiring = function(id, on) assert(id==1 and on) firing=firing+1 end,
    SetEntityNoCollisionEntity = function(a, b, frame)
        assert(frame)
        collisions = collisions+1
        contacts[#contacts+1] = {a,b}
    end,
}, {__index=function(_, k) return _G[k] or noop end})
-- Simule la norme de la différence de deux vecteurs.
env.GetEntityCoords = function(id)
    return setmetatable({id=id}, {__sub=function(a)
        return setmetatable({}, {__len=function() return a.id == 21 and 100 or distance end})
    end})
end
for _, file in ipairs({'ecrasement', 'client'}) do
    assert(loadfile(dir .. file .. '.lua', 't', env))()
end
local frame = threads[#threads-1]
local function paire(a,b)
    assert(#contacts == 2, 'une seule paire de collisions attendue')
    local x,y = contacts[1],contacts[2]
    assert((x[1]==a and x[2]==b or x[1]==b and x[2]==a)
        and y[1]==x[2] and y[2]==x[1], 'les deux sens de collision attendus entre '..a..' et '..b)
end
assert(frame()==0 and hits==3 and collisions==4)
assert(reads==1 and lists==1 and peds==2 and vehicles==1,
    ('mode %d, listes %d, personnages %d, véhicule %d'):format(reads,lists,peds,vehicles))
vehicle, mode = 0, 'redzone'
contacts={}
frame()
assert(collisions==6 and speeds==2 and hits==6)
paire(11,20)
vehicle, speed = 20, 0
frame()
assert(collisions==6 and hits==9)
mode = 'domination'
frame()
assert(collisions==6 and hits==12 and reads==4)
assert(firing==0)
env.GetGamePool = function() return {20,21,22} end
contacts={}
frame()
assert(collisions==8 and hits==15)
paire(20,22)
collisions,hits=6,12
env.GetGamePool = function() return {20,21} end
env.Config.DisableVehicleCollisions=false
mode, speed, distance = 'attack', 1.5, 1
frame()
assert(collisions==6 and hits==15)
speed, distance = 1.51, 12
frame()
assert(collisions==6 and hits==18)
distance, passenger = 11.99, 12
contacts={}
frame()
assert(collisions==8 and hits==21)
paire(20,13)
absent = 3
frame()
assert(collisions==8 and hits==23)
vehicle, speed, absent, passenger = 0, 1.5, nil, nil
frame()
assert(collisions==8 and hits==26)
speed, distance = 1.51, 12
local avant = speeds
frame()
assert(collisions==8 and speeds==avant)
distance=11.99
contacts={}
frame()
assert(collisions==10 and speeds==avant+1)
paire(11,20)
mode='lobby'
local total=vehicles
frame()
assert(vehicles==total and collisions==10 and firing==1)
mode='redzone'
handlers['gf_core:setProtected'](true)
frame()
assert(firing==2)
handlers['gf_core:setProtected'](false)
print('Core : parcours unique, protections et distances vérifiés')

-- Tirs, changement de chargeur et disparition d'un emplacement. Le dernier
-- message ne doit jamais être modifié après envoi, même en cas de réutilisation.
local clip, capacity, selected, missing, other, visible, dead = 30,30,1,nil,10,true,false
local sent, encoded = {},0
env.IsEntityVisible = function() return visible end
env.IsEntityDead = function() return dead end
env.GetSelectedPedWeapon = function() return selected end
env.HasPedGotWeapon = function(_, hash) return hash ~= missing end
env.GetAmmoInClip = function(_, hash) return true, hash==1 and clip or other end
env.GetMaxAmmoInClip = function(_, hash, extra)
    if extra==false then return 0 end
    return hash==1 and capacity or 10
end
env.json = {encode=function(data)
    encoded = encoded+1
    return table.concat({#data,data[1].clip,data[1].clipMax,tostring(data[1].active)})
end}
env.TriggerEvent = function(name, data)
    assert(name=='gf_ui:weapons')
    sent[#sent+1] = data or false
end
local hud = threads[1]
hud()
assert(#sent==1 and sent[1]==false)
sent={}
handlers['gf_core:giveWeapons']({{name='A'},{name='B'}})
for _=1,60 do assert(hud()==100) end
assert(#sent==1 and sent[1][1].active and sent[1][1].clip==30)
assert(encoded==0, 'sérialisations du HUD stable : '..encoded)
clip=29
hud()
assert(sent[2][1].clip==29 and sent[1][1].clip==30)
capacity=60
hud()
assert(sent[3][1].clipMax==60 and sent[2][1].clipMax==30)
selected=2
hud()
assert(sent[4][2].active and not sent[4][1].active)
missing=1
hud()
assert(#sent[5]==1 and sent[5][1].key=='2' and #sent[4]==2)
missing=nil
hud()
assert(#sent[6]==2 and sent[6][2].active)
mode='lobby'
hud()
hud()
assert(#sent==7 and sent[7]==false)
mode='attack'
hud()
handlers['gf_core:giveWeapons']({})
hud()
assert(#sent[8]==2 and sent[9]==false)
handlers['gf_core:giveWeapons']({{name='A'},{name='B'}})
hud()
other=9
hud()
assert(sent[11][1].name=='A' and sent[11][1].label=='Arme A' and sent[11][2].clip==9)
assert(sent[10][2].clip==10 and sent[10][2].label=='Arme B')
selected=1
hud()
handlers['gf_core:updateWeapons']({{name='A'},{name='C'}})
hud()
assert(#sent==13 and sent[13][2].name=='3' and sent[13][2].label=='?' and sent[12][2].name=='B')
handlers['gf_core:updateWeapons']({{name='A'}})
hud()
assert(#sent[14]==1 and sent[14][1].active and #sent[13]==2)
visible=false
hud()
hud()
visible=true
hud()
dead=true
hud()
assert(#sent==17 and sent[15]==false and sent[16][1].name=='A' and sent[17]==false)
dead=false
handlers['gf_core:giveWeapons']({{name='A'},{name='B'}})
hud()
handlers['gf_core:updateWeapons']({{name='A'},{name='D'}})
hud()
assert(sent[18][2].name=='B' and sent[19][2].name=='D' and sent[18][2].label==sent[19][2].label)
print('Armes : 60 relevés sans encodage, mises à jour et masquage vérifiés')
