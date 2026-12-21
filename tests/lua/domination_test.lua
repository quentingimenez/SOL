local base=(os.getenv('GF_ROOT') or '.')..'/server-data/resources/[sol]/'
dofile(base..'gf_lobby/queue.lua')
local q=LobbyQueue.new()
local parties={}
for i=1,31 do
    parties[i]={members={i}}
    LobbyQueue.join(q,i,i<=19 and 'attack' or 'domination')
end
local function ready(mode) return LobbyQueue.ready(q,parties,function() return true end,mode) end
assert(#ready('attack')==19 and #ready('domination')==12)
assert(not LobbyQueue.pick(ready('attack'),20,30))
assert(#LobbyQueue.pick(ready('domination'),12,20)==12)
dofile(base..'gf_domination/config.lua')
dofile(base..'gf_domination/rules.lua')
local teams,n=Dom.teams({{1,2,3,4},{5,6,7},{8,9,10},{11,12}})
assert(n==6 and teams[1]==teams[4] and teams[5]==teams[10])
local _,balanced=Dom.teams({{1,2,3,4,5,6},{7,8,9,10,11,12},{13,14,15,16,17,18}})
assert(balanced==9)
for i,base in ipairs(Dom.bases) do
    local flag=Dom.flags[i==1 and 1 or 3]
    assert(math.abs(base.x-flag.x)-0.8>Dom.radius)
end
local f={owner=0,progress=0}
for _=1,19 do Dom.step(f,1,0) end
assert(f.owner==0)
Dom.step(f,1,1)
assert(f.owner==0 and f.contested)
Dom.step(f,1,0)
assert(f.owner==1)
for _=1,20 do Dom.step(f,0,1) end
assert(f.owner==2)
local s={199,198}
local scores={0,0}
for _=1,99 do assert(Dom.score(scores,{f,f,{owner=1}})==0) end
assert(scores[1]==99 and scores[2]==198)
assert(Dom.score(scores,{f,f,{owner=1}})==2 and scores[2]==200)
assert(Dom.score(s,{f,f,{owner=1}})==0)
assert(Dom.score(s,{f,f,{owner=1}})==2)
print('Domination OK')
