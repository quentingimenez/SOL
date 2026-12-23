-- Teste la vraie distribution serveur, puis le routage Mumble côté client.
local base = (os.getenv('GF_ROOT') or '.') .. '/server-data/resources/[sol]/gf_attack/'
local handlers, messages, tasks = {}, {}, {}
local teams, buckets = { 'A', 'A', 'B', 'A' }, { 1, 1, 1, 2 }
local time, envois, visites = 0, 0, {}
local reaffectee
local function listen(name, fn) handlers[name] = fn end
local function step(i) assert(coroutine.resume(tasks[i])) end
local env = setmetatable({
    Config = { Teams = { A = {}, B = {} }, Bucket = 1 },
    exports = {
        gf_db = dofile('tests/lua/lib/visites.lua')({
            reaffectee = function() return reaffectee end,
            uid = function(id) return 7300 + id end, jeton = function(id) return visites[id] or 'initiale' end,
        }),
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
        envois = envois + 1
        messages[id] = { team = team, members = members, voices = voices }
    end,
}, { __index = _G })
env.GetResourceState = function() return 'started' end
assert(loadfile(base .. '../gf_db/participants.lua', 't', env))()
assert(loadfile(base .. 'visites.lua', 't', env))()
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
assert(messages[2].voices[1].id == 7301 and messages[2].voices[1].route == 1, 'profil public et routage Mumble distincts')
buckets[4] = 101
assign(4, 'A', 101)
env.source = 4
talk(true)
assert(#messages[4].members == 1 and #messages[4].voices == 1)
assert(#messages[2].members == 2 and #messages[2].voices == 1)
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

-- Deux micros expirent dans le même canal, un troisième dans une autre
-- partie. Chacun reçoit un seul état final de sa propre instance.
for _, id in ipairs({1,3,4}) do
    env.source=id
    assign(id, teams[id], buckets[id])
    talk(true)
end
assert(#messages[3].voices == 2 and #messages[4].voices == 1)
envois, time = 0, time+5000
step(1)
assert(#messages[1].voices==0 and #messages[3].voices==0 and #messages[4].voices==0)
assert(envois==3, 'envois sur expiration simultanée : '..envois)

env.source = 3
messages = {}
env.exports.gf_lobby.GetCfxProfile = function()
    visites[3] = 'renouvelée'
    return { pseudo = 'ancien' }
end
talk(true)
assert(not messages[3] or #messages[3].voices == 0, 'profil rejeté après renouvellement')
-- Une même adresse et même un même compte ne suffisent pas pour reprendre
-- un canal. Les changements de micro et la purge doivent vérifier les visites.
env.exports.gf_lobby.GetCfxProfile = function() return { pseudo = 'Ancien' } end
for _, parExpiration in ipairs({false, true}) do
    time = time + 1000
    visites[3] = 'retour-' .. time
    assign(3, 'B')
    env.source = 3
    talk(true)
    assert(#messages[1].voices == 1 and #messages[1].members == 2, 'nouvelle admission dans le canal')
    messages = {}
    visites[3] = 'autre-' .. time
    if parExpiration then step(1) else env.source = 1 talk(true) end
    assert(not messages[3], 'aucun message destiné à la visite suivante')
    assert(messages[1] and #messages[1].members == 1 and messages[1].members[1] == 1,
        'ancienne adresse exclue du groupe Mumble')
    assert(#messages[1].voices == (parExpiration and 0 or 1), 'aucune voix retirée ne subsiste')
    talk(false)
    messages = {}
    env.source = 3
    time = time + 200
    talk(true)
    assert(not next(messages), 'la nouvelle visite ne peut pas parler dans l’ancien groupe')
    assign(3, nil)
    assert(not messages[3], 'une ancienne affectation ne désactive pas la radio de la visite suivante')
end

visites[3] = 'initiale-a-verifier'
assign(3, 'B')
messages = {}
visites[3] = 'apres-lecture'
step(1)
assert(messages[1] and #messages[1].members == 1 and not messages[3], 'même une adresse silencieuse est retirée')
assign(3, 'B')
env.source = 3
env.exports.gf_lobby.GetCfxProfile = function()
    talk(false)
    return { pseudo = 'trop tard' }
end
messages = {}
talk(true)
assert(not next(messages), 'une réponse tardive ne rouvre pas un micro éteint')

-- Une indisponibilité plus brève que le contrôle périodique peut coïncider
-- avec la seule diffusion d'une prise de parole. L'écoute reprend au tic
-- suivant mais pas l'émission précédente d'un coéquipier.
local registre = env.exports.gf_db
local session = registre.Session
env.exports.gf_lobby.GetCfxProfile = function() return {} end
for _, micro in ipairs({ false, true }) do
    time = time + 1000
    env.source = 3
    if micro then talk(true) end
    registre.Session = function(self, id)
        if id ~= 3 then return session(self, id) end
    end
    messages = {}
    env.source = 1
    talk(true)
    assert(not messages[3] and #messages[1].members == 1, 'écoute suspendue à la diffusion')
    registre.Session = session
    messages, envois = {}, 0
    time = time + 1000
    step(1)
    assert(envois == 2 and #messages[1].members == 2 and #messages[3].members == 2,
        'les deux coéquipiers doivent être informés de la reprise brève')
    assert(#messages[1].voices == 1 and messages[3].voices[1].id == 7301,
        'le coéquipier retrouve seulement l’écoute')
    talk(false)
end
env.source = 3

-- La nouvelle affectation peut précéder le dernier événement de
-- l'ancienne connexion. Le rappel vise uniquement le canal initial.
do
    local rappels = {}
    env.SetTimeout = function(delai, fn) assert(delai == 0) rappels[#rappels+1] = fn end
    local function confirmer()
        local liste = rappels
        rappels = {}
        for _, fn in ipairs(liste) do fn() end
    end
    env.source, reaffectee = 3, true
    time, messages = time + 300, {}
    talk(true)
    assert(#messages[1].voices == 1)
    messages = {}
    handlers.playerDropped()
    confirmer()
    assert(not next(messages), 'la radio reste ouverte au départ précédent')
    handlers.playerDropped()
    visites[3] = 'visite encore plus récente'
    assign(3,'B')
    time = time + 300
    talk(true)
    confirmer()
    assert(#messages[1].members == 2 and #messages[1].voices == 1, 'aucun retrait après nouvelle affectation')
    handlers.playerDropped()
    registre.Session = function(self, id) if id ~= 3 then return session(self, id) end end
    confirmer()
    assert(#messages[1].members == 1 and #messages[1].voices == 0, 'retrait réel du canal')
    registre.Session, reaffectee = session, false
    assign(3,'B')
end

-- Quand le registre s’arrête, tous les micros et les listes de routage
-- doivent s’éteindre immédiatement, même sans réouverture de la base.
messages = {}
env.exports.gf_lobby.GetCfxProfile = function() return {} end
time = time + 200
talk(true)
assert(#messages[1].voices == 1, 'émission avant arrêt')
messages = {}
handlers.onResourceStop('gf_db')
assert(messages[-1] and messages[-1].team == false, 'couper les anciennes routes Mumble sans adresse de joueur')
messages = {}
time = time + 200
talk(true)
assert(not next(messages), 'la radio attend une réadmission')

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
local pos, corrections, vise = { x = 10, y = 12, z = 2 }, 0, true
env.PlayerPedId = function() return 7 end
env.GetEntityCoords = function() return pos end
env.ClearPedTasksImmediately = function(ped)
    assert(ped == 7 and roule and not sent, 'interruption locale avant tout envoi')
    interruptions = interruptions + 1
    roule = false
    if interruptions == 1 then pos = { x = 9.6, y = 12.1, z = 2.2 } end
end
env.SetEntityCoordsNoOffset = function(ped, x, y, z, keep, ik, warp)
    assert(ped == 7 and x == 10 and y == 12 and z == 2.2 and keep and ik and not warp)
    corrections = corrections + 1
    pos = { x = x, y = y, z = z }
end
local gestes, controles = 0, 0
env.IsControlPressed = function(_, id) return vise and id == 25 end
env.IsPedShooting, env.IsPlayerFreeAiming = no, no
env.DisableControlAction = function(_, id) assert(id == 19) controles = controles + 1 end
env.RequestAnimDict, env.RequestModel = noop, noop
env.RemoveAnimDict, env.SetModelAsNoLongerNeeded = noop, noop
env.HasAnimDictLoaded, env.HasModelLoaded = env.MumbleIsConnected, env.MumbleIsConnected
env.IsPedRagdoll, env.DoesEntityExist = no, no
env.CreateObjectNoOffset = function() return 0 end
env.TaskPlayAnim = function(_, _, _, entree, _, _, flags)
    assert(not roule and entree < 5 and flags & 48 == 48, 'geste progressif du haut du corps')
    gestes = gestes + 1
end
local state = handlers['gf_attack:radioState']
handlers['+gf_teamradio']()
assert(sent == nil and interruptions == 0)
env.source = 3
state('A', { 1, 2 }, {})
handlers['+gf_teamradio']()
assert(sent == nil, 'une invitation locale ne crée pas de canal Mumble')
env.source = 65535
state('A', { 1, 2 }, {})
handlers['+gf_teamradio']()
assert(sent and target == 0 and not roule and interruptions == 1 and corrections == 1)
state('A', { 1, 2 }, { { id = 7301, route = 1 }, { id = 7302, route = 2 } })
step(2)
assert(gestes == 0 and controles > 0 and #tasks == 2, 'mains libres dès la sortie')
assert(target > 0 and recipients[2] and not recipients[1] and overrides[2] == 0.85)
assert(#hud.speakers == 2 and hud.self == 7301)
assert(hud.speakers[1].route == nil and hud.speakers[2].route == nil and hud.speakers[2].id == 7302)
handlers['-gf_teamradio']()
assert(target == 0 and not sent and not next(recipients))
vise = false
handlers['+gf_teamradio']()
state('A', { 1, 2 }, { { id = 7301, route = 1 } })
step(4)
assert(gestes == 1 and interruptions == 1, 'radio normale hors roulade')
env.IsPedShooting = function() return true end
step(3)
handlers['-gf_teamradio']()
roule = true
handlers['+gf_teamradio']()
handlers['-gf_teamradio']()
assert(interruptions == 2 and corrections == 1, 'appui bref sans déplacement parasite')
handlers['gf_attack:clear']()
assert(overrides[2] == -1 and #hud.speakers == 0)
print('Radio : équipes, instance, profils, expiration et cibles Mumble vérifiés')
