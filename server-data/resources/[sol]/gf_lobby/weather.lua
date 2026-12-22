-- La météo et la pluie sont propres à la scène. L'heure reste gérée par gf_core.
GFLobbyWeather = {}
local held = false
local key, fill

function GFLobbyWeather.hold(origin, forward, right)
    held = true
    key = origin + forward * 2.4 - right * 0.85
    fill = origin + forward * 1.4 + right * 2.4
    local light = Config.Stage.light or {}
    SetOverrideWeather(light.weather or 'EXTRASUNNY')
    SetRainLevel(0.0)
end

function GFLobbyWeather.release()
    if not held then return end
    held = false
    ClearOverrideWeather()
    SetRainLevel(-1.0)
end

-- Deux sources pour toute la rangée, placées côté caméra, indépendantes du zoom.
function GFLobbyWeather.drawLights()
    if not held then return end
    DrawLightWithRange(key.x, key.y, key.z + 2.25, 255, 242, 222, 6.5, 2.0)
    DrawLightWithRange(fill.x, fill.y, fill.z + 1.75, 203, 226, 255, 5.5, 0.8)
end
