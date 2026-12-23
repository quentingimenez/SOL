local F = dofile('tests/lua/lib/fivem.lua')
local comptes = dofile('tests/lua/lib/comptes.lua')
local id, jeton, lignes = 'fivem:543', 1, 99
local base = comptes({ Pret = function() return true end }, function(src)
    if src == 1 then return id, tostring(jeton), 100 end
    return 'fivem:' .. (5000 + src), 'autre', 100 * src
end)
local attente, ajouts, retraits, panne = {}, 0, 0, false
local function transaction(traiter)
    local verrou
    return traiter(function(sql, params)
        assert(params[1] == id)
        if sql:find('gf_comptes') then
            assert(sql:find('FOR UPDATE'))
            verrou = true
            return { { identifier = id } }
        end
        assert(verrou, 'limite vérifiée sous verrou du compte')
        if sql:find('COUNT') then
            if panne then return nil end
            return { { total = lignes } }
        end
        assert(sql:find('INSERT INTO gf_friends') and params[2] ~= id)
        ajouts, lignes = ajouts + 1, lignes + 1
        return { affectedRows = 1 }
    end)
end
local lignesRetirees = 1
local sb = F.sandbox({resource = 'gf_stats', exports = {
    gf_db = base, oxmysql = {
        query = function(_, _, _, cb) attente[#attente+1] = cb end,
        execute = function(_, sql, _, cb)
            if sql:find('DELETE') then retraits = retraits + 1 else ajouts = ajouts + 1 end
            cb({ affectedRows = lignesRetirees })
        end,
    },
}, globals = {
    GetPlayers = function() return {'1','2','3'} end,
    GetPlayerName = function(src) return 'Joueur ' .. src end,
    GetResourceState = function() return 'stopped' end,
    GetPlayerIdentifiers = function(src) return { 'license:ab' .. src } end,
    MySQL = { startTransaction = transaction },
} })
sb:load('server-data/resources/[sol]/gf_db/visites.lua')
for _, script in ipairs({'server','social','transactions'}) do sb:load('server-data/resources/[sol]/gf_stats/' .. script .. '.lua') end
local function demander(nom, ...)
    sb:advance(300)
    sb:emit('gf_stats:' .. nom, ...)
end
local function liste(nom)
    return { { friend_identifier = 'fivem:909', friend_name = nom } }
end
demander('friends')
sb:emit('playerDropped')
id, jeton = 'fivem:544', 2
attente[1](liste('Privé'))
assert(#sb.sent == 0, 'aucune liste de la session précédente')
demander('friends')
demander('friends')
attente[3](liste('Récent'))
attente[2](liste('Périmé'))
local function premier() return sb.sent[#sb.sent].args[2][1] end
assert(#sb.sent == 1 and premier().name == 'Récent' and not premier().identifiant)
local revision = assert(premier().revision)
demander('removeFriend', 1, revision - 1)
demander('removeFriend', 1)
assert(retraits == 0)
demander('removeFriend', 1, revision)
demander('removeFriend', 1, revision)
assert(retraits == 1)
demander('addFriend', 2)
assert(ajouts == 0, 'une route ne désigne pas un ami')
panne = true
demander('addFriend', 200)
assert(ajouts == 0, 'échec du comptage')
panne = false
demander('addFriend', 200)
demander('addFriend', 300)
assert(ajouts == 1 and lignes == 100)
assert(sb.sent[#sb.sent].args[1] == 'error')
demander('search', 'Joueur')
local avant = #sb.sent
jeton = 3
attente[#attente](liste('Privé'))
assert(#sb.sent == avant, 'aucune réponse de recherche après reconnexion')
print('Amis : quota atomique, erreurs, ancien ordre, UID et reconnexion vérifiés')

demander('friends')
attente[#attente]({ { friend_identifier = 'license:ab', friend_name = 'En migration' } })
local version = premier().revision
lignesRetirees = 0
local avant = #sb.sent
demander('removeFriend', 1, version)
assert(#sb.sent == avant + 1 and sb.sent[#sb.sent].args[1] == 'error', 'suppression sans effet signalée')
attente[#attente](liste('Migré'))
assert(premier().name == 'Migré' and premier().revision ~= version, 'nouvel état après migration')

local fuite = false
sb.env.MySQL.startTransaction = function(traiter)
    local ok, verdict = pcall(traiter, function() error('propriétaire ' .. id) end)
    fuite = not ok
    return ok and verdict
end
demander('addFriend', 200)
assert(not fuite, 'un détail de compte est arrivé dans le journal du pilote')
local confirme
sb.env.MySQL.startTransaction = function(traiter)
    confirme = traiter(function(texte)
        if texte:find('FOR UPDATE') then return { { identifier = id } } end
        if texte:find('COUNT') then return { { total = 90 } } end
        jeton = jeton + 1
        return { affectedRows = 1 }
    end)
    return confirme
end
demander('addFriend', 200)
assert(confirme == false, "départ pendant l'ajout, retour arrière")
do
    local route, pret = base.Route, base.Pret
    local ecritures = 0
    sb.env.MySQL.startTransaction = function() ecritures = ecritures + 1 return false end
    base.Route = function() return 3 end
    demander('addFriend', 200)
    assert(ecritures == 0, 'un UID différent ne doit pas recevoir un ajout')
    base.Route = function() error('redémarrage') end
    demander('addFriend', 200)
    base.Route = route
    base.Pret = function() error('redémarrage') end
    demander('friends')
    base.Pret = pret
end
do
    demander('friends')
    local ancien = attente[#attente]
    id, jeton = 'fivem:691', jeton + 1
    demander('friends')
    local courant = attente[#attente]
    sb:emit('playerDropped')
    sb:advance(1)
    local n = #sb.sent
    ancien(liste('Ancien'))
    courant(liste('Confirmé'))
    assert(#sb.sent == n + 1 and premier().name == 'Confirmé', 'liste reçue après un départ tardif')
    local v = premier().revision
    sb:emit('playerDropped')
    sb:advance(1)
    local avant = retraits
    demander('removeFriend', 1, v)
    assert(retraits == avant + 1, 'révision conservée pour le bon titulaire')
end

do
    -- Après restart gf_stats, un ancien clic doit rester invalide même si le
    -- même propriétaire est revenu et le tri de sa liste a changé.
    local cible
    sb.env.exports.oxmysql.execute = function(_, sql, params, cb)
        assert(sql:find('DELETE'))
        cible = params[2]
        cb({ affectedRows = 1 })
    end
    local amis = {
        {friend_identifier='fivem:444', friend_name='Alice'},
        {friend_identifier='fivem:5002', friend_name='Zoe'},
    }
    local function relancer()
        sb.events, sb.provided = {}, {}
        sb:load('server-data/resources/[sol]/gf_db/visites.lua')
        for _, f in ipairs({'server','social','transactions'}) do
            sb:load('server-data/resources/[sol]/gf_stats/' .. f .. '.lua')
        end
        demander('friends')
        attente[#attente](amis)
        return premier()
    end
    local ancienne = relancer()
    assert(ancienne.online and ancienne.name == 'Joueur 2')
    sb.env.GetPlayers = function() return {'1','3'} end
    local nouvelle = relancer()
    assert(nouvelle.name == 'Alice')
    demander('removeFriend', 1, ancienne.revision)
    assert(cible == nil, 'un ancien clic ne doit pas enlever le nouvel ami à cet index')
    assert(nouvelle.revision ~= ancienne.revision and math.tointeger(nouvelle.revision)
        and nouvelle.revision <= 9007199254740991, 'nouvelle révision exacte dans le navigateur')
    demander('removeFriend', 1, nouvelle.revision)
    assert(cible == 'fivem:444', 'le clic actuel reste accepté après redémarrage')
end

demander('friends')
local avantArret = #sb.sent
base.Session = function() error('gf_db arrêté') end
base.MemeSession = base.Session
attente[#attente](liste('Privé'))
demander('friends')
assert(#sb.sent == avantArret, 'aucune réponse ni erreur de script si gf_db est arrêté')
