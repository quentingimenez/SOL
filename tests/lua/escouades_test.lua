-- Un oracle exhaustif indépendant vérifie l'ordre de la file et le meilleur écart.
local base=(os.getenv('GF_ROOT') or '.')..'/server-data/resources/[sol]/'
dofile(base..'gf_lobby/queue.lua')
dofile(base..'gf_attack/chrono.lua')
dofile(base..'gf_attack/rules.lua')
dofile(base..'gf_domination/config.lua')
dofile(base..'gf_domination/rules.lua')

local function groupes(tailles)
    local file, groupes, id = {}, {}, 0
    for i,taille in ipairs(tailles) do
        local g = {}
        for _=1,taille do
            id=id+1
            g[#g+1]=id
        end
        file[i],groupes[i]={partyId=i,members=g},g
    end
    return file,groupes,id
end

local function oracle(tailles, seuil, maximum)
    local premier, ecart, total = nil, math.huge, 0
    for _,n in ipairs(tailles) do total=total+n end
    for masque=0,(1<<#tailles)-1 do
        local effectif=0
        for i,n in ipairs(tailles) do
            if (masque & (1 << (#tailles-i))) ~= 0 then effectif=effectif+n end
        end
        if effectif>=seuil and effectif<=maximum then premier=masque end
        ecart=math.min(ecart,math.abs(total-2*effectif))
    end
    return premier,ecart
end

local manques, valides, essais, attaques, dominations = 0,0,0,0,0
local function verifier(tailles)
    local file,groupes,n=groupes(tailles)
    local attendu,ecart=oracle(tailles,12,20)
    local choisis=LobbyQueue.pick(file,12,20)
    local masque
    if choisis then
        masque=0
        local dernier=0
        for _,g in ipairs(choisis) do
            assert(g.partyId>dernier and file[g.partyId]==g and #g.members==tailles[g.partyId])
            dernier=g.partyId
            masque=masque | (1 << (#tailles-dernier))
        end
    end
    if attendu then valides=valides+1 end
    if masque~=attendu then manques=manques+1 end
    essais=essais+1
    if n>30 then return end
    local e = AttackRules.nouveau({SelectTimeMs=100,PlayersToStart=2},function() return 1 end)
    AttackRules.definirGroupes(e,groupes)
    for id=1,n do AttackRules.arrivee(e,id) end
    AttackRules.debutTest(e,0)
    local function optimum(equipes, a)
        for _,g in ipairs(groupes) do
            for _,id in ipairs(g) do
                if not equipes[id] or equipes[id]~=equipes[g[1]] then return false end
            end
        end
        return math.abs(n-2*a)==ecart
    end
    if not optimum(e.equipes,AttackRules.compter(e,'A')) then attaques=attaques+1 end
    if n<=20 then
        local camps, a = Dom.teams(groupes)
        if not optimum(camps,a) then dominations=dominations+1 end
    end
end

local function enumerer(t)
    if #t>0 then verifier(t) end
    if #t==4 then return end
    for i=1,10 do t[#t+1]=i enumerer(t) t[#t]=nil end
end
enumerer({})
assert(essais==11110 and valides==10550)
local function permuter(t,i)
    if i>#t then return verifier(t) end
    for k=i,#t do
        t[i],t[k]=t[k],t[i]
        permuter(t,i+1)
        t[i],t[k]=t[k],t[i]
    end
end
permuter({8,7,6,5,4},1)
print(('Compositions %d, écarts FIFO %d, Attaque %d, Domination %d'):format(essais,manques,attaques,dominations))
assert(manques==0 and attaques==0 and dominations==0, 'toutes les répartitions doivent respecter les groupes et l’optimum')

local q=LobbyQueue.new()
local file=groupes({10,1,10,7,4})
for i=1,3 do LobbyQueue.join(q,i,'domination') end
local function prendre()
    local prets=LobbyQueue.ready(q,file,function() return true end,'domination')
    return assert(LobbyQueue.pick(prets,12,20))
end
local selection=prendre()
assert(selection[1].partyId==1 and selection[2].partyId==3)
for _,g in ipairs(selection) do LobbyQueue.leave(q,g.partyId) end
for i=4,5 do LobbyQueue.join(q,i,'domination') end
assert(prendre()[1].partyId==2, 'le joueur sauté doit rester le premier en file')
print('Équilibrage optimal et priorité de la file vérifiés')
