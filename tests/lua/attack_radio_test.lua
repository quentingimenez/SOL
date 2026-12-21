-- Teste la vraie distribution serveur, puis le routage Mumble côté client.
local base = (os.getenv('GF_ROOT') or '.') .. '/server-data/resources/[sol]/gf_attack/'
local handlers, messages, tasks = {}, {}, {}
local teams, buckets = { 'A', 'A', 'B', 'A' }, { 1, 1, 1, 2 }
local time = 0
local function listen(name, fn) handlers[name] = fn end
local function step(i) assert(coroutine.resume(tasks[i])) end
local env = setmetatable({
    Config = { Teams = { A = {}, B = {} }, Bucket = 1 },
    exports = {
        gf_core = { GetMode = function() return 'attack' end, GetTeam = function(_, id) return teams[id] end },
        gf_lobby = { GetCfxProfile = function(_, id)
            if id == 1 then return { pseudo = 'Sky', avatar = 'photo' } end
        end },
    },
    GetGameTimer = function() return time end,
    GetPlayerName = function(id) return 'Joueur' .. id end,
    GetPlayerRoutingBucket = function(id) return buckets[id] end,
    AddEventHandler = listen, RegisterNetEvent = listen, RegisterCommand = listen,
    CreateThread = function(fn) tasks[#tasks + 1] = coroutine.create(fn) end,
    Wait = coroutine.yield,
    TriggerClientEvent = function(_, id, team, members, voices)
        messages[id] = { team = team, members = members, voices = voices }
    end,
}, { __index = _G })
assert(loadfile(base .. 'radio_server.lua', 't', env))()
step(1)
local assign, talk = handlers['gf_attack:radioTeam'], handlers['gf_attack:radio']
for i, team in ipairs(teams) do assign(i, team) end
assert(messages[3].team == "B" and not messages[4])
messages = {}
env.source = 4
talk(true)
env.source = 1
talk('B')
assert(not next(messages))
talk(true)
assert(not messages[3] and not messages[4] and #messages[2].members == 2)
assert(messages[2].voices[1].name == 'Sky' and messages[1].voices[1].avatar == 'photo')
env.source = 2
talk(true)
assert(#messages[1].voices == 2)
talk(false)
talk(true)
assert(#messages[1].voices == 1)
teams[1] = 'B'
assign(1, 'B')
assert(#messages[2].members == 1 and #messages[2].voices == 0 and #messages[3].voices == 0)
env.source = 1
talk(true)
assert(#messages[3].voices == 1)
time = 5100
step(1)
assert(#messages[3].voices == 0)
talk(true)
handlers.playerDropped()
assert(#messages[3].members == 1 and #messages[3].voices == 0)

local target, recipients, overrides, hud, sent = 0, {}, {}
local function noop() end
local function no() return false end
env.LocalPlayer = { state = { gf_mode = 'attack' } }
env.RegisterKeyMapping = function(_, _, _, key) assert(key == 'LMENU') end
env.joaat, env.PlayerId, env.PlayerPedId = noop, noop, noop
env.MumbleIsConnected = function() return true end
env.IsPauseMenuActive, env.IsNuiFocused, env.IsEntityDead = no, no, no
env.GetPlayerServerId = function() return 1 end
env.TriggerServerEvent = function(_, active) sent = active end
env.TriggerEvent = function(_, data) hud = data end
env.MumbleSetVolumeOverrideByServerId = function(id, value) overrides[id] = value end
env.MumbleClearVoiceTargetPlayers = function() recipients = {} end
env.MumbleClearVoiceTarget = env.MumbleClearVoiceTargetPlayers
env.MumbleAddVoiceTargetPlayerByServerId = function(_, id) recipients[id] = true end
env.MumbleSetVoiceTarget = function(id) target = id end
env.SetControlNormal = function(_, control) assert(control == 249 and target > 0) end
assert(loadfile(base .. 'radio_client.lua', 't', env))()
local roule, interruptions = true, 0
env.GetIsTaskActive = function(_, task) assert(task == 3) return roule end
env.ClearPedTasksImmediately = function() error('arrêt brutal du joueur') end
env.ClearPedTasks = function()
    assert(roule, 'ne pas toucher aux actions suivantes')
    interruptions = interruptions + 1
end
local gestes, controles, vitesse = 0, 0, 0
env.PlayerPedId = function() return 7 end
env.IsControlPressed, env.IsPedShooting, env.IsPlayerFreeAiming = no, no, no
env.IsEntityPlayingAnim = function(_, banque, clip)
    return banque == 'move_strafe@roll_fps' and clip == 'combatroll_fwd_p2_90'
end
env.SetEntityAnimSpeed = function(_, _, _, valeur) vitesse = valeur end
env.DisableControlAction = function(_, id) assert(id == 19) controles = controles + 1 end
env.RequestAnimDict, env.RequestModel = noop, noop
env.RemoveAnimDict, env.SetModelAsNoLongerNeeded = noop, noop
env.HasAnimDictLoaded, env.HasModelLoaded = env.MumbleIsConnected, env.MumbleIsConnected
env.IsPedRagdoll, env.DoesEntityExist = no, no
env.GetEntityCoords = function() return { x = 0, y = 0, z = 0 } end
env.CreateObjectNoOffset = function() return 0 end
env.TaskPlayAnim = function(_, _, _, entree, _, _, flags)
    assert(not roule and entree < 5 and flags & 48 == 48, 'geste progressif du haut du corps')
    gestes = gestes + 1
end
local state = handlers['gf_attack:radioState']
handlers['+gf_teamradio']()
assert(sent == nil and interruptions == 0)
state('A', { 1, 2 }, {})
handlers['+gf_teamradio']()
step(2)
assert(sent and target == 0 and vitesse == 8 and interruptions == 0)
state('A', { 1, 2 }, { { id = 1 }, { id = 2 } })
step(3)
assert(gestes == 0 and controles > 0 and #tasks == 3, 'mains libres pendant et après la roulade')
roule = false
step(2)
assert(target > 0 and recipients[2] and not recipients[1] and overrides[2] == 0.85)
assert(#hud.speakers == 2 and hud.self == 1)
handlers['-gf_teamradio']()
assert(target == 0 and not sent and not next(recipients))
handlers['+gf_teamradio']()
state('A', { 1, 2 }, { { id = 1 } })
step(5)
assert(gestes == 1 and interruptions == 0, 'radio normale hors roulade')
env.IsPedShooting = function() return true end
step(4)
handlers['-gf_teamradio']()
roule = true
env.IsEntityPlayingAnim = no
handlers['+gf_teamradio']()
handlers['-gf_teamradio']()
step(6)
time = time + 131
step(6)
assert(interruptions == 1, 'sortie de secours après un appui bref')
handlers['gf_attack:clear']()
assert(overrides[2] == -1 and #hud.speakers == 0)
print('Radio : équipes, instance, profils, expiration et cibles Mumble vérifiés')
