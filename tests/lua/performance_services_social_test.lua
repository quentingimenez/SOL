-- Classement, amis et recherche à 100 joueurs. La base fournit les lignes
-- du classement dans l'ordre SQL, y compris les égalités sur tous les scores.
package.path = (os.getenv('GF_ROOT') or '.') .. '/tests/lua/lib/?.lua;' .. package.path
local T, F = require('assert'), require('fivem')
local enLigne, lignes, amis = {}, {}, {}
local requetes, noms, catalogues, parcours = 0, 0, 0, 0
for i = 1, 100 do enLigne[i] = tostring(i) end
local function id(i) return 'fivem:' .. (100000+i) end
for i = 1, 50 do
    lignes[i] = { identifier = id(i), display_name = 'Anonyme', attack_wins = 7, wins = 8, kills = 9, matches = 10 }
end
local sb = F.sandbox({
    resource = 'gf_stats', source = 50,
    globals = {
        GetPlayerIdentifiers = function(src) return { id(src) } end,
        GetPlayerName = function(src) noms = noms + 1 return 'Nom' .. src end,
        GetPlayers = function() parcours = parcours + 1 return enLigne end,
        GetResourceState = function() return 'started' end,
    },
    exports = {
        gf_db = require('comptes')({ Pret = function() return true end }, function(src)
            return id(src), 'visite-'..src, 9000+src
        end),
        gf_core = {
            GetWeaponCatalog = function() catalogues = catalogues + 1 return {} end,
            GetStarterWeapons = function() return {} end,
        },
        oxmysql = {
            query = function(_, sql, _, suite)
                requetes = requetes + 1
                suite(sql:find('gf_friends', 1, true) and amis or lignes)
            end,
            single = function(_, _, params, suite)
                T.equal(params[1], id(50), 'rang du demandeur')
                requetes = requetes + 1
                if lignes[50] and lignes[50].identifier == id(50) then
                    suite({ rang = 50, attack_wins = 7 })
                else
                    suite({ rang = 63, attack_wins = 5 })
                end
            end,
        },
    },
})
sb:load('server-data/resources/[sol]/gf_db/visites.lua')
for _, nom in ipairs({'server', 'social'}) do sb:load('server-data/resources/[sol]/gf_stats/' .. nom .. '.lua') end
local function demander(nom, ...)
    requetes, noms, catalogues, parcours = 0, 0, 0, 0
    sb:advance(300)
    sb.sent = {}
    sb:emit('gf_stats:' .. nom, ...)
    T.equal(#sb.sent, 1, 'une réponse à ' .. nom)
    T.equal(sb.sent[1].args[1], nom, 'type de réponse')
    return sb.sent[1].args[2]
end
local d = demander('leaderboard')
T.equal(requetes, 1, 'demandeur dans le top, pas de second calcul du rang')
T.equal(catalogues, 1, 'un seul catalogue pour le classement complet')
T.equal(noms, 0, 'le nom affiché vient déjà de la base')
T.deepEqual(d.me, { rank = 50, attackWins = 7 }, 'mêmes scores, départage par identifiant')
T.equal(d.top[50].onlineId, 9050, 'présence du demandeur')
T.equal(d.top[1].onlineId, 9001, 'présence du premier')
T.equal(d.top[50].identifier, nil, 'aucun compte envoyé')
lignes[50].identifier = id(200)
d = demander('leaderboard')
T.equal(requetes, 2, 'rang hors top lu en base')
T.deepEqual(d.me, { rank = 63, attackWins = 5 }, 'rang hors top')
T.equal(d.top[50].onlineId, nil, 'joueur hors ligne')
lignes = {}
demander('leaderboard')
T.equal(catalogues, 0, 'classement vide, pas de catalogue')
T.equal(parcours, 0, 'classement vide, pas de recherche de présence')
demander('friends')
T.equal(parcours, 0, 'liste vide, pas de recherche de présence')
amis = {{ friend_identifier = id(13), friend_name = 'Ancien' }, { friend_identifier = id(105), friend_name = 'Absent' }}
local liste = demander('friends')
T.deepEqual(liste, {{name='Nom13',online=true,revision=2}, {name='Absent',online=false,revision=2}}, 'noms et ordre des amis')
T.equal(noms, 1, 'seul le nom de l’ami connecté est nécessaire')
local resultat = demander('search', 'nom13')
T.deepEqual(resultat, {{id=9013,name='Nom13',friend=true}}, 'recherche d’un ami en ligne')
T.finish('Coût du classement et des amis')
