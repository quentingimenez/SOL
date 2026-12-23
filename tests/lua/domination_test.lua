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
assert(Dom.procheCloture({x=6000,y=9987.4}))
assert(Dom.procheCloture({x=5946.1,y=10005.2}))
assert(Dom.procheCloture({x=6041,y=10030}))
for _,p in ipairs(Dom.flags) do assert(not Dom.procheCloture(p)) end
for _,p in ipairs(Dom.bases) do assert(not Dom.procheCloture(p)) end
local teams,n=Dom.teams({{1,2,3,4},{5,6,7},{8,9,10},{11,12}})
assert(n==6 and teams[1]==teams[4] and teams[5]==teams[10])
local entiers,balanced=Dom.teams({{1,2,3,4,5,6},{7,8,9,10,11,12},{13,14,15,16,17,18}})
-- Trois groupes de six ne permettent que 6 contre 12 sans scinder une escouade.
assert(balanced==6)
for i=1,18 do assert(entiers[i]==entiers[1+6*((i-1)//6)]) end
for i,base in ipairs(Dom.bases) do
    local flag=Dom.flags[i==1 and 1 or 3]
    assert(math.abs(base.x-flag.x)-0.8>Dom.radius)
end
local game={flags={{owner=1},{owner=0},{owner=2}},sides={1,2}}
Dom.rotate(game,{{0,0},{1,0}},1000)
assert(game.sides[1]==1, 'un éclaireur ne suffit pas')
game.flags[3].owner=1
Dom.rotate(game,{{0,0},{1,0}},2000)
assert(game.sides[1]==2 and game.sides[2]==1, 'C volé')
Dom.rotate(game,{{0,0},{0,3}},3000)
assert(game.sides[1]==2, 'temporisation')
Dom.rotate(game,{{0,0},{0,3}},16000)
assert(game.sides[1]==1, 'pression inverse')
Dom.rotate(game,{{0,3},{0,4}},30000)
assert(game.sides[1]==1, 'ne pas basculer vers un camp plus occupé')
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
