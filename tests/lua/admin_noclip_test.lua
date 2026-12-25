local hooks, alpha, frozen, collision, closed, labels = {},255,false,true,false,{}
local function hook(k,f) hooks[k]=f end
local function noop() end
local vector = {}
local function vec(x,y,z) return setmetatable({x=x,y=y,z=z},vector) end
vector.__add = function(a,b) return vec(a.x+b.x,a.y+b.y,a.z+b.z) end
vector.__mul = function(a,b) return vec(a.x*b,a.y*b,a.z*b) end
vector.__len = function(a) return math.sqrt(a.x^2+a.y^2+a.z^2) end
local pos = vec(0,0,1551)
local screenX, frames, demandes = 0.5, {}, 0
local horloge, pedCible, numero = 5000, 12
local enScene = {1,2}
local env = setmetatable({
    AddEventHandler=hook, RegisterNetEvent=hook, RegisterNUICallback=hook, CreateThread=function(f) hooks.tick=f end,
    Wait=coroutine.yield, GetResourceKvpInt=function() return 0 end, SendNUIMessage=function(m) assert(m.type~="etiquettes") end,
    TriggerEvent=function(k) if k=='gf_admin:repriseVol' then closed=true end end, TriggerServerEvent=function(n,seq)
        if n == 'gf_admin:demandeIdentites' then demandes=demandes+1 numero=seq end
    end,
    PlayerPedId=function() return 11 end, PlayerId=function() return 1 end, GetPlayerPed=function(i) return i==2 and pedCible or i+10 end,
    DoesEntityExist=function() return true end, IsEntityDead=noop, IsNuiFocused=noop, IsPauseMenuActive=noop,
    IsPedInAnyVehicle=noop, NetworkIsInSpectatorMode=noop, GetGameTimer=function() return horloge end,
    GetEntityAlpha=function() return alpha end, SetEntityAlpha=function(_,a) alpha=a end,
    FreezeEntityPosition=function(_,v) frozen=v end, SetEntityCollision=function(_,v) collision=v end,
    GetEntityCoords=function() return pos end, SetEntityCoordsNoOffset=function(_,x,y,z) pos=vec(x,y,z) end,
    GetGroundZFor_3dCoord=function() return true,1550 end, GetActivePlayers=function() return enScene end,
    NetworkGetEntityIsNetworked=function() return true end,
    NetworkGetNetworkIdFromEntity=function(ped) return ped==11 and 3011 or 3012 end,
    GetPlayerServerId=function() error('pas de profil indexé par connexion') end, GetPlayerName=function(i) return 'J'..i end,
    GetPedArmour=function(ped) return ped==11 and 0 or 96 end, GetEntityHealth=function() return 178 end, GetEntityMaxHealth=function() return 200 end,
    GetPedBoneCoords=function() return pos end, GetScreenCoordFromWorldCoord=function() return true,screenX,.5 end,
    GetAspectRatio=function() return 16/9 end,
    CreateDui=function() return 1 end, IsDuiAvailable=function() return true end,
    CreateRuntimeTxd=function() return 1 end, CreateRuntimeTextureFromDuiHandle=noop, GetDuiHandle=noop,
    DestroyDui=function() labels.destroyed=true end,
    json={encode=function(v) return v end},
    SendDuiMessage=function(_,updates) for _,v in ipairs(updates) do labels[#labels+1]=v end end,
    DrawSpriteUv=function(_,_,x) frames[#frames+1]=x end,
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
coroutine.wrap(hooks.tick)()
assert(type(numero)=='number', 'demande numérotée')
local premiere = numero
local initial = {['3011']={uid=101,nom='Moi',avatar='photo'},['3012']={uid=202,nom='Super Joueur'}}
hooks['gf_admin:identites'](initial, numero)
coroutine.wrap(hooks.tick)()
assert(#frames==0)
coroutine.wrap(hooks.tick)()
assert(#labels==2 and labels[1].nom=='Moi' and labels[1].uid==101 and labels[1].armure==0 and labels[1].avatar=='photo')
assert(labels[2].nom=='Super Joueur' and labels[2].uid==202 and labels[2].vie==78 and labels[2].armure==96)
-- Même milliseconde, caméra déplacée : nouvelle position sans nouvel appel serveur.
screenX=0.73
coroutine.wrap(hooks.tick)()
assert(#labels==2 and #frames==4 and frames[1]==0.5 and frames[3]==screenX and demandes==1)
-- Disparition puis recyclage du numéro du ped. Même un retour tardif ne peut
-- dessiner ni renvoyer en texture le nom associé à l'ancien personnage.
horloge=7000
coroutine.wrap(hooks.tick)()
assert(numero ~= premiere)
local deuxieme=numero
enScene={1}
coroutine.wrap(hooks.tick)()
pedCible=22
enScene={1,2}
hooks['gf_admin:identites'](initial, deuxieme)
labels,frames={},{}
coroutine.wrap(hooks.tick)()
coroutine.wrap(hooks.tick)()
assert(#frames==2 and #labels==0, 'seul le personnage local garde son étiquette')
horloge=9000
coroutine.wrap(hooks.tick)()
hooks['gf_admin:identites'](initial, premiere)
labels,frames={},{}
coroutine.wrap(hooks.tick)()
assert(#labels==0 and #frames==1, 'réponse périmée sans effet')
hooks['gf_admin:identites']({['3012']={uid=303,nom='Nouvelle visite'}}, numero)
coroutine.wrap(hooks.tick)()
assert(#labels==1 and labels[1].uid==303)
horloge=15000
labels,frames={},{}
coroutine.wrap(hooks.tick)()
coroutine.wrap(hooks.tick)()
assert(#frames==0 and #labels==0, 'expiration sans réponse')
toggle('vol')
hooks['gf_admin:avantSpectate']()
assert(labels.destroyed)
assert(alpha==255 and not frozen and collision)
toggle('vol')
hooks['gf_core:modeChanged']('lobby')
assert(alpha==255 and not frozen and collision)

coroutine.wrap(hooks.tick)()
assert(#labels==0)
env.TerrassePrete=false
pos=vec(412,-836,14.7)
hooks['gf_admin:enService'](true,true)
assert(not frozen and collision)
toggle('vol')
assert(frozen and not collision)
local input=env.IsDisabledControlPressed
env.IsDisabledControlPressed=noop
local lirePosition, horloge, cap = env.GetEntityCoords, env.GetFrameTime, env.SetEntityHeading
local lectures, deltas, caps, bloques = 0, 0, 0, 0
env.GetEntityCoords=function() lectures=lectures+1 return pos end
env.GetFrameTime=function() deltas=deltas+1 return 1/60 end
env.SetEntityHeading=function(_,a) assert(a==0) caps=caps+1 end
env.DisableControlAction=function(_,_,on) assert(on) bloques=bloques+1 end
coroutine.wrap(hooks.tick)()
assert(pos.x==412 and pos.y==-836 and pos.z==14.7,'immobile hors terrasse')
assert(caps==1 and bloques==12, 'cap et contrôles même sans mouvement')
assert(lectures==0 and deltas==0, ('immobile, position %d et durée %d'):format(lectures,deltas))
env.GetEntityCoords, env.GetFrameTime, env.SetEntityHeading = lirePosition, horloge, cap
env.IsDisabledControlPressed=input
coroutine.wrap(hooks.tick)()
assert(pos.x==412 and pos.y==-831 and pos.z==14.7,'vol local sans déplacement vers la terrasse')
hooks['gf_admin:enService'](false)
assert(pos.x==412 and pos.y==-831 and pos.z==14.7)
assert(not frozen and collision and alpha==255)
toggle('vol')
assert(not frozen)
-- Même sans mouvement, la limite de terrasse et la molette restent actives.
hooks['gf_admin:enService'](true,false)
env.TerrassePrete=true
pos=vec(150,0,1800)
env.IsDisabledControlPressed=noop
env.IsDisabledControlJustPressed=function(_,k) return k==15 end
toggle('vol')
coroutine.wrap(hooks.tick)()
assert(math.abs(pos.x-120)<1e-6 and pos.z==1650)
env.IsDisabledControlJustPressed=noop
env.IsDisabledControlPressed=function(_,k) return k==34 end
coroutine.wrap(hooks.tick)()
assert(math.abs(pos.x-117)<1e-6, 'la molette à l’arrêt change le cran')
env.IsDisabledControlPressed=function(_,k) return k==36 end
coroutine.wrap(hooks.tick)()
assert(math.abs(pos.z-1647)<1e-6)
toggle('vol')
hooks['gf_admin:enService'](false)
