local base = (os.getenv('GF_ROOT') or '.') .. '/server-data/resources/[sol]/'
local handlers, pending, timers = {}, {}, {}
local id, membre, jeton = '42', nil, 'initial'
function GetCurrentResourceName() return 'gf_lobby' end
local api = {
    gf_discord = { ProfilMembre = function() return membre end },
    gf_db = dofile('tests/lua/lib/comptes.lua')({}, function()
        return 'fivem:100'..id, jeton, 3007
    end),
}
exports = setmetatable(api, {__call=function(_,name,fn) api[name]=fn end})
function GetPlayerIdentifiers() return {'discord:'..id, 'fivem:100'..id} end
function GetPlayerName() return 'Test' end
function GetResourceState() return 'started' end
function GetConvar() return 'token-test' end
local publications = 0
function TriggerEvent(nom, src)
    assert(nom == 'gf_lobby:profilDisponible' and src == 7)
    publications = publications + 1
end
function AddEventHandler(k,fn) handlers[k]=fn end
function SetTimeout(ms,fn) timers[ms]=fn end
function PerformHttpRequest(url,cb) pending[#pending+1]=cb end
json = { decode = function(v) return v end }
dofile(base..'gf_db/visites.lua')
dofile(base..'gf_lobby/queue.lua')
dofile(base..'gf_lobby/etat.lua')
dofile(base..'gf_lobby/cfx.lua')
dofile(base..'gf_lobby/cfx_serveur.lua')
source = 7
handlers.playerJoining()
assert(#pending==1)
handlers.playerDropped()
id='43'
handlers.playerJoining()
pending[1](200, {id='42',avatar='photoA'})
assert(not api.GetCfxProfile(7), 'un ancien joueur ne doit pas remplacer le nouveau')
pending[2](503)
timers[3000]()
assert(#pending==3)
pending[3](503)
handlers.playerDropped()
id='44'
handlers.playerJoining()
assert(#pending==4, 'une panne isolée ne doit pas bloquer le joueur suivant')
pending[4](200, {id='44',avatar='photoB'})
assert(api.GetCfxProfile(7).avatar:find('photoB'))
handlers.playerDropped()
id='45'
membre={id='45',avatar='photoC'}
handlers.playerJoining()
assert(api.GetCfxProfile(7).avatar:find('photoC') and #pending==4, 'photo membre réutilisée')
assert(publications == 2, 'seuls les deux profils courants sont transmis à l’annuaire')
-- Le propriétaire change avant même le nettoyage de l'adresse moteur.
jeton = 'renouvele'
assert(not api.GetCfxProfile(7), 'le cache ignore une autre visite du même compte')
handlers['gf_db:sessionRouverte'](7, 'fivem:10045', jeton)
assert(api.GetCfxProfile(7).avatar:find('photoC'), 'profil repris par la nouvelle visite')
membre = nil
id = '46'
handlers.playerJoining()
assert(#pending == 5)
jeton = 'apres-attente'
pending[5](200, {id='46',avatar='photoD'})
assert(not api.GetCfxProfile(7), 'pas de photo à la suite d’une ancienne requête Discord')
api.gf_discord.ProfilMembre = function()
    jeton = 'retour-tardif'
    return {id='46',avatar='ancienne'}
end
handlers.playerJoining()
assert(not api.GetCfxProfile(7) and publications == 3, 'visite contrôlée après l’export Discord')
api.gf_db.Session = function() error('session indisponible') end
assert(not api.GetCfxProfile(7), 'aucune lecture en cache sans le registre')
handlers.playerJoining()
assert(#pending == 5, 'aucune requête au nom d’une visite inconnue')

-- Des arrivées simultanées sont réparties entre plusieurs requêtes.
local urls, rappels = {}, {}
api.gf_db = dofile('tests/lua/lib/comptes.lua')({}, function(src)
    return 'fivem:' .. (5000 + src), 'cle-' .. src, 100000 + src
end)
function GetPlayerIdentifiers(src) return { 'fivem:' .. (5000 + src) } end
function PerformHttpRequest(url,cb) urls[#urls+1]=url rappels[#rappels+1]=cb end
function TriggerEvent(nom, src) assert(nom == 'gf_lobby:profilDisponible' and src > 0) end
for i = 1, 107 do source=i handlers.playerJoining() end
timers[1500]()
local vus = {}
assert(#urls==3, 'les 107 comptes doivent tous être consultés par lots de 50 au plus')
json.decode = function(texte)
    local users = {}
    local ids = assert(texte:match('user_ids=(.*)'))
    for valeur in ids:gmatch('%d+') do
        assert(not vus[valeur])
        vus[valeur]=true
        users[#users+1] = { id=tonumber(valeur), username='Profil'..valeur,
            avatar_template='/user_avatar/forum.cfx.re/joueur/{size}/'..valeur..'.png' }
    end
    assert(#users<=50)
    return {users=users}
end
for n=3,1,-1 do rappels[n](200,urls[n]) end
for i = 1,107 do
    local profil = api.GetCfxProfile(i)
    assert(profil and profil.pseudo == 'Profil' .. (5000+i), 'profil Cfx du titulaire ' .. i)
end
print('Photos du lobby vérifiées')
