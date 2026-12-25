local F = dofile('tests/lua/lib/fivem.lua')
local comptes = dofile('tests/lua/lib/comptes.lua')
local route, jeton, attente = 'fivem:191', 1, {}
local sb = F.sandbox({resource = 'gf_menu', exports = {
    gf_db = comptes({}, function() return route, tostring(jeton), 347 end),
    gf_stats = { GetPlayerStats = function(_, _, rappel) attente[#attente + 1] = rappel end },
    gf_core = { GetMode = function() return 'lobby' end, Peut = function() return false end },
}, globals = {
    GetPlayers = function() return {'1'} end,
    GetPlayerName = function() return jeton == 1 and 'A' or 'B' end,
    GetResourceState = function() return 'started' end,
    GetConvar = function(_, v) return v end, GetConvarInt = function(_, v) return v end,
} })
sb:load('server-data/resources/[sol]/gf_db/visites.lua')
for _, script in ipairs({'config_serveur', 'menu_state', 'server'}) do
    sb:load('server-data/resources/[sol]/gf_menu/' .. script .. '.lua')
end
sb.now = 20000
local function ouvrir() sb:emit('gf_menu:requestState') end
ouvrir()
sb:emit('playerDropped')
route, jeton = 'fivem:292', 2
sb:emit('playerJoining')
attente[1]({ kills = 99 })
assert(#sb.sent == 0, 'réponse SQL périmée envoyée au remplaçant')
ouvrir()
assert(#attente == 2, 'cache contaminé')
sb:emit('playerDropped')
jeton = 3
sb:emit('playerJoining')
sb:advance(10000)
assert(#sb.sent == 0, 'expiration de la demande envoyée après reconnexion')
ouvrir()
attente[3]({ kills = 3 })
local etat = sb.sent[1].args[1]
assert(etat.stats.kills == 3 and etat.me.name == 'B' and etat.me.id == 347)
sb.env.exports.gf_core.GetMode = function() return 'domination' end
sb:advance(1000)
ouvrir()
assert(#attente == 3 and #sb.sent == 2)
assert(sb.sent[2].args[1].me.modeLabel == 'DOMINATION', 'mode du menu même lors d’une lecture du cache')
-- Un ancien profil public ne doit ni remplacer l'UID ni divulguer sa photo.
sb.env.exports.gf_admin = { GetPublicProfile = function()
    return { uid = 1, nom = 'Ancien', avatar = 'https://forum.cfx.re/user_avatar/forum.cfx.re/ancien/128/1.png' }
end }
sb:advance(1000)
ouvrir()
local me = sb.sent[3].args[1].me
assert(me.id == 347 and me.uid == 347 and me.name == 'B' and not me.avatar, 'UID de la visite seulement')
sb.env.exports.gf_admin.GetPublicProfile = function()
    return { uid = 347, nom = 'B', avatar = 'https://forum.cfx.re/user_avatar/forum.cfx.re/actuel/128/1.png' }
end
sb:advance(1000)
ouvrir()
assert(sb.sent[4].args[1].me.avatar == 'https://forum.cfx.re/user_avatar/forum.cfx.re/actuel/128/1.png', 'profil public à jour')
sb.env.exports.gf_admin.GetPublicProfile = function()
    jeton = 4
    return { uid = 347, nom = 'B', avatar = 'https://forum.cfx.re/user_avatar/forum.cfx.re/perime/128/1.png' }
end
sb:advance(1000)
ouvrir()
assert(#sb.sent == 4, 'réponse abandonnée si la visite change pendant la lecture du profil')
sb.env.GetResourceState = function() return 'stopped' end
sb:advance(1000)
ouvrir()
assert(#sb.sent == 4, 'aucune lecture en cache sans vérification de la visite')
local traces, avant = {}, #attente
sb.env.print = function(v) traces[#traces+1] = v end
sb.env.GetResourceState = function() return 'started' end
sb.env.exports.gf_admin.GetPublicProfile = function() end
sb:advance(1000)
ouvrir()
jeton = 5
ouvrir()
assert(#attente == avant+2, "le délai du menu ne suit pas une route recyclée")
sb:emit('gf_menu:requestState', 'X')
assert(not table.concat(traces):find('id 1'), 'la trace de refus ne contient pas la route')
-- Même visite, deux demandes autorisées, réponses dans l'ordre inverse.
local n = #sb.sent
sb.env.exports.gf_core.GetMode = function() return 'redzone' end
sb:advance(600)
ouvrir()
sb.env.exports.gf_core.GetMode = function() return 'attack' end
sb:advance(600)
ouvrir()
local derniere = #attente
attente[derniere]({ kills = 9 })
attente[derniere - 1]({ kills = 7 })
assert(#sb.sent == n + 1 and sb.sent[#sb.sent].args[1].me.modeLabel == 'ATTAQUE DE ZONE',
    'seule la dernière ouverture actualise le menu')
sb:advance(600)
ouvrir()
assert(#attente == derniere and sb.sent[#sb.sent].args[1].stats.kills == 9,
    'une ancienne lecture ne doit pas écraser le cache de la plus récente')
do
    jeton = 10
    sb:advance(1000)
    ouvrir()
    local retour, avantReponse = attente[#attente], #sb.sent
    sb:emit('playerDropped')
    sb:advance(1)
    retour({kills = 34})
    assert(#sb.sent == avantReponse + 1 and sb.sent[#sb.sent].args[1].stats.kills == 34,
        'lecture du menu conservée après un départ tardif')
    local arrivee = sb.sent[#sb.sent].args[1].me
    local avantNb = #attente
    sb:emit('playerDropped')
    sb:advance(600)
    ouvrir()
    assert(#attente == avantNb and sb.sent[#sb.sent].args[1].me.name == arrivee.name, 'cache du titulaire préservé')
end
-- Réouverture technique du même compte. La durée continue et le
-- nouveau jeton invalide les réponses qui étaient encore en attente.
do
    jeton = 11
    sb:emit('playerJoining')
    sb:advance(3601000)
    ouvrir()
    local ancien, nInitial = attente[#attente], #sb.sent
    jeton = 12
    sb:emit('gf_db:sessionRouverte', 1, route, tostring(jeton))
    ouvrir()
    ancien({kills = 50})
    assert(#sb.sent == nInitial, 'réponse de la visite précédente ignorée')
    attente[#attente]({kills = 41})
    assert(#sb.sent == nInitial + 1 and sb.sent[#sb.sent].args[1].stats.session == '1 h 00',
        'durée conservée pour le compte rouvert')
    assert(sb.sent[#sb.sent].args[1].stats.kills == 41)
end
jeton = 6
sb.env.exports.gf_stats.GetPlayerStats = function() error('SQL fivem:292') end
sb:advance(1000)
ouvrir()
assert(not table.concat(traces):find('fivem:'), 'compte privé en cas de panne')
sb.env.exports.gf_db.Session = function() error('export arrêté') end
sb:advance(1000)
assert(pcall(ouvrir), 'menu silencieux si la session disparaît')
local deconnectes = {}
sb.env.DropPlayer = function(src) deconnectes[#deconnectes+1] = src end
sb:emit('gf_menu:quit', 2)
assert(#deconnectes == 0, 'la déconnexion ne prend aucun paramètre')
sb:emit('gf_menu:quit')
assert(#deconnectes == 1 and deconnectes[1] == 1, 'l’émetteur seul peut quitter pendant la panne du registre')
print('Menu : cache et expiration limités au compte et à la visite')
