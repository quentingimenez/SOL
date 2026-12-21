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
        Wait = function(ms) if world.waits then world.waits(ms) end end,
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
        PointCamAtCoord = calls('PointCamAtCoord'),
        SetCamFov = calls('SetCamFov'),
        SetRainLevel = function(level) world.rainOverride = level end,
        SetOverrideWeather = function(name) world.weatherOverride = name end,
        ClearOverrideWeather = function() world.weatherOverride = nil end,
        DrawLightWithRange = calls('DrawLightWithRange'),
        NetworkOverrideClockTime = function(hour) world.hourOverride = hour end,
        NetworkClearClockTimeOverride = function() world.hourOverride = nil end,
        NetworkIsClockTimeOverridden = function() return bool(world.hourOverride) end,
        CreateRuntimeTxd = function() return 1 end,
        CreateRuntimeTextureFromImage = function() return 1 end,
        GetFrameTime = function() return 10.0 end, -- long enough for the camera to arrive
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
            members[i] = { id = ME, slot = i, isSelf = true, character = { gender = gender, seed = options.seed or 5, skin = 0 } }
        else
            other = other + 1
            members[i] = { id = 20 + other, slot = i, isSelf = false,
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

-- The guard looks at the ped on every frame in the lobby, and idles outside.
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
