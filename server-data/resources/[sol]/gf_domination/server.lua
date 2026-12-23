local core=exports.gf_core
local P=GfParticipants
-- Les parties et leurs places appartiennent aux UID. Le seul index par
-- adresse permet de retrouver la fiche lors d'un événement du moteur.
local games,places,contacts={}, {}, {}
local surveyEnabled=LoadResourceFile and LoadResourceFile('gf_domination','survey.local')=='on'
local function register()
    core:RegisterMode('domination',{label='Domination',bucket=600000,allowDamageExport='AllowDamage'})
end
register()

local function joueur(route)
    local p=contacts[route]
    if p and p.entree then return p end
end

local function present(p)
    return contacts[p.route]==p and P.presente(p.route,p.visite)
end

local function leave(p)
    if not p or contacts[p.route]~=p then return end
    local uid=p.visite.uid
    contacts[p.route],places[uid],p.partie.players[uid]=nil,nil,nil
end

local function rapatrier(route,v)
    local reservation=contacts[route]
    if not v or core:GetMode(route)~='domination' then return end
    local ok,meme=pcall(function() return exports.gf_db:MemeSession(route,v.compte,v.jeton) end)
    if not ok or meme~=true or reservation~=contacts[route] or joueur(route) then return end
    -- Le noyau a pu changer le mode juste avant une coupure. Une place
    -- réservée sans entrée ne suffit pas pour reprendre le transfert.
    leave(reservation)
    core:SetMode(route,'lobby')
end

AddEventHandler('onResourceStart',function(name)
    if name=='gf_core' then register() end
    if name~=GetCurrentResourceName() then return end
    for _,valeur in ipairs(GetPlayers()) do
        local route=tonumber(valeur)
        rapatrier(route,P.capturer(route))
    end
end)

-- Une nouvelle demande peut remplacer une réservation révoquée. Une place
-- occupée ou invérifiable reste intacte, même en cas de panne du registre.
local function disponible(p)
    return not p or (not p.entree and P.statut(p.route,p.visite)==false)
end

exports('PrepareMatch',function(groups,map,force)
    if GetInvokingResource()~='gf_lobby' or map~='nuketown' then return false end
    if force~=nil and type(force)~='boolean' then return false end
    local groupes,candidats,count=P.groupes(groups,20)
    if not groupes then return false end
    local teams,n=Dom.teams(groupes)
    if not force and (count<12 or n==0) then return false end
    for _,p in pairs(candidats) do
        if core:GetMode(p.route)~='lobby' then return false end
    end
    -- N'enlever aucune ancienne réservation avant le dernier contrôle.
    for uid,p in pairs(candidats) do
        if not P.presente(p.route,p.visite) or not disponible(places[uid])
            or not disponible(contacts[p.route]) then return false end
    end
    local bucket=600001
    while games[bucket] do bucket=bucket+1 end
    SetRoutingBucketPopulationEnabled(bucket,false)
    local game={bucket=bucket,players={},scores={0,0},flags={},cursor={0,0},sides={1,2},force=force==true,
        attendus=count,colonnes={2,math.max(2,math.ceil((count-n)/5))},
        start=GetGameTimer()+5000,teams=teams,survey=surveyEnabled and force==true and count==1 or false}
    game.counts,game.present,game.near={}, {0,0}, {{0,0},{0,0}}
    for i=1,3 do
        game.flags[i]={owner=0,progress=0}
        game.counts[i]={0,0}
    end
    games[bucket]=game
    for uid,p in pairs(candidats) do
        leave(places[uid])
        leave(contacts[p.route])
        p.partie,p.team=game,teams[uid]
        places[uid],contacts[p.route]=p,p
    end
    return true
end)

