local state
local sunny=false
local function sunshine()
    SetOverrideWeather('EXTRASUNNY')
    SetRainLevel(0.0)
end
local blips={}
local function clear()
    if sunny then
        sunny=false
        ClearOverrideWeather()
        SetRainLevel(-1.0)
    end
    for _,b in ipairs(blips) do RemoveBlip(b) end
    blips={}
    state=nil
    SendNUIMessage({hide=true})
end
RegisterNetEvent('gf_core:modeChanged',function(mode)
    clear()
    if mode=='domination' then
        sunny=true
        sunshine()
    end
end)
AddEventHandler('onResourceStop',function(resource) if resource==GetCurrentResourceName() then clear() end end)
RegisterNetEvent('gf_domination:state',function(data)
    if tonumber(source)~=65535 then return end
    state=data
    for i,point in ipairs(Dom.flags) do
        if not blips[i] then
            local b=AddBlipForCoord(point.x,point.y,point.z)
            SetBlipSprite(b,38)
            SetBlipScale(b,0.82)
            BeginTextCommandSetBlipName('STRING')
            AddTextComponentString('Drapeau '..string.char(64+i))
            EndTextCommandSetBlipName(b)
            blips[i]=b
        end
        local owner=state.flags[i].owner
        SetBlipColour(blips[i],owner==0 and 0 or owner==state.team and 3 or 1)
    end
    data.target=Dom.target
    data.ticks=Dom.ticks
    SendNUIMessage(data)
end)

local function drawFlag(i,p,f)
    local r,g,b=235,238,240
    if f.owner==state.team then r,g,b=52,170,255
    elseif f.owner~=0 then r,g,b=255,60,78 end
    local x,y,z=p.x,p.y,p.z
    DrawMarker(1,x,y,z-0.19,0.,0.,0.,0.,0.,0.,Dom.radius*2,Dom.radius*2,0.65,r,g,b,78,false,false,2,false,nil,nil,false)
    DrawMarker(1,x,y,z-0.19,0.,0.,0.,0.,0.,0.,0.07,0.07,4.0,230,230,235,230,false,false,2,false,nil,nil,false)
    local t=math.sin(GetGameTimer()*0.004+i)*0.19
    local function face(a,h,c,d,e,k)
        DrawPoly(x+a,y+a*t,z+h,x+c,y+c*t,z+d,x+e,y+e*t,z+k,r,g,b,245)
        DrawPoly(x+e,y+e*t,z+k,x+c,y+c*t,z+d,x+a,y+a*t,z+h,r,g,b,245)
    end
    face(0,3.3,1.25,3.2,0,2.52)
    face(1.25,3.2,1.25,2.42,0,2.52)
    local ok,sx,sy=GetScreenCoordFromWorldCoord(x,y,z+3.6)
    if ok then return {x=sx,y=sy} end
    return false
end

CreateThread(function()
    while true do
        if state then
            -- GTA peut démarrer une escalade malgré la collision de la clôture.
            if Dom.procheCloture(GetEntityCoords(PlayerPedId())) then
                DisableControlAction(0,22,true)
            end
            local positions={}
            for i,p in ipairs(Dom.flags) do positions[i]=drawFlag(i,p,state.flags[i]) end
            SendNUIMessage({positions=positions})
            Wait(0)
        else Wait(250) end
    end
end)

-- La fermeture du lobby peut rétablir la météo réseau après le changement de mode.
CreateThread(function()
    while true do
        if sunny then sunshine() end
        Wait(1000)
    end
end)
