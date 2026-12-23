-- Annuler une édition pendant chacun des chargements asynchrones du garage.
local T=dofile('tests/lua/lib/assert.lua')
local F=dofile('tests/lua/lib/fivem.lua')
local function client(pause)
    local s={calques=0,scene=false,cam=false,toit=false,suspendu=false,modele=false,voiture=false}
    local function attendre(nom)
        if pause==nom then
            pause=nil
            s.suspendu=true
            coroutine.yield()
        end
    end
    local sb=F.sandbox({
        resource='gf_vehicles',
        exports={
            gf_ui={
                PushLayer=function() s.calques=s.calques+1 end,
                PopLayer=function() s.calques=s.calques-1 end,
            },
            gf_thumbs={Get=function() attendre('photo') return {} end},
        },
        globals={
            Config={AjouterPack=function() end, Vehicles={{model='gt',label='GT'}},ModSlots={}},
            json=dofile('tests/lua/lib/json.lua'),
            GetResourceState=function() return 'started' end,
            PlayerPedId=function() return 1 end,
            GetEntityCoords=function() return {x=2,y=3,z=4} end,
            GetEntityHeading=function() return 30 end,
            IsEntityVisible=function() return true end,
            SetEntityCoordsNoOffset=function(_,x) s.toit=x~=2 end,
            GetOffsetFromEntityInWorldCoords=function() return {x=40,y=2,z=15} end,
            vector3=function(x,y,z) return {x=x,y=y,z=z} end,
            NewLoadSceneStartSphere=function() s.scene=true end,
            NewLoadSceneStop=function() s.scene=false end,
            IsNewLoadSceneLoaded=function() return pause~='scene' end,
            Wait=function() attendre(s.scene and 'scene' or 'modele') end,
            joaat=function() return 400 end,
            IsModelInCdimage=function() return true end,
            RequestModel=function() s.modele=true end,
            SetModelAsNoLongerNeeded=function(hash) if hash==400 then s.modele=false end end,
            HasModelLoaded=function() return pause~='modele' end,
            CreateVehicle=function() s.voiture=true return 12 end,
            DoesEntityExist=function() return s.voiture end,
            DeleteVehicle=function() s.voiture=false end,
            GetNumVehicleMods=function() return 0 end,
            CreateCam=function() s.cam=true return 5 end,
            DestroyCam=function() s.cam=false end,
        },
    })
    for name in ([[
        AddTextEntry SetEntityVisible SetEntityCollision SetEntityInvincible FreezeEntityPosition
        SetFocusPosAndVel ClearFocus RequestCollisionAtCoord SetEntityHeading SetVehicleOnGroundProperly
        SetVehicleDirtLevel SetVehicleLights SetVehicleModKit ToggleVehicleMod SetVehicleNeonLightEnabled
        SetCamCoord PointCamAtCoord SetCamFov RenderScriptCams SetEntityAsMissionEntity
    ]]):gmatch('%w+') do sb.env[name]=function() end end
    sb:load('server-data/resources/[sol]/gf_vehicles/client.lua')
    function s.ouvrir(id)
        sb:emit('gf_vehicles:openMenu',{joueur=true,base='gt',edition=id,customs={}})
    end
    return sb,s
end
for _,pause in ipairs({'photo','scene','modele','fenetre'}) do
    local sb,s=client(pause)
    local co=coroutine.create(function() s.ouvrir('a') end)
    assert(coroutine.resume(co))
    T.equal(s.suspendu,pause~='fenetre','chargement atteint '..pause)
    sb:emit('gf_vehicles:annulerCustom','a')
    if s.suspendu then assert(coroutine.resume(co)) end
    T.check(not s.toit and not s.scene and not s.cam and not s.voiture,'scène quittée '..pause)
    T.check(not s.modele,'modèle libéré '..pause)
    T.equal(s.calques,0,'calque remis '..pause)
    T.check(not sb.focus or not sb.focus[1],'focus rendu '..pause)
    sb:nuiCall('save',{})
    sb:nuiCall('close',{})
    T.equal(#sb.sent,0,'aucun aller-retour tardif '..pause)
    s.ouvrir('b')
    sb:emit('gf_vehicles:annulerCustom','a')
    T.check(s.voiture and s.cam and s.calques==1,'la nouvelle édition reste ouverte '..pause)
    sb:nuiCall('save',{})
    T.equal((sb.sent[1] or {}).nom,'gf_inventory:saveVehicleCustom','sauvegarde joueur')
    T.equal(((sb.sent[1] or {}).args or {})[3],'b','bonne édition enregistrée')
    T.equal(((sb.sent[2] or {}).args or {})[1],'b','bonne édition fermée')
    T.check(not s.toit and not s.voiture and not s.cam and s.calques==0,'fermeture '..pause)
end
-- Le changement de mode précède le spawn. Le serveur a déjà oublié le menu.
for _,pause in ipairs({'photo','scene','modele','fenetre'}) do
    local sb,s=client(pause)
    local co=coroutine.create(function() s.ouvrir('a') end)
    assert(coroutine.resume(co))
    sb:emit('gf_core:modeChanged','redzone')
    T.check(not s.toit and not s.scene and not s.cam and not s.voiture,'fermeture avant apparition '..pause)
    local deplacements=0
    sb.env.SetEntityCoordsNoOffset=function() deplacements=deplacements+1 end
    if s.suspendu then assert(coroutine.resume(co)) end
    sb:nuiCall('close',{})
    T.equal(deplacements,0,'aucune téléportation après apparition '..pause)
    T.equal(#sb.sent,0,'aucune fermeture adressée au serveur en partie '..pause)
    T.equal(s.calques,0,'aucun calque en partie '..pause)
end
for _,pause in ipairs({'photo','scene','modele'}) do
    local sb,s=client(pause)
    local co=coroutine.create(function() s.ouvrir('a') end)
    assert(coroutine.resume(co))
    s.ouvrir('b')
    assert(coroutine.resume(co))
    T.check(s.modele and s.cam and s.voiture and s.calques==1,'une seule ouverture active '..pause)
    sb:nuiCall('save',{})
    T.equal(((sb.sent[1] or {}).args or {})[3],'b','la première demande a expiré '..pause)
    T.check(not s.toit and not s.voiture and not s.cam and s.calques==0,'aucune fuite après deux ouvertures '..pause)
end
T.finish('Révocation du menu CUSTOM')
