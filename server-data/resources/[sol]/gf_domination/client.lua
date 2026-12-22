local state
local sunny=false
local function sunshine()
    SetOverrideWeather('EXTRASUNNY')
    SetRainLevel(0.0)
end
local blips,colours={},{}
local points,positions={},{}
local projection={positions=positions}
local function clear()
    if sunny then
        sunny=false
        ClearOverrideWeather()
        SetRainLevel(-1.0)
    end
    for i,b in ipairs(blips) do
        RemoveBlip(b)
        positions[i]=nil
    end
    blips,colours={},{}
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
    -- Une page rechargée retrouve les repères au prochain changement
    -- de seconde, même si la caméra reste immobile.
    if state and data.countdown~=state.countdown then data.positions=positions end
    state=data
    for i,point in ipairs(Dom.flags) do
        if not blips[i] then
            points[i]=points[i] or {}
            local b=AddBlipForCoord(point.x,point.y,point.z)
            SetBlipSprite(b,38)
            SetBlipScale(b,0.82)
            BeginTextCommandSetBlipName('STRING')
            AddTextComponentString('Drapeau '..string.char(64+i))
            EndTextCommandSetBlipName(b)
            blips[i]=b
        end
        local owner=state.flags[i].owner
        local colour=owner==0 and 0 or owner==state.team and 3 or 1
        if colours[i]~=colour then
            SetBlipColour(blips[i],colour)
            colours[i]=colour
        end
    end
    data.target=Dom.target
    data.ticks=Dom.ticks
    SendNUIMessage(data)
end)

-- Deux faces par triangle, sans recréer de fonction ni de vecteur par drapeau.
local function face(x1,y1,z1,x2,y2,z2,x3,y3,z3,r,g,b)
    DrawPoly(x1,y1,z1,x2,y2,z2,x3,y3,z3,r,g,b,245)
    DrawPoly(x3,y3,z3,x2,y2,z2,x1,y1,z1,r,g,b,245)
end
local function drawFlag(i,p,f,time)
    local r,g,b=235,238,240
    if f.owner==state.team then r,g,b=52,170,255
    elseif f.owner~=0 then r,g,b=255,60,78 end
    local x,y,z=p.x,p.y,p.z
    DrawMarker(1,x,y,z-0.19,0.,0.,0.,0.,0.,0.,Dom.radius*2,Dom.radius*2,0.65,r,g,b,78,false,false,2,false,nil,nil,false)
    DrawMarker(1,x,y,z-0.19,0.,0.,0.,0.,0.,0.,0.07,0.07,4.0,230,230,235,230,false,false,2,false,nil,nil,false)
    local tipX,tipY=x+1.25,y+1.25*(math.sin(time+i)*0.19)
    face(x,y,z+3.3,tipX,tipY,z+3.2,x,y,z+2.52,r,g,b)
    face(tipX,tipY,z+3.2,tipX,tipY,z+2.42,x,y,z+2.52,r,g,b)
    return GetScreenCoordFromWorldCoord(x,y,z+3.6)
end

CreateThread(function()
    local lastX,lastY,near
    while true do
        if state then
            -- La distance à la clôture ne dépend que de X et Y. GTA exige
            -- pourtant de bloquer le saut à chaque image, même à l'arrêt.
            local pos=GetEntityCoords(PlayerPedId())
            if pos.x~=lastX or pos.y~=lastY then
                lastX,lastY=pos.x,pos.y
                near=Dom.procheCloture(pos)
            end
            if near then DisableControlAction(0,22,true) end
            local time,changed
            for i,p in ipairs(Dom.flags) do
                local ok,x,y
                -- Inclure le cercle au sol, le mât et la lettre même en bord d'écran.
                if IsSphereVisible(p.x,p.y,p.z+1.8,Dom.radius+2.2) then
                    time=time or GetGameTimer()*0.004
                    ok,x,y=drawFlag(i,p,state.flags[i],time)
                end
                if ok then
                    local point=points[i]
                    if positions[i]~=point or point.x~=x or point.y~=y then
                        point.x,point.y=x,y
                        positions[i]=point
                        changed=true
                    end
                elseif positions[i]~=false then
                    positions[i]=false
                    changed=true
                end
            end
            if changed then SendNUIMessage(projection) end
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
