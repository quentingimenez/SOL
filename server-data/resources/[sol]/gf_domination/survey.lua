local inMatch,points,notice,untilTime=false,nil,'',0
local ready,pending,last=false,nil,-1000
print('[Nuketown] Raccourcis F6/F7 chargés')
RegisterNetEvent('gf_domination:state',function(data)
    if tonumber(source)~=65535 then return end
    inMatch=true
    if data.survey and not ready then print('[Nuketown] Relevé disponible') end
    ready=data.survey
end)
RegisterNetEvent('gf_core:modeChanged',function(mode)
    inMatch=mode=='domination'
    points,untilTime,ready,pending=nil,0,false,nil
end)
RegisterNetEvent('gf_domination:releve',function(data,msg)
    if tonumber(source)~=65535 or not inMatch then return end
    pending=nil
    points=data or nil
    notice=msg
    untilTime=GetGameTimer()+(points and 1500 or 6000)
end)

local function send(action)
    if not inMatch or (action~='start' and not points) then return end
    local now=GetGameTimer()
    if now-last<150 then return end
    last=now
    pending=now+3000
    notice,untilTime='Relevé en cours…',pending
    TriggerServerEvent('gf_domination:trace',action)
end
local function bind(key,action,label)
    local command='nkt_'..action
    RegisterCommand(command,function() send(action) end,false)
    RegisterKeyMapping(command,'Nuketown • '..label,'keyboard',key)
end
bind('F6','start','Démarrer le relevé')
bind('F7','finish','Fermer et enregistrer le tracé')

local function caption(y,text)
    SetTextFont(4)
    SetTextScale(0.0,0.36)
    SetTextCentre(true)
    SetTextColour(242,255,247,255)
    SetTextOutline()
    BeginTextCommandDisplayText('STRING')
    AddTextComponentSubstringPlayerName(text)
    EndTextCommandDisplayText(0.5,y)
end

local function line(a,b,r,g,blue)
    for _,dz in ipairs({-0.8,-0.4}) do
        DrawLine(a.x,a.y,a.z+dz,b.x,b.y,b.z+dz,r,g,blue,245)
    end
end

CreateThread(function()
    while true do
        if pending and GetGameTimer()>pending then
            pending=nil
            notice,untilTime='Relevé sans réponse du serveur',GetGameTimer()+4000
        end
        local notify=GetGameTimer()<untilTime
        if ready or points or notify then
            if ready and not IsNuiFocused() and not IsPauseMenuActive() then
                if IsControlJustPressed(0,167) or IsDisabledControlJustPressed(0,167) then send('start') end
                if IsControlJustPressed(0,168) or IsDisabledControlJustPressed(0,168) then send('finish') end
            end
            if ready and not points and not notify then
                caption(0.144,'~g~F6~s~   Relever les limites   |   /nkt_start')
            end
            if points then
                local list=points
                if not IsNuiFocused() and not IsPauseMenuActive() then
                    DisableControlAction(0,38,true)
                    DisableControlAction(0,177,true)
                    if IsDisabledControlJustPressed(0,38) then send('add') end
                    if IsDisabledControlJustPressed(0,177) then send('undo') end
                end
                for i,p in ipairs(list) do
                    DrawMarker(1,p.x,p.y,p.z-1.05,0.,0.,0.,0.,0.,0.,0.17,0.17,1.3,
                        i==1 and 255 or 45,245,110,220,false,false,2,false,nil,nil,false)
                    if i>1 then line(list[i-1],p,45,255,110) end
                end
                if #list>0 then line(list[#list],GetEntityCoords(PlayerPedId()),100,210,255) end
                if #list>=3 then line(list[#list],list[1],255,197,54) end
                DrawRect(0.5,0.159,0.45,0.041,5,16,16,215)
                caption(0.144,('~g~%d POINTS~s~   |   E  Ajouter   •   Retour arrière  Annuler   •   F7  Fermer et sauver'):format(#list))
            end
            if notify then caption(0.183,notice) end
            Wait(0)
        else Wait(150) end
    end
end)
