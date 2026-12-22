local root = (os.getenv('GF_ROOT') or '.') .. '/server-data/resources/[sol]/'
local function noop() end
local function client()
    local threads, hooks = {}, {}
    local env = setmetatable({
        CreateThread = function(fn) threads[#threads+1] = coroutine.wrap(fn) end,
        Wait = coroutine.yield,
        RegisterNetEvent = function(k, fn) hooks[k] = fn end,
        source = 65535,
    }, { __index = function(_, k) return _G[k] or noop end })
    return env, threads, hooks
end

local env, threads, hooks = client()
local visible, draws, timers, colours, letters = false, 0, 0, 0, 0
local faces,labels,blips={},{},{}
env.string = setmetatable({char=function(code)
    letters=letters+1
    return string.char(code)
end}, {__index=string})
env.IsSphereVisible = function(_, _, _, radius) assert(radius >= 4) return visible end
env.DrawMarker = function() draws = draws+1 end
env.DrawPoly = function(...)
    draws=draws+1
    faces[#faces+1]={...}
end
local here,blocked,checks={x=6000,y=10000},0,0
local packets,projected,screenX={},true,0.4
local sync
env.PlayerPedId = function() return 1 end
env.GetEntityCoords = function(id) assert(id==1) return here end
env.DisableControlAction = function(group,key,disable)
    assert(group==0 and key==22 and disable)
    blocked=blocked+1
end
env.GetScreenCoordFromWorldCoord = function(x)
    if x==env.Dom.flags[2].x then return projected,screenX,0.5 end
    return true,0.4,0.5
end
env.SendNUIMessage = function(data)
    if data.flags then sync=data.positions return end
    if not data.positions then return end
    local copy={}
    for i=1,3 do
        local p=data.positions[i]
        assert(p~=nil)
        copy[i]=p and {x=p.x,y=p.y} or false
    end
    packets[#packets+1]=copy
end
env.AddTextComponentString = function(name) labels[#labels+1]=name end
env.GetGameTimer = function() timers = timers+1 return 100 end
env.AddBlipForCoord = function(x) return x end
env.SetBlipColour = function(id, colour) colours = colours+1 blips[id]=colour end
for _, file in ipairs({'config', 'client'}) do
    assert(loadfile(root .. 'gf_domination/' .. file .. '.lua', 't', env))()
end
local nearFence=env.Dom.procheCloture
env.Dom.procheCloture=function(pos) checks=checks+1 return nearFence(pos) end
local receive = hooks['gf_domination:state']
local function state(owner,countdown)
    receive({team=1, flags={{owner=owner},{owner=0},{owner=0}},countdown=countdown or 3})
end
hooks['gf_core:modeChanged']('domination')
state(0)
assert(not sync)
local flag=env.Dom.flags[1].x
letters=0
assert(blips[flag]==0)
threads[1]()
assert(draws == 0, 'dessins hors champ : ' .. draws)
assert(timers==0, 'horloge de l’animation hors champ : '..timers)
assert(#packets==1 and not packets[1][1] and not packets[1][2] and not packets[1][3])
visible, timers = true, 0
threads[1]()
assert(draws == 18 and timers == 1)
assert(table.concat(labels,',')=='Drapeau A,Drapeau B,Drapeau C' and #faces==12)
assert(#packets==2)
for i=1,3 do assert(packets[2][i].x==0.4 and packets[2][i].y==0.5) end
assert(letters==0, 'lettres recréées à chaque image : '..letters)
for n=1,12,2 do
    local a,b=faces[n],faces[n+1]
    local i=(n-1)//4+1
    local p=env.Dom.flags[i]
    local tip=p.y+1.25*(math.sin(0.4+i)*0.19)
    if n%4==1 then
        assert(a[1]==p.x and a[2]==p.y and a[3]==p.z+3.3)
        assert(a[4]==p.x+1.25 and a[5]==tip and a[6]==p.z+3.2)
    else
        assert(a[1]==p.x+1.25 and a[2]==tip and a[3]==p.z+3.2)
        assert(a[4]==p.x+1.25 and a[5]==tip and a[6]==p.z+2.42)
    end
    assert(a[7]==p.x and a[8]==p.y and a[9]==p.z+2.52)
    for j=1,3 do assert(a[j]==b[6+j] and a[3+j]==b[3+j] and a[6+j]==b[j]) end
    assert(a[10]==235 and a[11]==238 and a[12]==240 and a[13]==245)
end
state(0,2)
assert(sync and sync[1].x==0.4,'un état par seconde resynchronise aussi la page rechargée')
state(2,2)
assert(not sync)
assert(colours == 4 and blips[flag]==1)
state(1,2)
assert(colours==5 and blips[flag]==3)
hooks['gf_core:modeChanged']('lobby')
assert(threads[1]() > 0 and draws == 18)
hooks['gf_core:modeChanged']('domination')
state(2)
assert(colours == 8 and blips[flag]==1 and not sync)
-- Isoler le coût Lua du dessin. Les natives simulées ne construisent plus
-- de tables de résultats pendant la fenêtre de mesure.
env.DrawMarker,env.DrawPoly,env.AddTextComponentString=noop,noop,noop
threads[1]()
assert(#packets==3 and packets[3][2].x==0.4,'renvoyer les repères à la reprise')
local previous=checks
collectgarbage('collect')
collectgarbage('stop')
local debut=collectgarbage('count')
for _=1,600 do threads[1]() end
local cout=collectgarbage('count')-debut
collectgarbage('restart')
assert(cout<16, ('mémoire temporaire des drapeaux sur 600 images : %.1f Kio'):format(cout))
assert(#packets==3 and checks==previous and blocked==0,'caméra et joueur immobiles')
here.y,screenX=9987.4,0.6
threads[1]()
threads[1]()
assert(#packets==4 and packets[4][2].x==0.6 and packets[4][1].x==0.4)
assert(checks==previous+1 and blocked==2,'empêcher l’escalade à chaque image')
projected=false
threads[1]()
threads[1]()
assert(#packets==5 and not packets[5][2] and packets[5][3].y==0.5 and blocked==4)
projected,here.y=true,10000
threads[1]()
assert(#packets==6 and packets[6][2].x==0.6 and blocked==4)
visible=false
threads[1]()
threads[1]()
assert(#packets==7 and not packets[7][1] and not packets[7][2] and not packets[7][3])
print('Domination : rendu, couleurs et retour vérifiés')
