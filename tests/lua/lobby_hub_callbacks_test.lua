-- =============================================================================
--  gf_lobby hub (hub.lua): every NUI callback must answer the page exactly once.
--  Run from the repository root: lua5.4 tests/lua/lobby_hub_callbacks_test.lua
--
--  hub.lua is loaded as is, in a sandbox. Each callback is called with a plain
--  Lua function, then with a FiveM function reference (a table with __call).
-- =============================================================================

package.path = (os.getenv('GF_ROOT') or '.') .. '/tests/lua/lib/?.lua;' .. package.path
local T = require('assert')
local F = require('fivem')

-- Same shape as funcref_mt in citizen/scripting/lua/scheduler.lua: callable,
-- and indexing it raises.
local function fivemFuncRef(onCall)
    return setmetatable({}, {
        __call = function(_, ...) onCall(...) end,
        __index = function() error('Cannot index a funcref', 2) end,
        __newindex = function() error('Cannot set indexes on a funcref', 2) end,
    })
end

local function plainFunction(onCall)
    return function(...) onCall(...) end
end

local sb = F.sandbox({ resource = 'gf_lobby' })
-- touches.lua : module pur lu par les callbacks des Paramètres (settings*).
sb:load('server-data/resources/[sol]/gf_lobby/touches.lua')
sb:load('server-data/resources/[sol]/gf_lobby/hub.lua')

local names = {}
for name in pairs(sb.nui) do names[#names + 1] = name end
table.sort(names)
T.check(#names > 0, 'hub.lua registers NUI callbacks')

-- Bodies that take the "relayed to the server" path, and the event they send.
local VALID = {
    hubLocker = { body = {}, event = 'gf_inventory:requestLocker' },
    hubEquip = { body = { slot = 1, id = 'ak' }, event = 'gf_inventory:equip' },
    hubEquipVehicle = { body = { model = 'senna' }, event = 'gf_inventory:equipVehicle' },
    hubCustomVehicle = { body = { model = 'senna' }, event = 'gf_inventory:customVehicle' },
    hubLeaderboard = { body = {}, event = 'gf_stats:leaderboard' },
    hubFriends = { body = {}, event = 'gf_stats:friends' },
    hubSearch = { body = { query = 'a' }, event = 'gf_stats:search' },
    hubAddFriend = { body = { id = 2 }, event = 'gf_stats:addFriend' },
    hubRemoveFriend = { body = { index = 1, revision = 423 }, event = 'gf_stats:removeFriend' },
    hubReceipt = { body = { id = 321 }, event = 'gf_stats:confirmerRecu' },
    hubEconomy = { body = {}, event = 'gf_stats:economy' },
    hubCrates = { body = {}, event = 'gf_stats:crates' },
    hubOpenCrate = { body = { id = 'armes', count = 5 }, event = 'gf_stats:openCrate' },
}

local function invoke(name, body, wrap)
    local handler = assert(sb.nui[name], 'NUI callback not registered: ' .. name)
    local answers = {}
    handler(body, wrap(function(payload) answers[#answers + 1] = payload end))
    return answers
end

local function checkAnswer(answers, message)
    T.equal(#answers, 1, message .. ': answers')
    T.equal(type(answers[1]) == 'table' and answers[1].ok, true, message .. ': ok')
end

for kind, wrap in pairs({ ['Lua function'] = plainFunction, ['FiveM function reference'] = fivemFuncRef }) do
    for _, name in ipairs(names) do
        local message = ('%s answers once through a %s'):format(name, kind)
        -- Malformed bodies are answered too: the page must never wait.
        for _, case in ipairs({ { label = 'empty body', body = {} }, { label = 'text body', body = 'x' }, { label = 'no body' } }) do
            checkAnswer(invoke(name, case.body, wrap), message .. ', ' .. case.label)
        end
        local valid = VALID[name]
        if valid then
            local before = #sb.sent
            checkAnswer(invoke(name, valid.body, wrap), message .. ', valid body')
            T.equal(#sb.sent, before + 1, message .. ', valid body: server events')
            T.equal(sb.sent[#sb.sent].nom, valid.event, message .. ', valid body: server event')
            if name == 'hubRemoveFriend' then
                T.equal(sb.sent[#sb.sent].args[2], 423, 'la révision suit la demande de suppression')
            end
        end
    end
end

-- A value that cannot be called is ignored: no error, the action still runs.
local notCallable = {
    { label = 'nil' },
    { label = 'false', cb = false },
    { label = 'text', cb = 'cb' },
    { label = 'table', cb = {} },
    { label = 'table without __call', cb = setmetatable({}, { __index = {} }) },
}
for _, name in ipairs(names) do
    for _, case in ipairs(notCallable) do
        local valid = VALID[name]
        local before = #sb.sent
        local ok, err = pcall(sb.nui[name], valid and valid.body or {}, case.cb)
        T.check(ok, ('%s ignores a cb that is not callable (%s): %s'):format(name, case.label, tostring(err)))
        if valid then
            T.equal(#sb.sent, before + 1, ('%s still reaches the server with cb = %s'):format(name, case.label))
        end
    end
end

for _, paire in ipairs({
    { 'gf_pass:hub', 'premium' }, { 'gf_pass:hub', 'claim' },
    { 'gf_stats:hub', 'crateResult' }, { 'gf_stats:hub', 'boutiqueResult' },
}) do
    local avant = #sb.sent
    sb:emit(paire[1], paire[2], { ok = true }, 827)
    T.equal(#sb.sent, avant, 'aucune confirmation avant le rendu NUI')
    T.equal(sb.nuiMessages[#sb.nuiMessages].data.receipt, 827, 'numéro du reçu transmis à la page')
    checkAnswer(invoke('hubReceipt', { id = 827 }, fivemFuncRef), 'reçu après affichage')
    T.equal(sb.sent[#sb.sent].nom, 'gf_stats:confirmerRecu', 'confirmation de livraison')
    T.equal(sb.sent[#sb.sent].args[1], 827, 'identifiant du reçu')
    sb:emit(paire[1], paire[2], { ok = false })
    T.equal(#sb.sent, avant + 1, 'aucune confirmation sans reçu')
end
for _, valeur in ipairs({ 0, '827', 1.5, {}, -1 }) do
    local avant = #sb.sent
    checkAnswer(invoke('hubReceipt', { id = valeur }, plainFunction), 'reçu invalide')
    T.equal(#sb.sent, avant, 'aucun envoi invalide')
end
T.finish('lobby_hub_callbacks')
