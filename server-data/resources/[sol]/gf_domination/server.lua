local core=exports.gf_core
local games,byPlayer,reserved={}, {}, {}
local surveyEnabled=LoadResourceFile and LoadResourceFile('gf_domination','survey.local')=='on'
local function register()
    core:RegisterMode('domination',{label='Domination',bucket=600000,allowDamageExport='AllowDamage'})
end
register()
AddEventHandler('onResourceStart',function(name) if name=='gf_core' then register() end end)

exports('PrepareMatch',function(groups,map,force)
    if GetInvokingResource()~='gf_lobby' or map~='nuketown' then return false end
    local teams,n=Dom.teams(groups)
    local count=0
    for id in pairs(teams) do
        if core:GetMode(id)~='lobby' or reserved[id] or byPlayer[id] then return false end
        count=count+1
    end
    if count==0 or count>20 or (not force and (count<12 or n==0)) then return false end
    local bucket=600001
    while games[bucket] do bucket=bucket+1 end
    SetRoutingBucketPopulationEnabled(bucket,false)
    local game={bucket=bucket,players={},scores={0,0},flags={},cursor={0,0},sides={1,2},force=force,
        start=GetGameTimer()+5000,teams=teams,survey=surveyEnabled and force and count==1 or false}
    game.counts,game.present,game.near={}, {0,0}, {{0,0},{0,0}}
    for i=1,3 do
        game.flags[i]={owner=0,progress=0}
        game.counts[i]={0,0}
    end
    games[bucket]=game
    for id in pairs(teams) do reserved[id]=game end
    return true
end)

local function spawn(g,id)
    local p=g.players[id]
    local side=g.sides[p.team]
    local base=Dom.bases[side]
    local i=g.cursor[side]%10
    g.cursor[side]=i+1
    p.dead=nil
    core:Spawn(id,{x=base.x+(i%2)*1.6-0.8,y=base.y+math.floor(i/2)*1.45-2.9,
        z=13.5,heading=base.h,armour=100,weapons=core:BuildWeaponList(core:ResolveSelection(id),id)})
end

AddEventHandler('gf:modeJoined',function(id,mode)
    if mode~='domination' then return end
    local g=reserved[id]
    if not g then core:SetMode(id,'lobby') return end
    reserved[id],byPlayer[id]=nil,g
    g.players[id]={team=g.teams[id]}
    SetPlayerRoutingBucket(id,g.bucket)
    core:SetTeam(id,g.teams[id])
    spawn(g,id)
end)
local function leave(id)
    local g=byPlayer[id]
    if g then g.players[id]=nil end
    byPlayer[id],reserved[id]=nil,nil
end
AddEventHandler('gf:modeLeft',function(id,mode) if mode=='domination' then leave(id) end end)
AddEventHandler('playerDropped',function() leave(tonumber(source)) end)

local function opponents(id,target)
    local g=byPlayer[id]
    return g and g==byPlayer[target] and not g.finish and GetGameTimer()>=g.start
        and g.teams[id]~=g.teams[target] or false
end
exports('AllowDamage',function(id,target)
    return opponents(id,target) and not byPlayer[id].players[id].dead and not byPlayer[target].players[target].dead
end)
AddEventHandler('gf_inventory:selectionChanged',function(id)
    local g=byPlayer[id]
    -- Sans liste explicite, le noyau relit et valide lui-même les emplacements du casier.
    if g and not g.finish and not g.players[id].dead then core:UpdateWeapons(id) end
end)
AddEventHandler('gf:playerKilled',function(id,killer,_,mode)
    local g=byPlayer[id]
    if mode~='domination' or not g or g.finish or g.players[id].dead then return end
    g.players[id].dead=GetGameTimer()+Dom.respawn
    TriggerEvent('gf:modeKill',{mode=mode,victim=id,killer=opponents(id,killer) and killer or false})
end)

local function close(g)
    games[g.bucket]=nil
    for id in pairs(g.teams) do
        if reserved[id]==g then reserved[id]=nil end
        if byPlayer[id]==g then core:SetMode(id,'lobby') end
    end
