local hooks, alpha, frozen, collision, closed, labels = {},255,false,true,false,{}
local function hook(k,f) hooks[k]=f end
local function noop() end
local vector = {}
local function vec(x,y,z) return setmetatable({x=x,y=y,z=z},vector) end
vector.__add = function(a,b) return vec(a.x+b.x,a.y+b.y,a.z+b.z) end
vector.__mul = function(a,b) return vec(a.x*b,a.y*b,a.z*b) end
vector.__len = function(a) return math.sqrt(a.x^2+a.y^2+a.z^2) end
local pos = vec(0,0,1551)
local env = setmetatable({
    AddEventHandler=hook, RegisterNetEvent=hook, RegisterNUICallback=hook, CreateThread=function(f) hooks.tick=f end,
    Wait=coroutine.yield, GetResourceKvpInt=function() return 0 end, SendNUIMessage=noop,
    TriggerEvent=function(k) if k=='gf_admin:repriseVol' then closed=true end end, TriggerServerEvent=noop,
    PlayerPedId=function() return 11 end, PlayerId=function() return 1 end, GetPlayerPed=function(i) return i+10 end,
    DoesEntityExist=function() return true end, IsEntityDead=noop, IsNuiFocused=noop, IsPauseMenuActive=noop,
    IsPedInAnyVehicle=noop, NetworkIsInSpectatorMode=noop, GetGameTimer=function() return 5000 end,
    GetEntityAlpha=function() return alpha end, SetEntityAlpha=function(_,a) alpha=a end,
    FreezeEntityPosition=function(_,v) frozen=v end, SetEntityCollision=function(_,v) collision=v end,
    GetEntityCoords=function() return pos end, SetEntityCoordsNoOffset=function(_,x,y,z) pos=vec(x,y,z) end,
    GetGroundZFor_3dCoord=function() return true,1550 end, GetActivePlayers=function() return {1,2} end,
    GetPlayerServerId=function(i) return i end, GetPlayerName=function(i) return 'J'..i end,
    GetEntityHealth=function() return 178 end, GetEntityMaxHealth=function() return 200 end,
    GetPedBoneCoords=function() return pos end, GetScreenCoordFromWorldCoord=function() return true,.5,.5 end,
    SetTextScale=noop, SetTextCentre=noop, SetTextOutline=noop, BeginTextCommandDisplayText=noop,
    EndTextCommandDisplayText=noop, AddTextComponentSubstringPlayerName=function(s) labels[#labels+1]=s end,
    vector3=vec, GetGameplayCamRot=function() return vec(0,0,0) end,
    IsDisabledControlPressed=function(_,k) return k==32 or k==21 end,
    DisableControlAction=noop, IsDisabledControlJustPressed=noop, SetEntityHeading=noop,
    GetFrameTime=function() return 1/15 end,
    TerrassePrete=true, source=65535,
}, {__index=_G})
assert(loadfile((os.getenv('GF_ROOT') or '.')..'/server-data/resources/[sol]/gf_admin/raccourcis.lua','t',env))()
local function toggle(k) hooks.raccourcis({action=k},noop) end
toggle('vol')
assert(not frozen)
hooks['gf_admin:enService']()
toggle('vol')
assert(closed and frozen and not collision and alpha==153)
coroutine.wrap(hooks.tick)()
assert(math.abs(pos.y-5)<0.001, '75 m/s à 15 FPS')
toggle('vol')
assert(not frozen and collision and alpha==255)
toggle('noms')
hooks['gf_admin:identites']({['1']=101,['2']=202})
coroutine.wrap(hooks.tick)()
assert(#labels==2 and labels[1]:find('101') and labels[1]:find('J1') and labels[2]:find('202') and labels[2]:find('78 PV'))
toggle('vol')
hooks['gf_admin:avantSpectate']()
assert(alpha==255 and not frozen and collision)
toggle('vol')
hooks['gf_core:modeChanged']('lobby')
assert(alpha==255 and not frozen and collision)
