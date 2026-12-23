local F = dofile('tests/lua/lib/fivem.lua')
local comptes = dofile('tests/lua/lib/comptes.lua')
local pret, mode, compte = false, 'erreur', 'fivem:710'
local operations, acquittes, traces, avantSchema = {}, {}, {}, 0
local numero = 0

local function lot(traiter)
    if not pret then avantSchema = avantSchema + 1 end
    local cle, ecritures = nil, {}
    local retour, ok = pcall(traiter, function(sql, params)
        if sql:match('INSERT IGNORE INTO gf_stats_lots') then
            cle = params[1]
            return { affectedRows = acquittes[cle] and 0 or 1 }
        end
        if sql:match('SELECT .*gf_stats_lots') then return acquittes[params[1]] and {{cle = params[1]}} or {} end
        assert(cle and sql:find('INSERT INTO gf_stats_players'))
        if mode == 'erreur' then return nil end
        if mode == 'exception' then error('SQL privé ' .. params[1]) end
        ecritures[#ecritures + 1] = params
        return { affectedRows = 1 }
    end)
    if not retour then traces[#traces + 1] = tostring(ok) return false end
    if not ok then return false end
    for _, values in ipairs(ecritures) do operations[#operations + 1] = values end
    acquittes[cle] = true
    if mode == 'perdu' then return nil end
    return true
end

local base = comptes({ Pret = function() return pret end }, function(src)
    if src == 1 then return compte end
    if src == 2 then return 'fivem:920' end
end)
local sb = F.sandbox({resource = 'gf_stats', exports = {
    gf_db = base, oxmysql = { execute = function(_, _, _, cb) avantSchema = avantSchema + 1 cb(nil) end },
}, globals = {
    GetResourceState = function() return 'started' end,
    GetPlayerName = function() return ('é'):rep(80) end,
    GetPlayerIdentifiers = function() return { 'license:ab' } end,
    MySQL = {
        scalar = { await = function() numero = numero + 1 return 'lot-' .. numero end },
        startTransaction = lot,
    },
    print = function(msg) traces[#traces + 1] = msg end,
} })
sb:load('server-data/resources/[sol]/gf_db/participants.lua')
sb:load('server-data/resources/[sol]/gf_stats/server.lua')
local function participant(src, gagne)
    local p = sb.env.GfParticipants.capturer(src) or {}
    p.won = gagne
    return p
end
local un, deux = participant(1, true), participant(2)
compte = 'fivem:856'
sb:emit('gf:matchEnded', { mode = 'attack', participants = { un, participant(4), un } })
sb:emit('gf:modeKill', { mode = 'attack', victim = deux, killer = un })
sb:emit('gf:matchEnded', { mode = 'attack', participants = { { src = 1, won = true } } })
sb:emit('gf:modeKill', { mode = 'attack', victim = 2, killer = 1 })
sb:advance(1000)
assert(avantSchema == 0 and not table.concat(traces):find('enregistré'), 'aucune tentative avant le schéma')
compte, pret = 'fivem:999', true
sb:advance(3000)
assert(numero > 0 and #operations == 0 and not table.concat(traces):find('enregistré'), 'aucun faux succès')
mode = 'exception'
sb:advance(3000)
assert(not table.concat(traces):find('fivem:'), 'la transaction divulgue un compte au journal du pilote')
assert(#operations == 0, 'aucune écriture partielle')
mode = 'perdu'
sb:advance(5000)
assert(#operations == 3 and not table.concat(traces):find('enregistré'), 'réponse au commit perdue')
mode = 'ok'
sb:advance(15000)
assert(#operations == 3 and operations[1][1] == 'fivem:710' and operations[2][1] == 'fivem:920')
assert(operations[3][1] == 'fivem:710' and utf8.len(operations[3][2]) == 64)
assert(table.concat(traces):find('1 joueur%(s%) enregistré'), 'uniquement les participants inscrits')
for _, jeu in ipairs({ 'domination', 'attack', 'redzone' }) do
    sb:emit('gf:modeKill', { mode = jeu, forced = true, killer = un, victim = deux })
    sb:emit('gf:matchEnded', { mode = jeu, forced = true, participants = { un, deux } })
end
sb:advance(3000)
assert(#operations == 3, 'aucun compteur en partie forcée')
print('Statistiques : schéma, confirmation, reprise idempotente et comptes capturés vérifiés')

-- La requête de clé de A expire. B confirme son lot sans recevoir l'accusé.
-- La réponse de A ne doit pas remplacer la clé de B au prochain essai.
local tardif = true
sb.env.MySQL.scalar.await = function()
    if tardif then
        tardif = false
        coroutine.yield()
        return 'cle-tardive'
    end
    return 'cle-validee'
end
mode = 'perdu'
sb:emit('gf:modeKill', { mode = 'attack', victim = deux, killer = un })
local ancien = coroutine.create(function() sb:advance(1000) end)
assert(coroutine.resume(ancien))
assert(coroutine.status(ancien) == 'suspended')
sb:advance(35001)
sb:advance(1100)
assert(acquittes['cle-validee'] and #operations == 5)
assert(coroutine.resume(ancien))
mode = 'ok'
sb:advance(3000)
assert(#operations == 5 and not acquittes['cle-tardive'], 'un lot validé doit garder sa clé après timeout')
