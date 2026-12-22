-- Un pas par quart de seconde, indépendamment du nombre de joueurs.
function Dom.step(f,a,b)
    f.contested = a>0 and b>0
    if f.contested then return end
    local team = a>0 and 1 or b>0 and 2 or 0
    if team==0 or team==f.owner or (f.progress>0 and team~=f.team) then
        f.progress=math.max(0,f.progress-1)
        if f.progress==0 then f.team=nil end
        return
    end
    f.team=team
    f.progress=f.progress+1
    if f.progress>=Dom.ticks then f.owner,f.progress,f.team=team,0,nil end
end

-- Les camps sont complémentaires. Seules les prochaines réapparitions changent.
function Dom.rotate(g,near,now)
    if now < (g.lockUntil or 0) then return end
    local gain = 0
    local danger = false
    for team=1,2 do
        local side,enemy=g.sides[team],3-team
        local here,away=near[side][enemy],near[3-side][enemy]
        local lost=g.flags[2*side-1].owner==enemy
        gain=gain+here-away
        local invaded=here>near[side][team] and g.flags[2*side-1].team==enemy
        if here>away and (here>=2 or lost or invaded) then
            danger=true
        end
    end
    if danger and gain>0 then
        g.sides[1],g.sides[2]=g.sides[2],g.sides[1]
        g.lockUntil=now+12000
    end
end

function Dom.score(scores,flags)
    for _, flag in ipairs(flags) do
        if flag.owner>0 then scores[flag.owner]=scores[flag.owner]+1 end
    end
    if math.max(scores[1],scores[2])<Dom.target or scores[1]==scores[2] then return 0 end
    return scores[1]>scores[2] and 1 or 2
end

-- Privilégier les groupes entiers à effectifs équilibrés.
function Dom.teams(groups)
    local total,sets=0,{[0]={}}
    for _,group in ipairs(groups) do
        for n=total,0,-1 do
            if sets[n] and not sets[n+#group] then
                local ids={table.unpack(sets[n])}
                for _,id in ipairs(group) do ids[#ids+1]=id end
                sets[n+#group]=ids
            end
        end
        total=total+#group
    end
    local half=math.floor(total/2)
    while not sets[half] do half=half-1 end
    -- Un groupe trop grand pour un match équitable doit être réparti.
    -- Conserver les groupes déjà placés et compléter avec un seul autre.
    local out={}
    for _,g in ipairs(groups) do for _,id in ipairs(g) do out[id]=2 end end
    for _,id in ipairs(sets[half]) do out[id]=1 end
    local missing=math.floor(total/2)-half
    if missing>0 then
        for _,group in ipairs(groups) do
            if out[group[1]]==2 and #group>=missing then
                for i=1,missing do out[group[i]]=1 end
                half=half+missing
                break
            end
        end
    end
    return out,half
end
