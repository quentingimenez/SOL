-- =============================================================================
--  gf_lobby: the 3D scene is only redone when something changed (PC-05).
--  Run from the repository root: lua5.4 tests/lua/lobby_scene_test.lua
--
--  Part 1 tests the pure decisions of scene.lua. Part 2 loads the real client
--  scripts, in manifest order, in a fake FiveM whose natives keep the state of
--  each ped, and counts what every received state does to them.
-- =============================================================================

package.path = (os.getenv('GF_ROOT') or '.') .. '/tests/lua/lib/?.lua;' .. package.path
local T = require('assert')
local F = require('fivem')

local DIR = 'server-data/resources/[sol]/gf_lobby/'

-- ------------------------------------------------------- Part 1: pure decisions
dofile(F.root() .. '/' .. DIR .. 'scene.lua')

-- Au-delà de quatre, le joueur local partage la quatrième place à l'écran.
for slot = 1, 10 do
    local place, count = GFLobbyScene.displaySlot(slot, 10)
    assert(place == math.min(slot, 4) and count == 4)
    local visible = 0
    for other = 1, 10 do
        if GFLobbyScene.visible(slot, other) then visible = visible + 1 end
    end
    assert(visible == 4 and GFLobbyScene.visible(slot, slot))
end

-- FiveM BOOL natives return 1 or false in Lua, never true.
local function inputs()
    return { ped = 10, party = 4, slot = 1, count = 2, appearance = 'a' },
        { party = 4, slot = 1, count = 2, appearance = 'a', model = 77, x = 0.0, y = 0.0, z = 1000.0, heading = 0.0 },
        { ped = 10, model = 77, visible = 1, frozen = 1, camera = 1, x = 0.0, y = 0.0, z = 1000.0, heading = 0.0 }
end

-- Changes one field of one table and returns the decision.
local function reasonWith(which, field, value)
    local done, wanted, seen = inputs()
    local target = ({ done = done, wanted = wanted, seen = seen })[which]
    target[field] = value
    return GFLobbyScene.placeReason(done, wanted, seen)
end

do
    local done, wanted, seen = inputs()
    T.equal(GFLobbyScene.placeReason(done, wanted, seen), nil, 'nothing changed: the scene is kept')
    T.equal(GFLobbyScene.placeReason(nil, wanted, seen), 'first', 'nothing presented yet: redone')
    T.equal(GFLobbyScene.placeReason(done, wanted, { ped = 10 }), 'hidden', 'ped that cannot be read: redone')
end

for _, case in ipairs({
    { 'seen', 'ped', 11, 'ped' },
    { 'wanted', 'party', 5, 'party' },
    { 'wanted', 'slot', 2, 'slot' },
    { 'done', 'slot', nil, 'slot' },
    { 'wanted', 'count', 3, 'count' },
    { 'wanted', 'appearance', 'b', 'appearance' },
    { 'done', 'appearance', nil, 'appearance' },
    { 'seen', 'model', 78, 'model' },
    { 'seen', 'visible', false, 'hidden' },
    { 'seen', 'frozen', false, 'unfrozen' },
    { 'seen', 'camera', false, 'camera' },
    { 'seen', 'x', 0.06, 'position' },
    { 'seen', 'x', -0.06, 'position' },
    { 'seen', 'y', 0.06, 'position' },
    { 'seen', 'z', 999.8, 'position' }, -- the 0.2 m fall measured in game
    { 'seen', 'x', 0 / 0, 'position' },
    { 'seen', 'heading', 1.0, 'heading' },
    { 'seen', 'heading', 359.0, 'heading' },
    { 'seen', 'heading', 180.0, 'heading' },
    { 'seen', 'heading', 0 / 0, 'heading' },
}) do
    local which, field, value, expected = table.unpack(case, 1, 4)
    T.equal(reasonWith(which, field, value), expected,
        ('%s.%s = %s'):format(which, field, tostring(value)))
end

-- The distance is measured in 3D: 0.04 m on two axes is more than 0.05 m.
do
    local done, wanted, seen = inputs()
    seen.x, seen.y = 0.04, 0.04
    T.equal(GFLobbyScene.placeReason(done, wanted, seen), 'position', 'distance adds up x and y')
    seen.y, seen.z = 0.0, 1000.04
    T.equal(GFLobbyScene.placeReason(done, wanted, seen), 'position', 'distance adds up x and z')
end

-- Rounding of the game must not trigger a redo.
T.equal(reasonWith('seen', 'x', 0.05), nil, 'exactly on the position tolerance is kept')
T.equal(reasonWith('seen', 'z', 1000.0001), nil, 'float rounding is kept')
T.equal(reasonWith('seen', 'heading', 0.5), nil, 'exactly on the heading tolerance is kept')
T.equal(reasonWith('seen', 'heading', 359.9), nil, 'heading just under 360 is the same as 0')
T.equal(reasonWith('seen', 'heading', -0.1), nil, 'heading just under 0 is the same as 0')
T.equal(reasonWith('wanted', 'heading', 360.0), nil, 'heading 360 is the same as 0')

-- Same checks away from the origin and from heading 0.
do
    local done, wanted, seen = inputs()
    for key, value in pairs({ x = 3.0, y = -8.0, z = 20.0, heading = 90.0 }) do
        wanted[key], seen[key] = value, value
    end
    T.equal(GFLobbyScene.placeReason(done, wanted, seen), nil, 'stage away from the origin: kept')
    seen.heading = 270.0
    T.equal(GFLobbyScene.placeReason(done, wanted, seen), 'heading', 'stage away from the origin: turned back')
end

do
    local known = { ped = 200, model = 77, key = 'k' }
    T.equal(GFLobbyScene.remoteChanged(known, 200, 77, 'k'), false, 'remote: same ped, model and key')
    T.equal(GFLobbyScene.remoteChanged(nil, 200, 77, 'k'), true, 'remote: never applied')
    T.equal(GFLobbyScene.remoteChanged(known, 201, 77, 'k'), true, 'remote: new ped')
    T.equal(GFLobbyScene.remoteChanged(known, 200, 78, 'k'), true, 'remote: new model')
    T.equal(GFLobbyScene.remoteChanged(known, 200, 77, 'l'), true, 'remote: new appearance')
end

-- ------------------------------------------------- Part 2: real client scripts
-- From here scene.lua must come from the manifest, not from the dofile above.
GFLobbyScene = nil

local MALE, FEMALE = 1001, 1002
local ME = 12

local vmt = {}
local function vector3(x, y, z) return setmetatable({ x = x, y = y, z = z }, vmt) end
vmt.__add = function(a, b) return vector3(a.x + b.x, a.y + b.y, a.z + b.z) end
vmt.__sub = function(a, b) return vector3(a.x - b.x, a.y - b.y, a.z - b.z) end
vmt.__mul = function(a, s) return vector3(a.x * s, a.y * s, a.z * s) end
vmt.__len = function(a) return math.sqrt(a.x ^ 2 + a.y ^ 2 + a.z ^ 2) end
vmt.__eq = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end

-- What redoing the local scene does to a ped.
local SCENE_NATIVES = {
    'SetEntityCoordsNoOffset', 'ClearPedTasksImmediately', 'SetEntityHeading', 'SetEntityVisible',
    'SetEntityCollision', 'FreezeEntityPosition', 'SetEntityInvincible', 'SetPlayerModel',
}
-- What redoing the camera does.
local CAMERA_NATIVES = { 'CreateCam', 'SetCamCoord', 'PointCamAtCoord', 'SetCamFov' }

