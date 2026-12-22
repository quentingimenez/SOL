-- Boucles d'Attaque sur le vrai client avec 40 joueurs et un contour en pente.
package.path = (os.getenv('GF_ROOT') or '.') .. '/tests/lua/lib/?.lua;' .. package.path
local F = require('fivem')
local base = 'server-data/resources/[sol]/gf_attack/'
local function noop() end
local function no() return false end
local function yes() return 1 end -- BOOL FiveM
local function setup()
    local commands, players, bags = {}, {}, {}
    local n = { circles=0, pins=0, removed=0, polys=0, markers=0, ids=0, mode=0, rects=0, text={}, coords=0, sorts=0 }
    local team = { gf_team='A', gf_alive=true }
    local sb = F.sandbox({resource='gf_attack', globals={
        RegisterCommand = function(k, f) commands[k] = f end, RegisterKeyMapping = noop,
        Wait = coroutine.yield,
        table = setmetatable({ sort = function(t)
            n.sorts = n.sorts+1
            return table.sort(t)
        end }, {__index=table}),
        AddStateBagChangeHandler = function(k, _, fn) bags[k] = fn end,
        LocalPlayer = {state=setmetatable(team, {__index=function(_, k)
            if k == 'gf_mode' then n.mode = n.mode+1 return 'attack' end
        end})},
        PlayerId = function() n.ids = n.ids+1 return 0 end,
        PlayerPedId = function() return 100 end,
        GetPlayerServerId = function(id) return id+1 end,
        GetPlayerPed = function(id) return id+100 end,
        GetPlayerFromServerId = function(id) return id-1 end,
        GetPlayerName = function(id) return 'joueur '..id end,
        GetActivePlayers = function() return players end,
        GetEntityCoords = function(ped)
            if ped == 100 then n.coords = n.coords+1 end
            return {x=30, y=0, z=0}
        end,
        GetVehiclePedIsIn = function() return 0 end,
        IsPedInAnyVehicle = no, IsEntityDead = no, IsEntityVisible = yes,
        NetworkSetInSpectatorMode = function(on, ped) n.target = on and ped end,
        DisableControlAction = noop, IsDisabledControlJustPressed = no,
        AddBlipForRadius = function() n.circles = n.circles+1 return n.circles end,
        AddBlipForCoord = function() n.pins = n.pins+1 return -n.pins end,
        RemoveBlip = function(id) if id > 0 then n.removed = n.removed+1 end end,
        SetBlipColour = noop, SetBlipAlpha = noop, SetBlipSprite = noop,
        SetBlipRoute = function(_, on) n.route = on end,
        SetBlipRouteColour = noop, BeginTextCommandSetBlipName = noop, EndTextCommandSetBlipName = noop,
        DrawPoly = function(...) n.polys = n.polys+1 n.last = {...} end,
        DrawMarker = function() n.markers = n.markers+1 end,
        DrawRect = function() n.rects = n.rects+1 end,
        SetTextFont = noop, SetTextScale = noop, SetTextColour = noop, SetTextOutline = noop,
        SetTextCentre = noop, BeginTextCommandDisplayText = noop, EndTextCommandDisplayText = noop,
        AddTextComponentSubstringPlayerName = function(s) n.text[#n.text+1] = s end,
        IsSphereVisible = no,
        RequestAnimDict = noop, HasAnimDictLoaded = yes, TaskPlayAnim = noop, DisablePlayerFiring = noop,
        StopAnimTask = noop, RemoveAnimDict = noop,
        GetEntityHealth = function() return 120 end, GetEntityMaxHealth = function() return 200 end,
        SetEntityHealth = function(_, hp) n.health = hp end,
    }})
    for id=0,39 do
        players[#players+1] = id
        local state = sb.env.Player(id+1).state
        state.gf_team, state.gf_alive = id%2==0 and 'A' or 'B', true
    end
    sb:load(base..'config.lua')
    sb:load(base..'client.lua')
    local function zone(defenders, phase, size, edit)
        local w = size or 10
        local data = {name='Pente', phase=phase or 'place', defenders=defenders,
            center={x=0,y=0,z=5},
            points={{x=-w,y=-10,z=0},{x=w,y=-10,z=10},{x=w,y=10,z=10},{x=-w,y=10,z=0}}}
        if edit then edit(data) end
        sb:emit('gf_attack:zone', data)
    end
    local threads, delays = {}, {}
    local function frame()
        local i = 1
        while i <= #sb.threads do
            local thread = threads[i] or coroutine.create(sb.threads[i])
            threads[i] = thread
            if coroutine.status(thread) ~= 'dead' and sb.now >= (delays[i] or 0) then
                local ok, wait = coroutine.resume(thread)
                assert(ok, debug.traceback(thread, wait))
                delays[i] = sb.now+(wait or 0)
            end
            i = i+1
        end
    end
    zone('B')
    n.ids = 0
    return sb, n, frame, zone, bags, commands
end

local function walls()
    local sb,n,frame,zone = setup()
    frame()
    assert(n.polys == 0, 'triangles hors champ : '..n.polys)
    local tested = 0
    sb.env.IsSphereVisible = function(x,y,z,r)
        tested = tested+1
        if y ~= -10 then return false end
        -- Le mur suit le relief. Les quatre coins doivent rester dans la sphère.
        for _, u in ipairs({-10,10}) do
            for _, v in ipairs({-5,35}) do
                assert((x-u)^2+(y+10)^2+(z-v)^2 <= r*r+1e-6 and r < 24)
            end
        end
        return 1
    end
    frame()
    assert(tested == 4 and n.polys == 4 and n.last[3] == -5 and n.last[6] == 35)
    sb.env.IsSphereVisible = yes
    frame()
    assert(n.polys == 20)
    sb.env.GetEntityCoords = function() return {x=360,y=0,z=0} end
    frame()
    assert(n.polys == 20, 'à 350 m du milieu, aucun segment ne passe le seuil')
    zone('B', 'live', 11)
    frame()
    assert(n.polys == 24, 'le segment déplacé à 349 m doit réapparaître')
end

local function map()
    local sb,n,_,zone,bags = setup()
    local circles = n.circles
    assert(circles > 0 and n.route)
    zone('A')
    assert(not n.route and n.text[#n.text] == 'À défendre : Pente')
    sb.env.LocalPlayer.state.gf_team='B'
    bags.gf_team()
    sb:advance(100)
    assert(n.route and n.text[#n.text] == 'À attaquer : Pente')
    assert(n.circles == circles and n.removed == 0, ('cercles pour %d points initiaux : %d'):format(circles,n.circles))
    zone('A','live',10,function(z) z.name='Colline' end)
    assert(n.circles==circles and n.text[#n.text]=='À attaquer : Colline')
    zone('A','live',11)
    assert(n.circles > circles and n.removed == circles)
    for _,axis in ipairs({'x','y','z'}) do
        for _,field in ipairs({'center','point'}) do
            local before=n.pins
            zone('A','live',11,function(z)
                local p = field=='center' and z.center or z.points[1]
                p[axis]=p[axis]+1
            end)
            assert(n.pins==before+1)
            zone('A','live',11)
        end
    end
    bags.gf_team()
    sb:emit('gf_attack:clear')
    sb:advance(100)
    assert(n.removed == n.circles)
end

local function vehicle()
    local sb,n,frame = setup()
    local x=45
    sb.env.GetVehiclePedIsIn=function() return 777 end
    sb.env.GetEntityCoords=function(id) return {x=id==777 and x or 30,y=0,z=0} end
    sb.env.SetEntityCoordsNoOffset=function(id, target)
        assert(id==777)
        n.moved=target
    end
    sb.env.SetEntityVelocity=noop
    frame()
    x=0
    frame()
    assert(n.moved==45, 'zone fermée, dernière position du véhicule')
end

local function allies()
    local sb,n,frame = setup()
    frame()
    assert(n.markers == 19)
    assert(n.ids == 1 and n.coords == 1, ('PlayerId %d, position locale %d'):format(n.ids,n.coords))
    sb:emit('gf_attack:spectate', true)
    n.ids = 0
    frame()
    assert(n.markers == 19 and n.target == 102 and n.ids == 1)
    sb.env.Player(3).state.gf_alive = false
    frame()
    assert(n.target == 104)
    sb.env.IsDisabledControlJustPressed = function(_, key) return key == 24 end
    frame()
    assert(n.target == 138, 'clic précédent en début de liste')
end

local function spectator()
    local sb,n,frame = setup()
    local ids = {8, 0, 7, 4, 2}
    sb.env.GetActivePlayers = function() return ids end
    sb:emit('gf_attack:spectate', true)
    local function expect(ped, rank)
        frame()
        assert(n.target == ped and n.text[#n.text-1]:find(rank, 1, true), 'rang attendu '..rank)
    end
    for _=1,60 do expect(102,'(1/3)') end
    assert(n.sorts == 0, 'tris sans action du spectateur : '..n.sorts)
    sb.env.IsDisabledControlJustPressed = function(_, k) return k == 25 end
    expect(104,'(2/3)')
    expect(108,'(3/3)')
    expect(102,'(1/3)')
    sb.env.IsDisabledControlJustPressed = function() return true end
    expect(102,'(1/3)')
    sb.env.IsDisabledControlJustPressed = no
    sb.env.Player(3).state.gf_team = 'B'
    expect(104,'(1/2)')
    ids = {2, 8, 0}
    expect(108,'(1/1)')
    sb.env.Player(3).state.gf_team = 'A'
    expect(108,'(2/2)')
    sb.env.LocalPlayer.state.gf_team = nil
    frame()
    assert(n.target == false and n.text[#n.text]=='Aucun allié en vie')
    sb.env.LocalPlayer.state.gf_team = 'A'
    expect(102,'(1/2)')
    ids = {8,4,0}
    sb.env.IsDisabledControlJustPressed = function(_, k) return k == 25 end
    expect(108,'(2/2)')
    ids = {7,0}
    frame()
    assert(n.target == false and n.text[#n.text]=='Aucun allié en vie')
    ids = {2,0}
    expect(102,'(1/1)')
end

local function care()
    local sb,n,frame,_,_,commands = setup()
    sb:emit('gf_attack:items', {bandage=0,kevlar=2})
    for _=1,60 do frame() sb:advance(16) end
    assert(n.mode==0, 'lectures du mode sans soin ni message : '..n.mode)
    commands['+gf_bandage']()
    frame()
    assert(n.text[#n.text]=='Plus de bandage')
    sb.env.LocalPlayer.state.gf_alive=false
    frame()
    assert(n.text[#n.text]~='Plus de bandage')
    sb.env.LocalPlayer.state.gf_alive=true
    sb.env.LocalPlayer.state.gf_mode='lobby'
    frame()
    assert(n.text[#n.text]~='Plus de bandage')
    sb.env.LocalPlayer.state.gf_mode=nil
    sb:emit('gf_attack:items', nil)
    frame()
    assert(n.text[#n.text]~='Plus de bandage')
    sb:emit('gf_attack:items', {bandage=2,kevlar=2})
    frame()
    assert(n.text[#n.text]=='Plus de bandage')
    sb:advance(1800)
    frame()
    assert(n.text[#n.text]~='Plus de bandage')
    sb:emit('gf_attack:items', {bandage=2,kevlar=2})
    sb:emit('gf_attack:applyItem','bandage')
    frame()
    assert(n.rects==2 and not n.health, 'barre dès la première image')
    sb:advance(1500)
    frame()
    assert(n.rects==4 and not n.health)
    sb:advance(1500)
    frame()
    assert(n.health==170)
    frame()
    n.mode=0
    frame()
    assert(n.mode==0, 'aucune lecture après le soin')
end

local errors = {}
for name,test in pairs({murs=walls, carte=map, allies=allies, spectateur=spectator, soins=care, vehicule=vehicle}) do
    local ok,err = pcall(test)
    if not ok then errors[#errors+1] = name..' '..err end
end
assert(#errors==0, table.concat(errors,'\n'))
print('Attaque : murs, carte, 40 joueurs et soins contrôlés')
