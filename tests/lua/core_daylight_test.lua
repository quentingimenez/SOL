local root = os.getenv('GF_ROOT') or '.'
local dir = root .. '/server-data/resources/[sol]/gf_core/'
local thread, stop, hour, minute, second
local env = {
    CreateThread = function(fn) thread = fn end,
    Wait = coroutine.yield,
    GetCurrentResourceName = function() return 'gf_core' end,
    AddEventHandler = function(name, fn)
        if name == 'onClientResourceStop' then stop = fn end
    end,
    NetworkOverrideClockTime = function(h, m, s) hour, minute, second = h, m, s end,
    NetworkClearClockTimeOverride = function() hour = nil end,
}
assert(loadfile(dir .. 'daylight.lua', 't', env))()
local tick = coroutine.wrap(thread)
for _, value in ipairs({ 23, 0, 4, 12 }) do
    hour = value
    assert(tick() > 0)
    assert(hour == 12 and minute == 0 and second == 0)
end
stop('gf_lobby')
assert(hour == 12)
stop('gf_core')
assert(hour == nil)
print('Daylight: noon held across modes and released on core stop')