-- A fake game: `world.peds` holds each ped, `world.count[name]` the native calls.
local function newGame(initial)
    local world = {
        peds = {}, count = {}, me = 100, players = {}, loaded = { [MALE] = true, [FEMALE] = true },
        cams = {}, nextCam = 1, nextPed = 500, applied = {}, printed = {}, commands = {}, applyOk = true,
        mode = 'lobby',
        -- Rain as the game holds it: the level of the current weather, and the
        -- script override of SET_RAIN (-1.0 means "follow the weather").
        weatherRain = 0.7, rainOverride = -1.0,
        -- Weather and hour of the game, and what a script forces over them.
        weather = 'THUNDER', hour = 23, hourOverride = 12,
    }
    -- Weather and hour that light the characters.
    function world:light()
        return (self.weatherOverride or self.weather) .. ' ' .. (self.hourOverride or self.hour)
    end
    -- Rain the player sees and hears.
    function world:rain()
        if self.rainOverride == -1.0 then return self.weatherRain end
        return self.rainOverride
    end
    local function ped(handle, model)
        world.peds[handle] = {
            model = model or MALE, x = -75.0, y = -818.0, z = 326.0, heading = 90.0,
            visible = 1, frozen = false, dead = false,
        }
        return handle
    end
    world.ped = ped
    ped(world.me)
    for key, value in pairs(initial or {}) do world.peds[world.me][key] = value end

    local function bool(value) return value and 1 or false end
    local function calls(name, fn)
        return function(...)
            world.count[name] = (world.count[name] or 0) + 1
            if fn then return fn(...) end
        end
    end
    -- Natives never raise on an unknown ped; they do nothing.
    local function on(handle) return world.peds[handle] or {} end

    local globals = {
        vector3 = vector3,
        joaat = function(name) return name == 'mp_f_freemode_01' and FEMALE or MALE end,
        print = function(text) world.printed[#world.printed + 1] = tostring(text) end,
        Wait = function(ms)
            if world.waits then return world.waits(ms) end
            world.sb.now = world.sb.now + (ms == 0 and 16 or ms)
        end,
        RegisterCommand = function(name, fn) world.commands[name] = fn end,
        LocalPlayer = { state = setmetatable({}, { __index = function(_, key)
            return key == 'gf_mode' and world.mode or nil
        end }) },
        json = { decode = function() return {} end },

        PlayerPedId = function() return world.me end,
        PlayerId = function() return 0 end,
        -- A server id is not a client player index; GetPlayerPed(-1) is the local ped.
        GetPlayerFromServerId = function(id)
            -- Modèle de la native : un identifiant qui n'est pas un nombre est une erreur.
            if type(id) ~= 'number' then
                error(('bad argument #1 to GetPlayerFromServerId (number expected, got %s)'):format(type(id)), 2)
            end
            return world.players[id] and id + 1000 or -1
        end,
        GetPlayerPed = function(player) return player == -1 and world.me or world.players[player - 1000] or 0 end,
        DoesEntityExist = function(handle) return bool(world.peds[handle]) end,
        IsEntityDead = function(handle) return bool(on(handle).dead) end,
        IsPedAPlayer = function() return 1 end,
        GetEntityModel = function(handle) return on(handle).model or 0 end,
        GetEntityCoords = function(handle)
            local p = on(handle)
            return vector3(p.x or 0.0, p.y or 0.0, p.z or 0.0)
        end,
        GetEntityHeading = function(handle) return on(handle).heading or 0.0 end,
        IsEntityVisible = function(handle) return bool(on(handle).visible) end,
        IsEntityPositionFrozen = function(handle)
            return bool(assert(world.peds[handle], 'ped that does not exist').frozen)
        end,
        HasModelLoaded = function(model) return bool(world.loaded[model]) end,

        SetEntityCoordsNoOffset = calls('SetEntityCoordsNoOffset', function(handle, x, y, z)
            local p = on(handle)
            p.x, p.y, p.z = x, y, z
        end),
        ClearPedTasksImmediately = calls('ClearPedTasksImmediately'),
        SetEntityHeading = calls('SetEntityHeading', function(handle, heading)
            on(handle).heading = heading % 360.0
        end),
        SetEntityVisible = calls('SetEntityVisible', function(handle, value) on(handle).visible = value end),
        SetEntityCollision = calls('SetEntityCollision'),
        FreezeEntityPosition = calls('FreezeEntityPosition', function(handle, value) on(handle).frozen = value end),
        SetEntityInvincible = calls('SetEntityInvincible'),
        SetPlayerModel = calls('SetPlayerModel', function(_, model)
            world.peds[world.me] = nil
            world.nextPed = world.nextPed + 1
            world.me = ped(world.nextPed, model)
        end),
        FindFirstPed = calls('FindFirstPed', function()
            local list = {}
            for handle in pairs(world.peds) do list[#list + 1] = handle end
            world.search = { list = list, at = 1 }
            return 1, list[1]
        end),
        FindNextPed = function()
            world.search.at = world.search.at + 1
            local handle = world.search.list[world.search.at]
            return bool(handle), handle or 0
        end,

        CreateCam = calls('CreateCam', function()
            world.nextCam = world.nextCam + 1
            world.cams[world.nextCam] = true
            return world.nextCam
        end),
        DoesCamExist = function(cam) return bool(world.cams[assert(cam, 'no camera')]) end,
        DestroyCam = function(cam) world.cams[cam] = nil end,
        SetCamCoord = calls('SetCamCoord', function(_, x, y, z) world.camPos = { x = x, y = y, z = z } end),
        PointCamAtCoord = calls('PointCamAtCoord', function(_, x) world.camLookX = x end),
        SetCamFov = calls('SetCamFov', function(_, fov) world.fov = fov end),
        SetRainLevel = function(level) world.rainOverride = level end,
        SetOverrideWeather = function(name) world.weatherOverride = name end,
        ClearOverrideWeather = function() world.weatherOverride = nil end,
        DrawLightWithRange = calls('DrawLightWithRange'),
        NetworkOverrideClockTime = function(hour) world.hourOverride = hour end,
        NetworkClearClockTimeOverride = function() world.hourOverride = nil end,
        NetworkIsClockTimeOverridden = function() return bool(world.hourOverride) end,
        CreateRuntimeTxd = function() return 1 end,
        CreateRuntimeTextureFromImage = function() return 1 end,
        GetFrameTime = calls('GetFrameTime', function() return 10.0 end), -- enough for the camera to arrive
        DoScreenFadeIn = calls('DoScreenFadeIn'),
        GetNumHeadOverlayValues = function() return 0 end,
        GetNumberOfPedDrawableVariations = function() return 0 end,
        GetNumberOfPedPropDrawableVariations = function() return 0 end,
    }
    for _, name in ipairs({
        'EndFindPed', 'RequestModel', 'SetPedDefaultComponentVariation', 'SetModelAsNoLongerNeeded',
        'SetCamActive', 'RenderScriptCams', 'ShutdownLoadingScreen',
        'ShutdownLoadingScreenNui', 'NetworkSetInSpectatorMode', 'SetNuiFocusKeepInput', 'DisplayHud',
        'DisplayRadar', 'SetPlayerControl',
    }) do globals[name] = function() end end

    local sb = F.sandbox({ resource = 'gf_lobby', globals = globals })
    world.sb = sb
    sb.env.exports.gf_ui = {
        GetLayers = function() return { count = world.layers or 0 } end,
    }
    sb.now = 1000 -- 0 means "the page was never seen" for the watchdog

    -- The scripts and their order come from the manifest, as in the game.
    local scripts = {}
    local manifest = setmetatable({}, { __index = function(_, name)
        return function(value)
            if name == 'shared_script' then
                scripts[#scripts + 1] = value
            elseif name == 'client_scripts' then
                for _, script in ipairs(value) do scripts[#scripts + 1] = script end
            end
        end
    end })
    assert(loadfile(F.root() .. '/' .. DIR .. 'fxmanifest.lua', 't', manifest))()
    for _, script in ipairs(scripts) do
        sb:load(DIR .. script)
        -- The guard loop is the only thread of maintien.lua.
        if script == 'maintien.lua' then world.guard = #sb.threads end
    end

    sb.env.GFLobbyAppearance.apply = function(handle, character)
        world.applied[#world.applied + 1] = { ped = handle, seed = character.seed }
        return world.applyOk
    end

    -- Number of scene natives called, then everything is reset to zero.
    function world:take()
        local total = 0
        for _, name in ipairs(SCENE_NATIVES) do total = total + (self.count[name] or 0) end
        local result = {
            scene = total, count = self.count, applied = self.applied, printed = self.printed,
        }
        self.count, self.applied, self.printed = {}, {}, {}
        return result
    end
    -- Sends a state and returns what it did.
    function world:receive(state)
        self:take()
        self.sb:emit('gf_lobby:state', state)
        return self:take()
    end
    return world
end

-- A fresh state each time, as decoded from the network.
local function newState(options)
    options = options or {}
    local gender = options.gender or 'male'
    local members = {}
    local count = options.count or 1
    local slot = options.slot or 1
    local other = 0
    for i = 1, count do
        if i == slot then
            members[i] = { id = ME, route = ME, slot = i, isSelf = true, character = { gender = gender, seed = options.seed or 5, skin = 0 } }
        else
            other = other + 1
            members[i] = { id = 90000 + other, route = 20 + other, slot = i, isSelf = false,
                character = { gender = 'male', seed = options.otherSeed or 9, skin = 0 } }
        end
    end
    local me = { id = ME, inLobby = true, character = { gender = gender, seed = options.seed or 5, skin = 0 } }
    if options.creator then me.character = nil end
    return { me = me, online = options.online, party = { id = options.party or 4, members = members } }
end

local function appliedTo(result, handle)
    local total = 0
    for _, entry in ipairs(result.applied) do
        if entry.ped == handle then total = total + 1 end
    end
    return total
end

-- Distance of the camera once it has finished moving (thread 2 of client.lua).
local function cameraDistance(world)
    world.waits = function() error(F.STOP, 0) end
    world.sb:runThread(2)
    world.waits = nil
    return world.camPos.y
end

-- The ped is where the scene wants it.
local function checkPlaced(world, x, message)
    local p = world.peds[world.me]
    T.equal(p.x, x, message .. ': x')
    T.equal(p.y, 0.0, message .. ': y')
    T.equal(p.z, 1000.0, message .. ': z')
    T.equal(p.heading, 0.0, message .. ': heading')
    T.check(p.visible, message .. ': visible')
    T.check(p.frozen, message .. ': frozen')
end

-- A game whose lobby is already presented with `options`.
local function inLobby(options)
    local world = newGame()
    world:receive(newState(options))
    return world
end

do
    local monde, jeu = newGame(), newState({ count = 2 })
    local affiche
    monde.sb.env.SendNUIMessage = function(message)
        if message.type == 'state' then affiche = message.data end
    end
    monde:receive(jeu)
    T.check(affiche and affiche.party and affiche.party.members, 'état de l’escouade reçu par la page')
    local coequipier = affiche and affiche.party.members[2]
    T.check(coequipier and coequipier.id == 90001 and coequipier.route == nil, 'seul l’UID public part à la page')
    T.equal(jeu.party.members[2].route, 21, 'la scène garde l’adresse de transport')
end

-- The next identical state must redo the scene once, then leave it alone.
local function checkRedone(world, options, x, message)
    local result = world:receive(newState(options))
    T.equal(result.count.ClearPedTasksImmediately, 1, message .. ': placed again')
    T.check((result.count.SetEntityInvincible or 0) >= 1, message .. ': invincible again')
    checkPlaced(world, x, message)
    T.equal(world:receive(newState(options)).scene, 0, message .. ': then left alone')
end

do
    local message = 'first state'
    local world = newGame()
    local result = world:receive(newState())
    T.equal(result.count.ClearPedTasksImmediately, 1, message .. ': ped placed once')
    T.equal(appliedTo(result, world.me), 1, message .. ': appearance applied once')
    checkPlaced(world, 0.0, message)
    T.check(world.camPos, message .. ': camera set')
end

do
    local message = 'identical state (only the online count changed)'
    local world = inLobby()
    local nuiBefore = #world.sb.nuiMessages
    local result = world:receive(newState({ online = 42 }))
    for _, name in ipairs(SCENE_NATIVES) do
        T.equal(result.count[name] or 0, 0, message .. ': ' .. name)
    end
    T.equal(#result.applied, 0, message .. ': appearance not applied again')
    T.equal(result.count.FindFirstPed or 0, 0, message .. ': no walk through every ped')
    T.equal(result.count.DoScreenFadeIn, 1, message .. ': a black screen is still cleared')
    T.equal(#world.sb.nuiMessages, nuiBefore + 1, message .. ': the page still gets the state')
    T.equal(world.sb.nuiMessages[#world.sb.nuiMessages].data.online, 42, message .. ': with the new data')
    for _, name in ipairs(CAMERA_NATIVES) do
        T.equal(result.count[name] or 0, 0, message .. ': camera ' .. name)
    end
    T.equal(#result.printed, 0, message .. ': nothing printed: ' .. table.concat(result.printed, ' | '))
end

do
    local message = 'debug lines are also gone when the scene is redone'
    local world = newGame()
    for _, line in ipairs(world:receive(newState()).printed) do
        T.check(not line:find('presentLobby', 1, true) and not line:find('applyState', 1, true),
            message .. ': ' .. line)
    end
end

-- Slot or squad changes.
do
    local world = inLobby()
    T.equal(cameraDistance(world), 4.4, 'alone: camera')
    checkRedone(world, { slot = 2, count = 2 }, 1.45 / 2, 'slot and count change')
    T.equal(cameraDistance(world), 4.4 + 0.95, 'squad of 2: camera moved back')
    checkRedone(world, { slot = 1, count = 2 }, -1.45 / 2, 'slot change')
    checkRedone(world, { slot = 1, count = 1 }, 0.0, 'back alone')
    checkRedone(world, { slot = 2, count = 3 }, 0.0, 'squad of 3, middle slot: same spot, still redone')
    checkRedone(world, { slot = 2, count = 3, party = 9 }, 0.0, 'other squad, same slot and count')
end

-- Appearance and model.
do
    local message = 'own appearance change'
    local world = inLobby()
    local result = world:receive(newState({ seed = 6 }))
    T.equal(appliedTo(result, world.me), 1, message .. ': applied')
    T.equal(result.count.ClearPedTasksImmediately, 1, message .. ': placed again')
    T.equal(world:receive(newState({ seed = 6 })).scene, 0, message .. ': then left alone')
end

do
    local message = 'appearance that fails is retried'
    local world = newGame()
    world.applyOk = false
    world:receive(newState())
    T.equal(appliedTo(world:receive(newState()), world.me), 1, message .. ': second try')
    world.applyOk = true
    T.equal(appliedTo(world:receive(newState()), world.me), 1, message .. ': third try')
    T.equal(#world:receive(newState()).applied, 0, message .. ': then left alone')
end

do
    local message = 'female character'
    local world = inLobby({ gender = 'female' })
    T.equal(world.peds[world.me].model, FEMALE, message .. ': model')
    T.equal(world:receive(newState({ gender = 'female' })).scene, 0, message .. ': left alone')
    -- gf_core puts the male model back during a spawn.
    world.peds[world.me].model = MALE
    local result = world:receive(newState({ gender = 'female' }))
    T.equal(result.count.SetPlayerModel, 1, message .. ': wrong model is fixed')
    T.equal(world.peds[world.me].model, FEMALE, message .. ': model after the fix')
    T.equal(appliedTo(result, world.me), 1, message .. ': appearance on the new ped')
    checkPlaced(world, 0.0, message .. ' after the fix')
    T.equal(world:receive(newState({ gender = 'female' })).scene, 0, message .. ': then left alone')
end

-- Slot alone, then count alone: with no spacing the spot stays the same.
do
    local world = inLobby({ slot = 1, count = 2 })
    world.sb.env.Config.Stage.spacing = 0
    world:receive(newState({ slot = 1, count = 2 }))
    checkRedone(world, { slot = 2, count = 2 }, 0.0, 'slot alone')
    checkRedone(world, { slot = 2, count = 3 }, 0.0, 'count alone')
end

-- A stage turned by 90 degrees: the line of players follows the y axis.
do
    local message = 'turned stage'
    local world = newGame()
    world.sb.env.Config.Stage.heading = 90.0
    world:receive(newState({ slot = 2, count = 2 }))
    local p = world.peds[world.me]
    T.check(math.abs(p.x) < 1e-9, message .. ': x')
    T.check(math.abs(p.y - 1.45 / 2) < 1e-9, message .. ': y')
    T.equal(p.heading, 90.0, message .. ': heading')
    T.equal(world:receive(newState({ slot = 2, count = 2 })).scene, 0, message .. ': left alone')
end

-- The own entry is missing from the members: slot 1, kept by the gf_core spawn.
do
    local message = 'own entry missing'
    local function state()
        local result = newState()
        result.party.members = {}
        return result
    end
    local world = newGame()
    world:receive(state())
    checkPlaced(world, 0.0, message)
    T.equal(world:receive(state()).scene, 0, message .. ': left alone')
    world.peds[world.me].frozen = false
    world.sb:emit('gf_core:spawned', {})
    T.check(world.peds[world.me].frozen, message .. ': frozen again in the spawn frame')
end

-- No ped at all: nothing is read from it, the camera and the page keep working.
do
    local message = 'own ped missing'
    local world = inLobby()
    world.peds[world.me] = nil
    local nuiBefore = #world.sb.nuiMessages
    local result = world:receive(newState())
    for _, line in ipairs(result.printed) do
        T.check(not line:find('presentLobby', 1, true), message .. ': error: ' .. line)
    end
    T.equal(result.count.DoScreenFadeIn, 1, message .. ': scene shown')
    T.equal(#world.sb.nuiMessages, nuiBefore + 1, message .. ': page updated')
    checkPlaced(world, 0.0, message .. ' (new ped)')
end

-- The ped itself is not as the scene needs it.
for _, case in ipairs({
    { 'hidden by gf_core', { visible = false } },
    { 'unfrozen', { frozen = false } },
    { 'fallen', { z = 999.8 } },
    { 'moved', { x = 3.0 } },
    { 'turned', { heading = 35.0 } },
    { 'hidden on the Maze Bank roof', { x = -67.0, y = -818.6, z = 327.2, visible = false, frozen = true } },
}) do
    local world = inLobby()
    for key, value in pairs(case[2]) do world.peds[world.me][key] = value end
    world.sb.env.GFLobbyAppearance.apply = function()
        T.check(false, 'ped ' .. case[1] .. ': same appearance applied again')
    end
    checkRedone(world, nil, 0.0, 'ped ' .. case[1])
end

do
    local message = 'new ped handle'
    local world = inLobby()
    local old = world.peds[world.me]
    world.me = world.ped(world.me + 1)
    for key, value in pairs(old) do world.peds[world.me][key] = value end
    checkRedone(world, nil, 0.0, message)
end

-- gf_core spawn: placed in the same frame, then everything again 200 ms later.
do
    local message = 'gf_core spawn'
    local world = inLobby()
    local p = world.peds[world.me]
    p.x, p.y, p.z, p.heading, p.frozen = -75.0, -818.0, 326.0, 12.0, false
    world:take()
    world.sb:emit('gf_core:spawned', {})
    T.equal(world:take().count.ClearPedTasksImmediately, 1, message .. ': placed in the same frame')
    checkPlaced(world, 0.0, message .. ' (same frame)')
    world.sb:advance(200)
    T.equal(world:take().count.ClearPedTasksImmediately, 1, message .. ': state applied again after 200 ms')
    T.equal(world:receive(newState()).scene, 0, message .. ': then left alone')
end

-- Back from a match: redone even if the ped looks right.
do
    local message = 'back from a match'
    local world = inLobby()
    world.mode = 'redzone'
    world.sb:emit('gf_core:modeChanged', 'redzone')
    world.mode = 'lobby'
    world.sb:emit('gf_core:modeChanged', 'lobby')
    checkRedone(world, nil, 0.0, message)
end

do
    local message = 'resource restart with the ped already in place'
    local world = newGame({ x = 0.0, y = 0.0, z = 1000.0, heading = 0.0, frozen = true })
    checkRedone(world, nil, 0.0, message)
end

-- The watchdog released the interface, then the player reopened it.
do
    local message = 'interface suspended then reopened'
    local world = inLobby()
    world.sb:advance(16000)
    local waits = 0
    world.waits = function()
        waits = waits + 1
        if waits > 1 then error(F.STOP, 0) end
    end
    for i = 1, #world.sb.threads do
        waits = 0
        pcall(function() world.sb:runThread(i) end)
    end
    world.waits = nil
    T.equal(next(world.cams), nil, message .. ': camera destroyed by the watchdog')
    world:take()
    world.commands.lobbyui()
    T.equal(world:take().count.ClearPedTasksImmediately, 1, message .. ': placed again')
    T.check(next(world.cams), message .. ': camera back')
end

-- A placement refused because another mode is starting is not remembered.
do
    local message = 'placement refused during a mode change'
    local world = inLobby()
    world.mode = 'redzone'
    local p = world.peds[world.me]
    p.frozen = false
    world.commands.lobbyui() -- allowed: the local state still says lobby
    T.check(not p.frozen, message .. ': the ped of the other mode is not touched')
    p.frozen = true
    world.mode = 'lobby'
    checkRedone(world, nil, 0.0, message)
end

-- Character editor and creator.
do
    local world = inLobby()
    local sb = world.sb
    sb:nuiCall('editCharacter', {})
    sb:nuiCall('cancelEdit', {})
    local ped = world.me
    world:take()
    local reponse = sb:nuiCall('previewCharacter', { gender = 'female', seed = 59, skin = 1 })
    local bilan = world:take()
    T.check(reponse and reponse.ok, 'le callback tardif répond à la page')
    T.equal(world.me, ped, 'aucun changement de modèle après annulation')
    T.equal(#bilan.applied, 0, 'aucune tenue appliquée après annulation')
    T.equal(bilan.scene, 0, 'aucune modification de scène après annulation')
    T.equal(world:receive(newState()).scene, 0, 'le dernier état du lobby reste valable')
    sb:emit('gf_lobby:close', {})
    sb:nuiCall('previewCharacter', { gender = 'female', seed = 60, skin = 1 })
    world:receive(newState({ creator = true }))
    T.equal(world.peds[world.me].model, MALE, 'un aperçu hors lobby ne contamine pas une prochaine création')
end

for _, creation in ipairs({ true, false }) do
    local world = newGame({ model = 7 })
    local erreurs = 0
    world.sb.env.AddEventHandler('gf_ui:notify', function(data)
        if data.text == 'Modèle de personnage indisponible.' then erreurs = erreurs + 1 end
    end)
    world.loaded[MALE] = nil
    local debut = world.sb.now
    world:receive(newState({ creator = creation }))
    T.equal(erreurs, 1, 'modèle absent signalé une fois')
    T.check(world.sb.now - debut >= 5000 and world.sb.now - debut < 5016, 'délai de chargement inchangé')
    world.loaded[MALE] = true
    world:receive(newState({ creator = creation }))
    T.equal(erreurs, 1, 'aucune alerte quand le modèle est revenu')
    T.equal(world.peds[world.me].model, MALE, 'modèle rétabli à l’état suivant')
end

do
    local world = inLobby()
    local sb = world.sb
    sb:nuiCall('editCharacter', {})
    local message = sb.nuiMessages[#sb.nuiMessages]
    T.equal(message.type, 'creator', 'formulaire ouvert en édition')
    T.equal(message.data.mode, 'edit', 'mode de l’éditeur')
    T.equal(message.data.character.name, '', 'nom de repli')
    T.check(type(message.data.character.appearance) == 'table', 'aperçu normalisé à l’ouverture')
end

do
    local world = newGame({ model = 7 })
    local demandes = 0
    world.loaded[MALE] = nil
    world.sb.env.RequestModel = function() demandes = demandes + 1 end
    world.waits = function()
        world.waits = nil
        world.loaded[MALE] = true
        world.sb:emit('gf_lobby:state', newState({ creator = true, online = 8 }))
    end
    world:receive(newState({ creator = true }))
    T.equal(demandes, 1, 'un seul chargement malgré un état pendant le téléchargement')
end

for _, creation in ipairs({ true, false }) do
    local world = inLobby({ creator = creation })
    local sb = world.sb
    if not creation then sb:nuiCall('editCharacter', {}) end
    sb.nuiMessages = {}
    world.loaded[FEMALE] = nil
    world.waits = function()
        world.waits = nil
        world.loaded[FEMALE] = true
        sb:nuiCall('ready', {})
        sb:advance(250)
    end
    sb:nuiCall('previewCharacter', { gender = 'female', seed = 49, skin = 1 })
    local nombre, dernier = 0, {}
    for _, m in ipairs(sb.nuiMessages) do
        if m.type == 'creator' then nombre, dernier = nombre + 1, m.data.character end
    end
    T.equal(nombre, 1, 'formulaire restauré malgré un aperçu en vol au rechargement')
    T.equal(dernier.seed, 49, 'dernière tenue encore présente au rechargement')
    T.equal(dernier.gender, 'female', 'dernier modèle conservé au rechargement')
end

-- Rechargement de la page : le modèle peut rendre la main avant ou après
-- SetPlayerModel. Un autre événement peut alors avoir remplacé toute la scène.
local function reloadCreator(beforeChange, during)
    local world = inLobby({ creator = true })
    local sb = world.sb
    sb.nuiMessages = {}
    sb:nuiCall('ready', {})
    world:take()
    world.peds[world.me].model = FEMALE
    if beforeChange then world.loaded[MALE] = nil end
    local attente = false
    world.waits = function()
        world.waits = nil
        attente = true
        world.loaded[MALE] = true
        during(world, sb)
    end
    sb:advance(250)
    T.check(attente, 'le modèle est bien en chargement')
    local messages = { creator = 0, state = 0 }
    for _, m in ipairs(sb.nuiMessages) do
        if messages[m.type] then messages[m.type] = messages[m.type] + 1 end
        if m.type == 'state' then messages.online = m.data.online end
    end
    return world, messages
end

for _, avant in ipairs({ true, false }) do
    for _, creation in ipairs({ true, false }) do
        local ecran = inLobby({ creator = creation })
        local sb = ecran.sb
        if not creation then sb:nuiCall('editCharacter', {}) end
        ecran:take()
        if avant then ecran.loaded[FEMALE] = nil end
        ecran.waits = function()
            ecran.waits = nil
            ecran.loaded[FEMALE] = true
            sb:nuiCall('previewCharacter', { gender = 'male', seed = 67, skin = 1 })
        end
        sb:nuiCall('previewCharacter', { gender = 'female', seed = 66, skin = 2 })
        local apercu = ecran:take()
        T.equal(#apercu.applied, 1, 'seul le dernier aperçu est appliqué')
        T.equal(apercu.applied[1].seed, 67, 'tenue du dernier clic')
        T.equal(ecran.peds[ecran.me].model, MALE, 'modèle du dernier clic')
        T.equal(#ecran:receive(newState({ creator = creation })).applied, 0, 'le cache reflète le dernier clic')
    end
    local world, messages = reloadCreator(avant, function(_, sb) sb:emit('gf_lobby:close', {}) end)
    T.equal(next(world.cams), nil, 'aucune caméra réactivée après fermeture')
    T.equal(world:rain(), 0.7, 'météo rendue après fermeture')
    T.equal(messages.creator, 0, 'aucun formulaire après fermeture')
    T.equal(messages.state, 0, 'aucun état envoyé après fermeture')
    local compte = world:take().count
    T.equal(compte.SetPlayerModel or 0, avant and 0 or 1, 'ne pas changer le modèle après fermeture')
    T.equal(compte.SetEntityCoordsNoOffset or 0, 0, 'aucune remise en place après fermeture')

    world, messages = reloadCreator(avant, function(_, sb)
        sb:emit('gf_lobby:state', newState({ creator = true, online = 17 }))
    end)
    T.equal(messages.creator, 1, 'un seul formulaire malgré un nouvel état pendant ready')
    T.equal(messages.online, 17, 'dernier état transmis')
    T.equal(#world.applied, 1, 'un seul aperçu malgré un nouvel état pendant ready')

    world, messages = reloadCreator(avant, function(_, sb)
        sb:emit('gf_lobby:state', newState({ gender = 'female', online = 18 }))
    end)
    T.equal(messages.creator, 0, 'la validation du personnage annule l’ancien chargement')
    T.equal(messages.online, 18, 'état du personnage validé')
    T.equal(world.peds[world.me].model, FEMALE, 'modèle du personnage validé')
    T.equal(cameraDistance(world), 4.4, 'caméra du lobby après validation')

    world, messages = reloadCreator(avant, function(_, sb)
        sb:emit('gf_core:modeChanged', 'redzone')
        sb:emit('gf_core:modeChanged', 'lobby')
        sb:emit('gf_lobby:state', newState({ creator = true, online = 19 }))
    end)
    T.equal(messages.creator, 1, 'le retour rapide réouvre une seule fois le créateur')
    T.equal(messages.online, 19, 'seul le nouvel état reste affiché')
    T.equal(#world.applied, 1, 'le retour annule le placement précédent')
    T.equal(cameraDistance(world), 4.2, 'nouvelle caméra active au retour')
end

do
    local world = newGame()
    local env = world.sb.env
    local apparence = env.GFLobbyAppearance
    T.equal(apparence.key(nil), 'none', 'absence de personnage')
    local character = { gender = 'male', seed = 12, skin = 1 }
    T.check(type(apparence.preview(character).appearance) == 'table', 'normalisation du premier aperçu')
    T.equal(apparence.preview(character).name, '', 'nom de repli lors de la première création')
    character.name = 'Nom'
    T.equal(apparence.preview(character).name, 'Nom', 'nom conservé en édition')
    local cle = apparence.key(character)
    character.appearance = { tattoos = { { collection = 'a', overlay = 'b' } } }
    T.check(cle ~= apparence.key(character), 'le cache distingue les tatouages')
    env.GFLobbyAppearanceSchema.key = nil
    T.equal(apparence.key(character), 'male:12:1', 'apparence simple sans module de signature')
    env.GFLobbyAppearanceSchema.normalize = nil
    T.equal(apparence.preview(character).appearance, character.appearance, 'aperçu sans module de normalisation')
    local ped = world.me
    local existe = env.DoesEntityExist
    env.DoesEntityExist = function(id)
        assert(id and id ~= 0, 'éviter une requête pour un ped absent')
        return existe(id)
    end
    world.me = nil
    T.equal(apparence.catalog('male'), nil, 'ped inconnu')
    world.me = 0
    T.equal(apparence.catalog('male'), nil, 'aucun catalogue pour un ped absent')
    world.me = 9999
    T.equal(apparence.catalog('male'), nil, 'aucun catalogue pour un ped inconnu')
    world.me = ped
    local appels = 0
    env.GetNumberOfPedDrawableVariations = function(_, id)
        appels = appels + 1
        if id == 3 then return 2 end
    end
    env.GetNumberOfPedTextureVariations = function(_, _, i) if i == 0 then return 4 end end
    env.GetNumberOfPedPropDrawableVariations = function(_, id) if id == 1 then return 2 end end
    env.GetNumberOfPedPropTextureVariations = function(_, _, i) if i == 1 then return 7 end end
    env.GetNumHeadOverlayValues = function(i) if i == 5 then return 9 end end
    local catalogue = apparence.catalog('male')
    T.equal(catalogue.components['3'].count, 2, 'vêtements du modèle')
    T.equal(catalogue.components['3'].textures[1], 4, 'textures du vêtement')
    T.equal(catalogue.components['3'].textures[2], 0, 'texture absente')
    T.equal(catalogue.props['1'].count, 2, 'accessoires du modèle')
    T.equal(catalogue.props['1'].textures[1], 0, 'texture d’accessoire absente')
    T.equal(catalogue.props['1'].textures[2], 7, 'textures de l’accessoire')
    T.equal(catalogue.overlays['5'], 9, 'détails du modèle')
    T.equal(apparence.catalog('male'), catalogue, 'catalogue réutilisé')
    T.equal(appels, 11, 'une seule lecture des onze composants')
    T.check(apparence.catalog('female') ~= catalogue, 'catalogue spécifique au modèle')
    T.equal(appels, 22, 'lecture pour le second modèle')
end

do
    local world = newGame({ model = 7 })
    world.waits = function()
        world.waits = nil
        world.sb:emit('gf_lobby:state', newState({ creator = true, online = 8 }))
    end
    local result = world:receive(newState({ creator = true }))
    T.equal(#result.applied, 1, 'un état pendant le changement de modèle ne double pas la création')
    local messages = 0
    for _, m in ipairs(world.sb.nuiMessages) do
        if m.type == 'creator' then messages = messages + 1 end
    end
    T.equal(messages, 1, 'une seule initialisation du formulaire pendant un chargement')
end

do
    local world = inLobby({ creator = true })
    local sb = world.sb
    local function messages(kind)
        local n, last = 0
        for _, m in ipairs(sb.nuiMessages) do
            if m.type == kind then n, last = n + 1, m.data end
        end
        return n, last
    end
    T.equal(messages('creator'), 1, 'créateur ouvert à la première connexion')
    T.equal(messages('creatorCatalog'), 1, 'catalogue envoyé une fois')
    sb:nuiCall('previewCharacter', { gender = 'female', seed = 49, skin = 1 })
    sb:nuiCall('previewAngle', { angle = -35 })
    local applications, placements = 0, 0
    for i = 1, 30 do
        local result = world:receive(newState({ creator = true, online = i }))
        applications = applications + #result.applied
        placements = placements + (result.count.ClearPedTasksImmediately or 0)
    end
    T.equal(applications, 0, '30 états sans réappliquer la tenue du créateur')
    T.equal(placements, 0, '30 états sans replacer le personnage')
    T.equal(messages('state'), 31, 'les états continuent à être transmis')
    T.equal(messages('creator'), 1, 'ne pas écraser le formulaire en cours')
    T.equal(messages('creatorCatalog'), 2, 'seul le changement de modèle redonne le catalogue')
    T.equal(world.peds[world.me].heading, 325, 'rotation préservée')

    -- Un autre script déplace le ped. Réparer la scène sans réinitialiser la saisie.
    world.peds[world.me].x = 5.0
    world:receive(newState({ creator = true }))
    T.equal(world.peds[world.me].x, 0.0, 'position restaurée')
    T.equal(world.peds[world.me].heading, 325, 'rotation restaurée')
    T.equal(messages('creator'), 1, 'formulaire intact après réparation')
    world.cams = {}
    world.commands.lobbyui()
    T.check(next(world.cams), 'caméra du créateur restaurée')
    T.equal(messages('creator'), 1, 'lobbyui ne remplace pas le formulaire')
    sb:emit('gf_core:spawned', {})
    sb:advance(200)
    T.equal(world.peds[world.me].heading, 325, 'rotation après apparition')
    T.equal(messages('creator'), 1, 'apparition sans nouvelle saisie')

    -- La page a été rechargée. Le dernier aperçu doit arriver sur cette nouvelle page.
    sb:nuiCall('ready', {})
    sb:advance(250)
    local count, data = messages('creator')
    T.equal(count, 2, 'nouvelle page initialisée')
    T.equal(data.character.seed, 49, 'aperçu conservé après rechargement')
    T.equal(data.character.gender, 'female', 'genre conservé après rechargement')
    T.equal(messages('creatorCatalog'), 3, 'catalogue réenvoyé à la nouvelle page')
    world:receive(newState())
    T.equal(cameraDistance(world), 4.4, 'caméra du lobby restaurée')
    world:receive(newState({ creator = true }))
    T.equal(messages('creator'), 3, 'créateur réinitialisé après suppression du personnage')
end

do
    local world = newGame()
    world.sb:nuiCall('ready', {})
    world:receive(newState({ creator = true }))
    world.sb:advance(250)
    local ouvertures = 0
    for _, m in ipairs(world.sb.nuiMessages) do
        if m.type == 'creator' then ouvertures = ouvertures + 1 end
    end
    T.equal(ouvertures, 1, 'état reçu pendant le démarrage de la page, une seule ouverture')
    world.sb:emit('gf_lobby:close', {})
    local result = world:receive(newState({ creator = true }))
    T.equal(result.count.ClearPedTasksImmediately, 1, 'le créateur revient après fermeture')
    T.equal(#result.printed, 0, 'réouverture sans erreur')
    local affichages = 0
    for _, m in ipairs(world.sb.nuiMessages) do
        if m.type == 'creator' then affichages = affichages + 1 end
    end
    T.equal(affichages, 2, 'nouvel affichage du formulaire après fermeture')
    world.sb:nuiCall('ready', {})
    world:take()
    world.sb:advance(250)
    T.equal(#world:take().printed, 0, 'réinitialisation sans erreur')
end

do
    local world = newGame()
    world.applyOk = false
    world:receive(newState({ creator = true }))
    world.applyOk = true
    T.equal(#world:receive(newState({ creator = true })).applied, 1, 'nouvel essai de tenue du créateur')
    T.equal(#world:receive(newState({ creator = true })).applied, 0, 'plus de tentative après réussite')
end

do
    local message = 'editor cancelled after a rotation'
    local world = inLobby()
    world.sb:nuiCall('editCharacter', {})
    world.sb:nuiCall('previewAngle', { angle = 90 })
    T.equal(world.peds[world.me].heading, 90.0, message .. ': ped turned')
    world:take()
    world.sb:nuiCall('cancelEdit', {})
    T.equal(world:take().count.ClearPedTasksImmediately, 1, message .. ': placed again')
    checkPlaced(world, 0.0, message)
    T.equal(world:receive(newState()).scene, 0, message .. ': then left alone')
end

do
    local message = 'editor saved, squad of 2'
    local world = inLobby({ slot = 2, count = 2 })
    world.sb:nuiCall('editCharacter', {})
    T.equal(world.peds[world.me].x, 0.0, message .. ': alone in the middle while editing')
    world:take()
    world.sb:emit('gf_lobby:appearanceResult', { ok = true })
    T.equal(world:take().count.ClearPedTasksImmediately, 1, message .. ': placed again')
    checkPlaced(world, 1.45 / 2, message)
end

do
    local message = 'first character created as previewed'
    local world = newGame()
    world:receive(newState({ creator = true }))
    world.sb:nuiCall('previewCharacter', { gender = 'male', seed = 5, skin = 0 })
    T.equal(cameraDistance(world), 4.2, message .. ': creator camera')
    checkRedone(world, nil, 0.0, message)
    T.equal(cameraDistance(world), 4.4, message .. ': lobby camera')
end

-- ---------------------------------------------- Ped let go by something else
-- The stage is in the void: only the freeze holds the ped. Whatever unfreezes
-- it (another page closing, an admin action, another resource) must not let it
-- fall until the next state.

-- One turn of every thread of the resource, as the game does on each frame.
local function oneFrame(world)
    local waits = 0
    world.waits = function()
        waits = waits + 1
        if waits > 1 then error(F.STOP, 0) end
    end
    local errors = {}
    for i = 1, #world.sb.threads do
        waits = 0
        local ok, err = pcall(function() world.sb:runThread(i) end)
        if not ok then errors[#errors + 1] = tostring(err) end
    end
    world.waits = nil
    return table.concat(errors, ' | ')
end

do
    local message = 'ped unfrozen by another resource'
    local world = inLobby()
    local p = world.peds[world.me]
    p.frozen, p.z = false, 999.9
    oneFrame(world)
    checkPlaced(world, 0.0, message .. ' (next frame)')
end

do
    local message = 'ped unfrozen in a squad of 2'
    local world = inLobby({ slot = 2, count = 2 })
    world.peds[world.me].frozen = false
    oneFrame(world)
    checkPlaced(world, 1.45 / 2, message .. ' (own slot)')
end

do
    local message = 'ped unfrozen in the editor after a rotation'
    local world = inLobby()
    world.sb:nuiCall('editCharacter', {})
    world.sb:nuiCall('previewAngle', { angle = 90 })
    world.peds[world.me].frozen = false
    oneFrame(world)
    local p = world.peds[world.me]
    T.check(p.frozen, message .. ': frozen')
    T.equal(p.z, 1000.0, message .. ': z')
    T.equal(p.heading, 90.0, message .. ': the rotation is kept')
end

do
    local message = 'frozen ped is left alone by the guard'
    local world = inLobby()
    world:take()
    oneFrame(world)
    T.equal(world:take().scene, 0, message)
end

do
    local message = 'own ped missing during a frame'
    local world = inLobby()
    world.peds[world.me] = nil
    -- Other threads miss natives in this fake game; only the ped matters here.
    T.check(not oneFrame(world):find('ped that does not exist', 1, true), message .. ': the ped is not read')
end

-- First placement while the model still loads, and the gf_core spawn ends in
-- the meantime (it unfreezes the ped): the slot is not known yet, the guard
-- must not put the ped on a guessed one.
do
    local message = 'guard while the first model loads'
    local world = newGame({ model = 7 })
    world.loaded[MALE] = nil
    local demandes, finies = {}, {}
    world.sb.env.RequestModel = function(model) demandes[#demandes + 1] = model end
    world.sb.env.SetModelAsNoLongerNeeded = function(model) finies[#finies + 1] = model end
    local placedWhileLoading = 0
    local function loading()
        world.sb.now = world.sb.now + 1000
        world.peds[world.me].frozen = false
        oneFrame(world)
        placedWhileLoading = placedWhileLoading + (world.count.ClearPedTasksImmediately or 0)
        world.waits = loading
    end
    world.waits = loading
    world.sb:emit('gf_lobby:state', newState({ slot = 2, count = 2 }))
    world.waits = nil
    T.equal(placedWhileLoading, 0, message .. ': not placed before the scene')
    T.equal(#demandes, 1, message .. ': one request')
    T.equal(#finies, 1, message .. ': release the timed out model')
    T.equal(finies[1], MALE, message .. ': release the requested model')
    checkPlaced(world, 1.45 / 2, message .. ' (once the scene is set)')
end

-- A page (car custom) may borrow the ped: hidden, frozen, on the Maze Bank
-- roof, then it pushes its layer.
do
    local message = 'ped borrowed by an open page'
    local world = inLobby()
    local p = world.peds[world.me]
    p.x, p.y, p.z, p.visible = -67.0, -818.6, 327.2, false
    world:take()
    local focusBefore = #world.sb.focusCalls
    world.sb:emit('gf_ui:layersChanged', 1, 'gf_vehicles')
    T.equal(world:take().scene, 0, message .. ': left alone when the page opens')
    T.equal(#world.sb.focusCalls, focusBefore, message .. ': the focus stays with the page')
    oneFrame(world)
    T.equal(world:take().scene, 0, message .. ': left alone by the guard')
    T.equal(p.x, -67.0, message .. ': not moved')
end

do
    local world = inLobby({ count = 5, slot = 1 })
    local masque
    world.players[24], world.players[90004] = 224, 999
    world.sb.env.SetEntityLocallyInvisible = function(ped) masque = ped end
    world.sb.env.SetEntityNoCollisionEntity = function() end
    oneFrame(world)
    T.equal(masque, 224, 'le cinquième personnage est trouvé avec sa route et pas son UID')
end

-- The guard looks at the ped on every frame in the lobby, and idles outside.
do
    local world = newGame()
    local sb = world.sb
    for id = 21, 29 do world.players[id] = world.ped(200 + id) end
    local reads, hidden, collisions
    local calculations, visible = 0, sb.env.GFLobbyScene.visible
    sb.env.GFLobbyScene.visible = function(...)
        calculations = calculations + 1
        return visible(...)
    end
    sb.env.PlayerPedId = function() reads = reads + 1 return world.me end
    sb.env.SetEntityLocallyInvisible = function(ped) hidden[ped] = true end
    sb.env.SetEntityNoCollisionEntity = function(me, ped, frame)
        T.equal(me, world.me, 'collision du ped courant')
        T.check(frame and hidden[ped], 'collision limitée à cette image et ce joueur')
        collisions = collisions + 1
    end
    local function frame()
        reads, hidden, collisions = 0, {}, 0
        world.waits = function() error(F.STOP, 0) end
        sb:runThread(world.guard)
        world.waits = nil
        T.equal(reads, 1, 'une lecture du ped local par image')
    end
    reads = 0
    world:receive(newState({ slot = 9, count = 10 }))
    frame()
    T.equal(collisions, 6, 'six hors cadre')
    T.check(hidden[224] and hidden[229] and not hidden[223], 'place neuf et les trois premiers visibles')
    calculations = 0
    world.players[24], world.players[29] = world.ped(800), nil
    frame()
    T.equal(calculations, 0, 'aucune place à recalculer pour le même groupe')
    T.equal(collisions, 5, 'joueur absent du réseau ignoré')
    T.check(hidden[800] and not hidden[224], 'changement de ped pris en compte à la prochaine image')
    world.players[24], world.players[29] = world.me, 0
    frame()
    T.equal(collisions, 4, 'ne masquer ni soi-même ni un ped absent')
    world.players[24] = 800
    world:receive(newState({ slot = 1, count = 10 }))
    frame()
    T.check(not hidden[223] and hidden[800], 'changement de place')
    world:receive(newState({ count = 3 }))
    calculations = 0
    frame()
    T.equal(collisions, 0, 'aucun masquage après réduction du groupe')
    T.equal(calculations, 0, 'aucun filtrage avant la cinquième place')
end

do
    local message = 'guard pace'
    local world = inLobby()
    local function firstWait()
        local asked
        world.waits = function(ms)
            asked = ms
            error(F.STOP, 0)
        end
        world.sb:runThread(world.guard)
        world.waits = nil
        return asked
    end
    T.equal(firstWait(), 0, message .. ': every frame in the lobby')
    world.mode = 'redzone'
    world.sb:emit('gf_core:modeChanged', 'redzone')
    T.equal(firstWait(), 250, message .. ': idle outside the lobby')
end

-- A page closing in a match is none of the lobby's business.
do
    local message = 'page closed outside the lobby'
    local world = inLobby()
    world.mode = 'redzone'
    world.sb:emit('gf_core:modeChanged', 'redzone')
    local focusBefore, nuiBefore = #world.sb.focusCalls, #world.sb.nuiMessages
    world.sb:emit('gf_ui:layersChanged', 0)
    T.equal(#world.sb.focusCalls, focusBefore, message .. ': focus not taken')
    T.equal(#world.sb.nuiMessages, nuiBefore, message .. ': page not told')
end

-- gf_ui reste optionnel pour le lobby, y compris pendant une relance.
for _, lire in ipairs({
    function() error('gf_ui arrêté') end,
    function() return {} end,
    function() return { count = 'inconnu' } end,
}) do
    local world = inLobby()
    local sb = world.sb
    sb.env.exports.gf_ui.GetLayers = lire
    sb:emit('gf_ui:layersChanged', 1, 'gf_screen')
    local avant = #sb.focusCalls
    world.commands.lobbyui()
    local dernier = sb.nuiMessages[#sb.nuiMessages]
    T.check(dernier.type == 'menuOverlay' and not dernier.data.open, 'sans pile disponible, le lobby reste visible')
    T.check(#sb.focusCalls > avant and sb.focus[1] and sb.focus[2], 'retour du clavier et de la souris sans gf_ui')
end

-- Le direct peut survivre au changement de mode, ou se fermer en partie.
for _, conserve in ipairs({ true, false }) do
    local world = inLobby()
    local sb = world.sb
    world.layers = 1
    sb:emit('gf_ui:layersChanged', 1, 'gf_screen')
    world.mode = 'redzone'
    sb:emit('gf_core:modeChanged', 'redzone')
    if not conserve then
        world.layers = 0
        sb:emit('gf_ui:layersChanged', 0)
    end
    world.mode = 'lobby'
    sb:emit('gf_core:modeChanged', 'lobby')
    local avant = #sb.nuiMessages
    world:receive(newState())
    local masque
    for i = avant + 1, #sb.nuiMessages do
        local m = sb.nuiMessages[i]
        if m.type == 'menuOverlay' then masque = m.data.open end
    end
    T.equal(masque, conserve, 'le masque du lobby reflète la vue encore ouverte au retour')
    T.equal(sb.focus[1], not conserve, 'le lobby ne recouvre pas le direct')
    world.commands.lobbyui()
    T.equal(sb.focus[1], not conserve, 'lobbyui respecte le calque de la visionneuse')
    if conserve then
        world.layers = 0
        sb:emit('gf_ui:layersChanged', 0)
        T.check(sb.focus[1] and sb.focus[2], 'Quitter rend bien les commandes au lobby')
    end
end

-- First character not created yet: closing a page keeps the creator scene.
do
    local message = 'page closed over the creator'
    local world = newGame()
    world:receive(newState({ creator = true }))
    world.sb:emit('gf_ui:layersChanged', 1, 'gf_admin')
    world.peds[world.me].frozen = false
    world.sb:emit('gf_ui:layersChanged', 0)
    T.check(world.peds[world.me].frozen, message .. ': ped frozen')
    T.equal(cameraDistance(world), 4.2, message .. ': still the creator camera')
end

do
    local message = 'guard outside the lobby'
    local world = inLobby()
    world.mode = 'redzone'
    world.sb:emit('gf_core:modeChanged', 'redzone')
    local p = world.peds[world.me]
    p.frozen, p.z = false, 30.0
    oneFrame(world)
    T.check(not p.frozen, message .. ': the ped of the match is not frozen')
    T.equal(p.z, 30.0, message .. ': nor moved')
end

-- The last page closes: the scene is checked in the same frame, not at the
-- next state.
for _, case in ipairs({
    { 'unfrozen', { frozen = false } },
    { 'hidden', { visible = false } },
    { 'left on the Maze Bank roof', { x = -67.0, y = -818.6, z = 327.2 } },
}) do
    local message = 'page closed with the ped ' .. case[1]
    local world = inLobby()
    world.sb:emit('gf_ui:layersChanged', 1, 'gf_maps')
    for key, value in pairs(case[2]) do world.peds[world.me][key] = value end
    world.sb:emit('gf_ui:layersChanged', 0)
    checkPlaced(world, 0.0, message)
    T.equal(world:receive(newState()).scene, 0, message .. ': then left alone')
end

do
    local message = 'page closed with the scene intact'
    local world = inLobby()
    world.sb:emit('gf_ui:layersChanged', 1, 'gf_admin')
    world:take()
    world.sb:emit('gf_ui:layersChanged', 0)
    T.equal(world:take().scene, 0, message .. ': ped left alone')
end

-- The watchdog released the interface: closing a page does not bring the
-- scene back by itself, but the ped is still held.
do
    local message = 'page closed while the interface is suspended'
    local world = inLobby()
    world.sb:advance(16000)
    oneFrame(world)
    T.equal(next(world.cams), nil, message .. ': camera destroyed by the watchdog')
    world.peds[world.me].frozen = false
    world.sb:emit('gf_ui:layersChanged', 0)
    T.equal(next(world.cams), nil, message .. ': no camera created')
    T.check(world.peds[world.me].frozen, message .. ': ped frozen')
end

do
    local message = 'page closed over the character editor'
    local world = inLobby()
    world.sb:nuiCall('editCharacter', {})
    world.sb:nuiCall('previewAngle', { angle = 90 })
    world.sb:emit('gf_ui:layersChanged', 1, 'gf_admin')
    world.peds[world.me].frozen = false
    local nuiBefore = #world.sb.nuiMessages
    world.sb:emit('gf_ui:layersChanged', 0)
    local p = world.peds[world.me]
    T.check(p.frozen, message .. ': frozen')
    T.equal(p.heading, 90.0, message .. ': the rotation is kept')
    for i = nuiBefore + 1, #world.sb.nuiMessages do
        T.check(world.sb.nuiMessages[i].type ~= 'creator', message .. ': the editor page is not reset')
    end
end

-- ------------------------------------------------------------------- Rain
-- The stage hangs in the open sky: the rain of the weather must not be seen
-- or heard while the scene is presented, and must come back with the game.
do
    local message = 'rain in the lobby'
    local world = newGame()
    T.equal(world:rain(), 0.7, message .. ': it rains before the lobby is presented')
    world:receive(newState())
    T.equal(world:rain(), 0.0, message .. ': hidden once presented')
    world.mode = 'redzone'
    world.sb:emit('gf_core:modeChanged', 'redzone')
    T.equal(world:rain(), 0.7, message .. ': back when a match starts')
    world.mode = 'lobby'
    world.sb:emit('gf_core:modeChanged', 'lobby')
    world:receive(newState())
    T.equal(world:rain(), 0.0, message .. ': hidden again back from the match')
    world.sb:emit('gf_lobby:close', {})
    T.equal(world:rain(), 0.7, message .. ': back when the server closes the lobby')
end

do
    local message = 'rain in the character creator'
    local world = newGame()
    world:receive(newState({ creator = true }))
    T.equal(world:rain(), 0.0, message .. ': hidden')
    local state = newState()
    state.me.inLobby = false
    world:receive(state)
    T.equal(world:rain(), 0.7, message .. ': back when the state leaves the lobby')
end

do
    local message = 'rain without the backdrop image'
    local world = newGame()
    world.sb.env.CreateRuntimeTextureFromImage = function() return 0 end
    world:receive(newState())
    T.equal(world:rain(), 0.0, message .. ': still hidden')
end

do
    local message = 'rain when the interface is suspended then reopened'
    local world = inLobby()
    world.sb:advance(16000)
    local waits = 0
    world.waits = function()
        waits = waits + 1
        if waits > 1 then error(F.STOP, 0) end
    end
    for i = 1, #world.sb.threads do
        waits = 0
        pcall(function() world.sb:runThread(i) end)
    end
    world.waits = nil
    T.equal(world:rain(), 0.7, message .. ': back with the game view')
    world.commands.lobbyui()
    T.equal(world:rain(), 0.0, message .. ': hidden again')
end

do
    local message = 'rain when a resource stops'
    local world = inLobby()
    world.sb:emit('onResourceStop', 'gf_menu')
    T.equal(world:rain(), 0.0, message .. ': another resource changes nothing')
    world.sb:emit('onResourceStop', 'gf_lobby')
    T.equal(world:rain(), 0.7, message .. ': back when gf_lobby stops')
end

-- ------------------------------------------------------------------ Light
do
    local world = inLobby()
    local sb = world.sb
    local ratio, draws, calculations, vectors, corner = 16/9, 0, 0, 0
    sb.env.vector3 = function(...)
        vectors = vectors + 1
        return vector3(...)
    end
    sb.env.GetAspectRatio = function(physical)
        assert(physical == false, 'format du jeu')
        return ratio
    end
    sb.env.Citizen.InvokeNative = function(_, x)
        corner, draws = x, draws + 1
    end
    local quad = sb.env.GFLobbyBackdrop.quad
    sb.env.GFLobbyBackdrop.quad = function(...)
        calculations = calculations + 1
        return quad(...)
    end
    local backdrop = #sb.threads
    local function frame()
        cameraDistance(world)
        world.waits = function() error(F.STOP, 0) end
        sb:runThread(backdrop)
        world.waits = nil
    end
    world:take()
    for _ = 1, 60 do frame() end
    local calls = world:take().count
    T.equal(draws, 120, 'deux triangles visibles sur chacune des 60 images')
    T.equal(calls.DrawLightWithRange, 120, 'éclairage maintenu sur les 60 images')
    T.equal(calculations, 1, 'une géométrie pour 60 images fixes')
    T.check(vectors <= 4, 'pas de reconstruction du repère de la scène à chaque image, vecteurs ' .. vectors)
    T.equal(calls.SetCamCoord or 0, 0, 'aucune réécriture de la caméra immobile')
    T.equal(calls.GetFrameTime or 0, 0, 'aucun calcul de déplacement à l’arrêt')
    local previous = corner
    ratio = 4/3
    frame()
    T.check(corner ~= previous, 'recalcul immédiat du fond quand le format change')
    previous = corner
    world:receive(newState({ count = 2 }))
    frame()
    T.check(corner ~= previous, 'le fond accompagne le déplacement de la caméra')
    T.equal(calculations, 3, 'une géométrie par changement de format ou de caméra')
    for _ = 1, 10 do frame() end
    T.equal(calculations, 3, 'le cache reprend une fois la caméra arrivée')
    T.equal(world:take().count.GetFrameTime, 2, 'fin des calculs à la première image sans mouvement')
end

-- Le créateur peut conserver le cadre du groupe et ne décaler qu'un seul axe.
for _, axe in ipairs({ 'creatorOffset', 'creatorLookOffset' }) do
    local world = inLobby()
    local config = world.sb.env.Config.Stage.camera
    config.creatorFov, config.creatorDistance, config.creatorHeight = config.fov, config.baseDistance, config.height
    config[axe] = 0.3
    world:receive(newState({ creator = true }))
    cameraDistance(world)
    local valeur = axe == 'creatorOffset' and world.camPos.x or world.camLookX
    T.check(math.abs(math.abs(valeur) - 0.3) < 1e-8, 'déplacement isolé de ' .. axe)
end

do
    local world = inLobby({ creator = true })
    cameraDistance(world)
    T.equal(world.fov, 40, 'champ de vision du créateur à la première ouverture')
end

do
    local world = inLobby()
    world.sb.env.GetFrameTime = function() return 1/60 end
    world:receive(newState({ count = 2 }))
    T.check(math.abs(cameraDistance(world) - (4.4 + 0.95 * 0.12)) < 1e-8, 'interpolation du cadrage')
    world:receive(newState({ creator = true }))
    cameraDistance(world)
    T.check(math.abs(world.fov - (42 - 2 * 0.12)) < 1e-8, 'interpolation du champ de vision')
    for _ = 1, 500 do cameraDistance(world) end
    T.check(math.abs(world.camPos.y - 4.2) < 1e-8 and math.abs(world.fov - 40) < 1e-8, 'arrivée sur le créateur')
    world:take()
    for _ = 1, 60 do cameraDistance(world) end
    local calls = world:take().count
    T.equal(calls.SetCamFov or 0, 0, 'plus de calculs du champ de vision après le déplacement')
    T.equal(calls.SetCamCoord or 0, 0, 'plus de déplacement après stabilisation')
end

-- gf_core owns the clock even while the lobby releases its weather.
do
    local message = 'light in the lobby'
    local world = newGame()
    world.hourOverride = 12
    world:receive(newState())
    T.equal(world:light(), 'EXTRASUNNY 12', message .. ': fixed once presented')
    local lights = {}
    world.sb.env.DrawLightWithRange = function(x, y, z)
        lights[#lights + 1] = { x = x, y = y, z = z }
    end
    cameraDistance(world)
    T.equal(#lights, 2, 'two studio lights')
    if #lights == 2 then
        T.equal(lights[1].y > world.sb.env.Config.Stage.y, true, 'front light faces the stage')
        T.equal(lights[1].x < lights[2].x, true, 'side light on the other side')
    end
    lights = {}
    world.mode = 'redzone'
    world.sb:emit('gf_core:modeChanged', 'redzone')
    T.equal(world:light(), 'THUNDER 12', message .. ': weather released, clock kept')
    oneFrame(world)
    T.equal(#lights, 0, 'no studio lights in a match')
    T.equal(world:light(), 'THUNDER 12', message .. ': daylight stays')
    -- Back from the match, the studio lights resume.
    world.mode = 'lobby'
    world.sb:emit('gf_core:modeChanged', 'lobby')
    world:receive(newState())
    T.equal(world:light(), 'EXTRASUNNY 12', message .. ': fixed again back from the match')
    cameraDistance(world)
    T.equal(#lights, 2, 'lights resume on return')
end

do
    local message = 'light in the character creator'
    local world = newGame()
    world:receive(newState({ creator = true }))
    T.equal(world:light(), 'EXTRASUNNY 12', message .. ': fixed')
end

do
    local message = 'light set in the configuration'
    local world = newGame()
    world.sb.env.Config.Stage.light = { weather = 'CLEAR' }
    world:receive(newState())
    T.equal(world:light(), 'CLEAR 12', message)
    local threads = #world.sb.threads
    world:receive(newState({ slot = 2, count = 2 }))
    T.equal(#world.sb.threads, threads, message .. ': no extra loops, however often the scene is redone')
end

-- The lobby does not change the clock on its own.
do
    local world = newGame()
    world.hourOverride = 13
    world:receive(newState())
    T.equal(world.hourOverride, 13, 'the lobby leaves the core clock alone')
end

do
    local message = 'light when the interface is suspended then reopened'
    local world = inLobby()
    world.sb:advance(16000)
    oneFrame(world)
    T.equal(world:light(), 'THUNDER 12', message .. ': real light with the game view')
    oneFrame(world)
    T.equal(world:light(), 'THUNDER 12', message .. ': kept')
    world.commands.lobbyui()
    T.equal(world:light(), 'EXTRASUNNY 12', message .. ': fixed again')
end

do
    local message = 'light when a resource stops'
    local world = inLobby()
    world.sb:emit('onResourceStop', 'gf_menu')
    T.equal(world:light(), 'EXTRASUNNY 12', message .. ': another resource changes nothing')
    world.sb:emit('onResourceStop', 'gf_lobby')
    T.equal(world:light(), 'THUNDER 12', message .. ': real light when gf_lobby stops')
end

-- ------------------------------------------------------------ Other members
-- Two members: me on slot 1, member 21 (ped 200) on slot 2.
local function withMate()
    local world = newGame()
    world.players[21] = world.ped(200)
    local mate = world.peds[200]
    mate.x, mate.y, mate.z = 1.45 / 2, 0.0, 1000.0
    return world, mate
end
local DUO = { slot = 1, count = 2 }

do
    local message = 'mate appearance'
    local world = withMate()
    T.equal(appliedTo(world:receive(newState(DUO)), 200), 1, message .. ': applied once')
    local result = world:receive(newState(DUO))
    T.equal(#result.applied, 0, message .. ': not applied again')
    T.equal(result.count.FindFirstPed or 0, 0, message .. ': no walk through every ped')
    T.equal(result.scene, 0, message .. ': own ped left alone')

    result = world:receive(newState({ slot = 1, count = 2, otherSeed = 10 }))
    T.equal(appliedTo(result, 200), 1, message .. ': applied when it changes')
    T.equal(result.scene, 0, message .. ': a mate change does not touch the own ped')
    T.equal(#world:receive(newState({ slot = 1, count = 2, otherSeed = 10 })).applied, 0, message .. ': then left alone')
end

do
    local message = 'mate with a new ped'
    local world, mate = withMate()
    world:receive(newState(DUO))
    world.peds[200] = nil
    world.players[21] = world.ped(201)
    world.peds[201] = mate
    T.equal(appliedTo(world:receive(newState(DUO)), 201), 1, message .. ': applied on the new ped')
    T.equal(#world:receive(newState(DUO)).applied, 0, message .. ': then left alone')
end

do
    local message = 'mate with another model on the same handle'
    local world, mate = withMate()
    world:receive(newState(DUO))
    mate.model = FEMALE
    T.equal(appliedTo(world:receive(newState(DUO)), 200), 1, message .. ': applied again')
    T.equal(#world:receive(newState(DUO)).applied, 0, message .. ': then left alone')
end

do
    local message = 'mate whose model is still loading'
    local world = withMate()
    world.peds[200].model = FEMALE
    world.loaded[FEMALE] = nil
    T.equal(appliedTo(world:receive(newState(DUO)), 200), 0, message .. ': waits')
    world.loaded[FEMALE] = true
    T.equal(appliedTo(world:receive(newState(DUO)), 200), 1, message .. ': applied once loaded')
end

do
    local message = 'mate appearance that fails'
    local world = withMate()
    world:receive(newState(DUO))
    world.applyOk = false
    local changed = { slot = 1, count = 2, otherSeed = 10 }
    T.equal(appliedTo(world:receive(newState(changed)), 200), 1, message .. ': tried')
    world.applyOk = true
    T.equal(appliedTo(world:receive(newState(changed)), 200), 1, message .. ': tried again')
    T.equal(#world:receive(newState(changed)).applied, 0, message .. ': then left alone')
end

do
    local message = 'mate out of range'
    local world = withMate()
    world:receive(newState(DUO))
    world.players[21] = nil
    local result = world:receive(newState(DUO))
    T.equal(#result.applied, 0, message .. ': never applied to the local ped')
    world.players[21] = 200
    T.equal(appliedTo(world:receive(newState(DUO)), 200), 1, message .. ': applied again when back')
end

do
    local message = 'mate whose ped does not exist'
    local world = withMate()
    world.players[21] = 0
    T.equal(appliedTo(world:receive(newState(DUO)), 0), 0, message .. ': ped 0')
    world.players[21] = 999
    world.loaded[0] = true -- model read from a ped that does not exist
    T.equal(appliedTo(world:receive(newState(DUO)), 999), 0, message .. ': unknown ped')
    world.players[21] = world.me
    T.equal(#world:receive(newState(DUO)).applied, 0, message .. ': own ped')
end

do
    local message = 'dead mate'
    local world, mate = withMate()
    mate.dead = true
    T.equal(appliedTo(world:receive(newState(DUO)), 200), 0, message .. ': ignored')
end

do
    local message = 'mate who left the squad and came back'
    local world = withMate()
    world:receive(newState(DUO))
    world:receive(newState())
    T.equal(appliedTo(world:receive(newState(DUO)), 200), 1, message .. ': applied again')
end

do
    local message = 'broken member entries'
    local world = withMate()
    local function check(change, what)
        local state = newState(DUO)
        change(state.party.members)
        local result = world:receive(state)
        T.equal(#result.applied - appliedTo(result, world.me), 0, message .. ': ' .. what)
        for _, line in ipairs(result.printed) do
            T.check(not line:find('apparences distantes', 1, true), message .. ': ' .. what .. ': ' .. line)
        end
    end
    check(function(members) members[2].character = nil end, 'no character')
    check(function(members) members[2].character = 'x' end, 'character that is not a table')
    check(function(members) members[2].character = 5 end, 'character that cannot be indexed')
    check(function(members) members[2].character.gender = 'robot' end, 'unknown gender')
    check(function(members) members[2].id = 'x' end, 'unknown id')
    check(function(members) members[2].id = nil end, 'no id')
    check(function(members) members[2] = false end, 'not a table')
    -- The own ped is never dressed as a mate, even if the game knows its id.
    world.players[ME] = world.me
    local result = world:receive(newState(DUO))
    T.equal(appliedTo(result, 200), 1, message .. ': a valid mate is applied')
    T.equal(appliedTo(result, world.me), 0, message .. ': not the own ped')
end

-- The 3 s loop dresses a mate who arrives after the state, without a new state.
do
    local message = 'mate arriving after the state'
    local world = newGame()
    world:receive(newState(DUO))
    world.players[21] = world.ped(200)
    local mate = world.peds[200]
    mate.x, mate.y, mate.z = 1.45 / 2, 0.0, 1000.0
    local waits = 0
    world.waits = function()
        waits = waits + 1
        if waits > 2 then error(F.STOP, 0) end
    end
    pcall(function() world.sb:runThread(1) end)
    world.waits = nil
    T.equal(appliedTo(world:take(), 200), 1, message .. ': applied once in two turns of the loop')
end

T.finish('lobby_scene')
