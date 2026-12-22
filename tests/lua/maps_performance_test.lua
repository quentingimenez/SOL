-- Même caméra, même tracé sur trente images. Le zoom, le déplacement et
-- les rafraîchissements du catalogue restent immédiats.
package.path = (os.getenv('GF_ROOT') or '.') .. '/tests/lua/lib/?.lua;' .. package.path
local F = require('fivem')
local root = 'server-data/resources/[sol]/gf_maps/'
local function vec(x,y,z) return {x=x,y=y,z=z} end
local function noop() end
local function no() return false end
local controls, markers, polygons, coords, roots, times = 0,0,0,0,0,0
local position, last, visible, move = nil,nil,false,0
local sb = F.sandbox({resource='gf_maps', exports={gf_ui={PushLayer=noop,PopLayer=noop}},globals={
    vector2=vec, vector3=vec, Wait=coroutine.yield,
    LocalPlayer={state={gf_mode='lobby'}},
    PlayerPedId=function() return 1 end,
    FreezeEntityPosition=noop, SetEntityInvincible=noop, SetEntityVisible=noop,
    SetNuiFocusKeepInput=noop, CreateCam=function() return 42 end,
    SetCamFov=noop, SetCamRot=noop, SetFocusPosAndVel=noop,
    DestroyCam=noop, ClearFocus=noop, RenderScriptCams=noop,
    SetCamCoord=function(_,x,y,z) coords=coords+1 position=vec(x,y,z) end,
    GetGroundZFor_3dCoord=no,
    DisableAllControlActions=function() controls=controls+1 end,
    HideHudAndRadarThisFrame=noop,
    GetDisabledControlNormal=function(_,k) return k==30 and move or 0 end,
    IsDisabledControlPressed=no, GetFrameTime=function() times=times+1 return 1/60 end,
    DrawMarker=function() markers=markers+1 end,
    DrawPoly=function(...) polygons=polygons+1 last={...} end,
    IsSphereVisible=function() return visible end,
    math=setmetatable({sqrt=function(x) roots=roots+1 return math.sqrt(x) end}, {__index=math}),
}})
for _,name in ipairs({'config','camera','client'}) do sb:load(root..name..'.lua') end
local frame = coroutine.wrap(sb.threads[1])
assert(frame()>0)
local maps={
    attack={{name='Pente',id='A',points={vec(0,0,0),vec(20,0,10),vec(20,20,10),vec(0,20,0)}}},
    redzone={{name='Parking',id='R',center=vec(20,0,0),radius=60,garages={vec(0,0,0)}}},
}
local function latest() return sb.nuiMessages[#sb.nuiMessages] end
sb:emit('gf_maps:open',maps)
assert(latest().maps==maps)
sb:nuiCall('startEdit',{kind='attack',id='A'})
assert(latest().state.closed and latest().state.pointCount==4)
for step=2,4 do sb:nuiCall('step',{step=step}) assert(latest().state.step==step) end
local lists=0
for _,m in ipairs(sb.nuiMessages) do if m.maps then lists=lists+1 end end
sb:advance(1)
assert(frame()==0)
controls,markers,polygons,coords,roots,times=0,0,0,0,0,0
for _=1,30 do sb:advance(16) assert(frame()==0) end
print(('Éditeur, 30 images immobiles : %d envoi(s) du catalogue, %d triangles hors champ, %d racines, %d poses, %d durées')
    :format(lists,polygons,roots,coords,times))
assert(controls==90 and markers==120)
assert(lists==1 and polygons==0 and roots==0 and coords==0 and times==0)
visible=1
frame()
assert(polygons==16 and roots==0 and math.abs(last[1]-1.2)<1e-6)
local old=position
sb:nuiCall('wheel',{delta=1})
polygons=0
frame()
assert(position.z>old.z and polygons==16 and math.abs(last[1]-1.2*1.12)<1e-6)
old=position
move=1
frame()
assert(position.x>old.x and position.y==old.y and times==1)
move=0
old=position
sb:nuiCall('camera',{action='tilt'})
assert(position.z<old.z)
-- L'altitude continue de suivre les données du sol pendant l'immobilité.
old=position
sb.env.GetGroundZFor_3dCoord=function() return 1,20 end
sb:advance(501)
frame()
assert(position.z>old.z)
sb:nuiCall('cancelEdit',{})
sb:nuiCall('startEdit',{kind='redzone',id='R'})
polygons=0
frame()
assert(polygons==4 and math.abs(last[7]-16)<1e-6, 'la flèche vise le centre')
roots=0
frame()
assert(roots==0)
local updated={attack=maps.attack,redzone={}}
sb:emit('gf_maps:list', updated)
assert(latest().maps==updated)
sb:emit('gf_maps:saved', maps, 'R')
assert(latest().maps==maps and not latest().state.editing)
sb:nuiCall('close',{})
assert(frame()>0)