local function begin(g)
    if g.started or not next(g.players) then return end
    g.started=true
    local joueurs={}
    for _,p in pairs(g.players) do
        local fiche=P.confirmer(p.route,p.visite,p.team)
        if fiche then joueurs[#joueurs+1]=fiche end
    end
    TriggerEvent('gf:matchStarted',{mode='domination',map='Nuketown',instance=g.bucket,
        joueurs=joueurs,forced=g.force})
end

local function abandon(g,raison)
    if not g.started or g.closed then return end
    g.closed=true
    TriggerEvent('gf:matchAborted',{mode='domination',map='Nuketown',instance=g.bucket,
        raison=raison,forced=g.force})
end

local function spawn(p)
    local g,v,route=p.partie,p.visite,p.route
    local function actuel()
        return p.visite==v and not g.finish and present(p)
    end
    if p.chargement or not actuel() then return end
    -- Le casier et les accessoires peuvent suspendre ce rappel. En cas de
    -- réouverture, garder l'attente de la vie, jamais l'ancienne sélection.
    p.chargement=true
    local ids=core:ResolveSelection(route)
    local armes=actuel() and core:BuildWeaponList(ids,route)
    p.chargement=nil
    if not armes or not actuel() then return end
    local side=g.sides[p.team]
    local base=Dom.bases[side]
    -- Cinq rangées comme sur la carte relevée. Le nombre de colonnes
    -- suit l'effectif de l'équipe, même quand les bases sont inversées.
    local colonnes=g.colonnes[p.team]
    local i=g.cursor[side]%(colonnes*5)
    g.cursor[side]=i+1
    p.dead,p.attente=nil,nil
    p.vie={}
    -- Les colonnes supplémentaires s'éloignent du drapeau du camp.
    local colonne=i%colonnes
    local decalage=(colonne-0.5)*1.6
    if colonne>=2 and side==1 then decalage=-decalage end
    core:Spawn(route,{x=base.x+decalage,y=base.y+math.floor(i/colonnes)*1.45-2.9,
        z=13.5,heading=base.h,armour=100,weapons=armes})
end

AddEventHandler('gf:modeJoined',function(route,mode)
    if mode~='domination' then return end
    local p=contacts[route]
    if not p then return rapatrier(route,P.capturer(route)) end
    if not present(p) then
        local v=P.capturer(route)
        if v then leave(p) end
        return rapatrier(route,v)
    end
    if p.entree then return end
    local g=p.partie
    p.entree,p.attente,p.kills,p.deaths=true,true,0,0
    g.players[p.visite.uid]=p
    g.attendus=g.attendus-1
    SetPlayerRoutingBucket(route,g.bucket)
    core:SetTeam(route,p.team)
    if g.attendus==0 then begin(g) end
    spawn(p)
end)
AddEventHandler('gf:modeLeft',function(route,mode) if mode=='domination' then leave(joueur(route)) end end)
AddEventHandler('playerDropped',function()
    local route=tonumber(source)
    local p=contacts[route]
    if not p then return end
    local v=p.visite
    P.depart(route,v,function()
        if p.visite==v then leave(p) end
    end)
end)

AddEventHandler('gf_db:sessionRouverte',function(route,compte,jeton)
    local p=joueur(route)
    local v=P.capturer(route)
    if not v or v.compte~=compte or v.jeton~=jeton then return end
    if not p then return rapatrier(route,v) end
    if p.visite.compte==compte and p.visite.uid==v.uid and p.visite.jeton~=jeton then
        p.visite=v
    end
end)

local function opponents(p,t)
    if not p or not t or p.partie~=t.partie or p.team==t.team then return false end
    local g=p.partie
    return not g.pause and not g.finish and GetGameTimer()>=g.start
end

local function vivant(p)
    return not p.dead and not p.attente
end

local function garde(p)
    local v,vie=p.visite,p.vie
    return function()
        return p.visite==v and p.vie==vie and vivant(p) and not p.partie.finish and present(p)
    end
end

exports('AllowDamage',function(id,target)
    local p,t=joueur(id),joueur(target)
    return opponents(p,t) and vivant(p) and vivant(t) and present(p) and present(t)
end)
AddEventHandler('gf_inventory:selectionChanged',function(route)
    local p=joueur(route)
    -- Sans liste explicite, le noyau relit et valide lui-même les emplacements du casier.
    if p and not p.partie.finish and vivant(p) and present(p) then core:UpdateWeapons(route,nil,garde(p)) end
end)
AddEventHandler('gf:playerKilled',function(route,killer,_,mode)
    local p=joueur(route)
    if mode~='domination' or not p or p.partie.finish or not vivant(p) then return end
    if not present(p) then
        -- La vie est déjà close dans gf_core. Garder l'attente de réapparition
        -- pendant la reprise, sans attribuer de mort à une autre visite.
        if not P.capturer(route) then p.dead=GetGameTimer()+Dom.respawn end
        return
    end
    local g,t=p.partie,joueur(killer)
    begin(g)
    p.dead,p.deaths=GetGameTimer()+Dom.respawn,p.deaths+1
    local credit=opponents(p,t) and present(t)
    if credit then t.kills=t.kills+1 end
    local cible=P.confirmer(route,p.visite,p.team)
    local tireur=credit and P.confirmer(t.route,t.visite,t.team)
    if cible then
        TriggerEvent('gf:modeKill',{mode=mode,victim=cible,killer=tireur or false,instance=g.bucket,forced=g.force})
    end
end)

local function close(g,coreArrete)
    abandon(g,'interruption')
    local attente=false
    for uid in pairs(g.teams) do
        local p=places[uid]
        if p and p.partie==g then
            if coreArrete or not p.entree then leave(p)
            elseif present(p) then
                core:SetMode(p.route,'lobby')
                leave(p)
            elseif P.statut(p.route,p.visite)==false then leave(p)
            else attente=true end
        end
    end
    -- Tant que la session est illisible on conserve le monde, sans l'attribuer
    -- à une nouvelle partie. Un départ effectif retire la participation.
    if not attente then games[g.bucket]=nil end
end

local function finish(g,winner,now)
    g.finish,g.winner=now+5000,winner
    if winner==0 then return abandon(g,'équipe vide') end
    g.closed=true
    local participants,rows={},{}
    for _,p in pairs(g.players) do
        local fiche=P.confirmer(p.route,p.visite,p.team)
        if fiche then
            fiche.won=p.team==winner
            participants[#participants+1]=fiche
            rows[#rows+1]={name=fiche.nom,team=p.team,kills=p.kills,deaths=p.deaths}
        end
    end
    table.sort(rows,function(a,b)
        if a.kills~=b.kills then return a.kills>b.kills end
        if a.deaths~=b.deaths then return a.deaths<b.deaths end
        return a.name<b.name
    end)
    -- Le HUD borne uniquement la largeur des barres. Le journal conserve le départage.
    local score={g.scores[1],g.scores[2]}
    TriggerEvent('gf:matchEnded',{mode='domination',map='Nuketown',instance=g.bucket,forced=g.force,
        score=score,winner=winner,participants=participants})
    TriggerEvent('gf:matchResults',{mode='domination',instance=g.bucket,forced=g.force,rows=rows})
end
if surveyEnabled then print('[Nuketown] Outil de relevé chargé') end
local function tick(g,now)
    if g.finish and now>=g.finish then return close(g) end
    -- Le point et les résultats appartiennent aux mêmes participants. Geler
    -- le chrono avant tout calcul tant qu'une visite reste à confirmer.
    local ecoule=g.dernier and now-g.dernier or 0
    g.dernier=now
    for _,p in pairs(g.players) do
        local statut=P.statut(p.route,p.visite)
        if statut==false then
            TriggerEvent('gf:participationRetiree',{mode='domination',instance=g.bucket,
                joueur=p.visite,equipe=p.team})
            leave(p)
        elseif not statut then
            g.pause=true
            if g.start>now-ecoule then g.start=g.start+ecoule end
            if g.nextPoint then g.nextPoint=g.nextPoint+ecoule end
            return
        end
        p.pas=p.visite
    end
    g.pause=nil
    local countdown=math.ceil((g.start-now)/1000)
    -- Le compte à rebours assure aussi une resynchronisation chaque seconde.
    local changed=g.lastCountdown~=countdown
    g.lastCountdown=countdown
    -- Chaque instance conserve ses compteurs privés entre deux pas.
    local counts,teams,near=g.counts,g.present,g.near
    for _,pair in ipairs(counts) do pair[1],pair[2]=0,0 end
    for _,pair in ipairs(near) do pair[1],pair[2]=0,0 end
    teams[1],teams[2]=0,0
    for _,p in pairs(g.players) do
        teams[p.team]=teams[p.team]+1
        p.zone=nil
        local ped=vivant(p) and GetPlayerPed(p.route)
        if ped and ped~=0 and GetEntityHealth(ped)>100 and GetPlayerRoutingBucket(p.route)==g.bucket then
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
        if not g.reservationsFermees then
            for uid in pairs(g.teams) do
                local p=places[uid]
                if p and p.partie==g and not p.entree then leave(p) end
            end
            g.reservationsFermees=true
        end
        if not next(g.players) then return close(g) end
        begin(g)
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
    -- Sans attente les confirmations du début du pas restent valides.
    -- Dès la première lecture de casier, revérifier tous les envois suivants.
    local relire=false
    for _,p in pairs(g.players) do
        -- La rotation et la victoire de ce pas précèdent les réapparitions.
        if p.pas==p.visite and (p.attente or (p.dead and now>=p.dead)) then
            relire=true
            spawn(p)
        end
        local respawn=p.dead and math.ceil((p.dead-now)/1000)
        local diffuser=changed or not p.sent or p.lastZone~=p.zone or p.lastRespawn~=respawn
        if diffuser and p.pas==p.visite and (not relire or present(p)) then
            p.sent,p.lastZone,p.lastRespawn=true,p.zone,respawn
            TriggerClientEvent('gf_domination:state',p.route,{team=p.team,flags=g.flags,zone=p.zone,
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
    if name==GetCurrentResourceName() or name=='gf_core' then
        for _,g in pairs(games) do close(g,name=='gf_core') end
    end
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
        local p=joueur(id)
        if not p or not vivant(p) or p.partie.finish or not present(p) then return end
        local g,v,actuel=p.partie,p.visite,garde(p)
        local now=GetGameTimer()
        if p.traceAt and now-p.traceAt<90 then return end
        p.traceAt=now
        local function reply(msg)
            if not actuel() then return end
            print(('[Nuketown] UID %s : %s'):format(v.uid,msg))
            TriggerClientEvent('gf_domination:releve',id,g.trace or false,msg)
        end
        if not g.force or next(g.teams)~=v.uid or next(g.teams,v.uid) or not core:Peut(id,'maps.editer') then
            return reply('Réservé au fondateur en partie forcée solo')
        end
        if not actuel() then return end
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
            if ped==0 or GetPlayerRoutingBucket(id)~=g.bucket then return end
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