end
local function finish(g,winner,now)
    g.finish,g.winner=now+5000,winner
    for i=1,2 do g.scores[i]=math.min(Dom.target,g.scores[i]) end
    local list={}
    for id,p in pairs(g.players) do list[#list+1]={src=id,won=p.team==winner} end
    if winner>0 and not g.force then
        TriggerEvent('gf:matchEnded',{mode='domination',map='Nuketown',instance=g.bucket,participants=list})
    end
end
if surveyEnabled then print('[Nuketown] Outil de relevé chargé') end
local function tick(g,now)
    if g.finish and now>=g.finish then return close(g) end
    local countdown=math.ceil((g.start-now)/1000)
    -- Le compte à rebours assure aussi une resynchronisation chaque seconde.
    local changed=g.lastCountdown~=countdown
    g.lastCountdown=countdown
    -- Chaque instance conserve ses compteurs privés entre deux pas.
    local counts,teams,near=g.counts,g.present,g.near
    for _,pair in ipairs(counts) do pair[1],pair[2]=0,0 end
    for _,pair in ipairs(near) do pair[1],pair[2]=0,0 end
    teams[1],teams[2]=0,0
    for id,p in pairs(g.players) do
        teams[p.team]=teams[p.team]+1
        p.zone=nil
        local ped=not p.dead and GetPlayerPed(id)
        if ped and ped~=0 and GetEntityHealth(ped)>100 and GetPlayerRoutingBucket(id)==g.bucket then
            local pos=GetEntityCoords(ped)
            for side=1,2 do
                local point=Dom.flags[2*side-1]
                if (pos.x-point.x)^2+(pos.y-point.y)^2<=16^2 and math.abs(pos.z-point.z)<6 then
                    near[side][p.team]=near[side][p.team]+1
                end
            end
            for i,f in ipairs(Dom.flags) do
                if math.abs(pos.z-f.z)<2.4 and (pos.x-f.x)^2+(pos.y-f.y)^2<=Dom.radius^2 then
                    counts[i][p.team]=counts[i][p.team]+1
                    p.zone=i
                end
            end
        end
    end
    if now>=g.start and not g.finish then
        if not g.started then
            for id in pairs(g.teams) do if reserved[id]==g then reserved[id]=nil end end
            g.started=true
        end
        if not next(g.players) then return close(g) end
        if g.trace then
            g.nextPoint=now+Dom.scoreInterval
        elseif not g.force and math.min(teams[1],teams[2])==0 then
            finish(g,0,now)
            changed=true
        else
            for i,f in ipairs(g.flags) do
                local owner,progress,team,contested=f.owner,f.progress,f.team,f.contested
                Dom.step(f,counts[i][1],counts[i][2])
                changed=changed or owner~=f.owner or progress~=f.progress or team~=f.team or contested~=f.contested
            end
            Dom.rotate(g,near,now)
            g.nextPoint=g.nextPoint or g.start+Dom.scoreInterval
            if now>=g.nextPoint then
                g.nextPoint=g.nextPoint+Dom.scoreInterval
                local winner=Dom.score(g.scores,g.flags)
                changed=true
                if winner>0 then finish(g,winner,now) end
            end
        end
    end
    for id,p in pairs(g.players) do
        -- La rotation et la victoire de ce pas précèdent les réapparitions.
        if p.dead and now>=p.dead and not g.finish then spawn(g,id) end
        local respawn=p.dead and math.ceil((p.dead-now)/1000)
        if changed or not p.sent or p.lastZone~=p.zone or p.lastRespawn~=respawn then
            p.sent,p.lastZone,p.lastRespawn=true,p.zone,respawn
            TriggerClientEvent('gf_domination:state',id,{team=p.team,flags=g.flags,zone=p.zone,
                survey=g.survey,
                scores=g.scores,winner=g.winner,respawn=respawn,countdown=countdown})
        end
    end
end
CreateThread(function()
    while true do
        Wait(250)
        if next(games) then
            local now=GetGameTimer()
            for _,g in pairs(games) do tick(g,now) end
        end
    end
end)
AddEventHandler('onResourceStop',function(name)
    if name==GetCurrentResourceName() then for _,g in pairs(games) do close(g) end end
end)

-- Outil temporaire, activé par un fichier local uniquement en solo forcé.
if surveyEnabled then
    local draft='perimetre-brouillon.json'
    local function save(path,points)
        local data=json.encode(points)
        return SaveResourceFile('gf_domination',path,data,#data)
            and LoadResourceFile('gf_domination',path)==data
    end
    RegisterNetEvent('gf_domination:trace',function(action)
        local id=tonumber(source)
        local g=byPlayer[id]
        if not g or g.finish then return end
        local p=g.players[id]
        local now=GetGameTimer()
        if p.traceAt and now-p.traceAt<90 then return end
        p.traceAt=now
        local function reply(msg)
            print(('[Nuketown] %s : %s'):format(id,msg))
            TriggerClientEvent('gf_domination:releve',id,g.trace or false,msg)
        end
        if not g.force or next(g.teams)~=id or next(g.teams,id) or not core:Peut(id,'maps.editer') then
            return reply('Réservé au fondateur en partie forcée solo')
        end
        if byPlayer[id]~=g or g.finish then return end
        if action=='start' then
            if g.trace then return reply('Relevé déjà actif') end
            local ok,points=pcall(json.decode,LoadResourceFile('gf_domination',draft) or '[]')
            if not ok or type(points)~='table' then return reply('Brouillon illisible') end
            g.trace=points
            return reply(#points>0 and 'Brouillon repris' or 'Relevé démarré')
        end
        local points=g.trace
        if not points then return end
        if action=='finish' then
            if #points<3 then return reply('Place au moins trois points') end
            local area=0
            for i,a in ipairs(points) do
                local b=points[i%#points+1]
                area=area+(a.x-6000)*(b.y-10000)-(b.x-6000)*(a.y-10000)
            end
            if math.abs(area)<2 then return reply('Tracé trop petit') end
            if not save('perimetre-nuketown.json',points) then return reply('Échec de sauvegarde') end
            local cleared=save(draft,{})
            g.trace=nil
            g.nextPoint=now+Dom.scoreInterval
            return reply(('Périmètre enregistré • %d points%s'):format(#points,cleared and '' or ' • brouillon conservé'))
        end
        local undo=action=='undo'
        local old
        if undo then
            if #points==0 then return reply('Aucun point à retirer') end
            old=table.remove(points)
        elseif action=='add' then
            local ped=GetPlayerPed(id)
            if p.dead or ped==0 or GetPlayerRoutingBucket(id)~=g.bucket then return end
            local pos=GetEntityCoords(ped)
            if math.abs(pos.x-6000)>90 or math.abs(pos.y-10000)>65 or pos.z<9 or pos.z>30 then
                return reply('Hors de Nuketown')
            end
            if #points>=256 then return reply('Maximum 256 points') end
            local prev=points[#points]
            if prev and (prev.x-pos.x)^2+(prev.y-pos.y)^2<0.04 then return reply('Point trop proche') end
            points[#points+1]={x=pos.x,y=pos.y,z=pos.z}
        else return end
        if not save(draft,points) then
            if undo then points[#points+1]=old else table.remove(points) end
            return reply('Écriture impossible • modification annulée')
        end
        reply(undo and 'Point retiré' or 'Point ajouté')
    end)
end
