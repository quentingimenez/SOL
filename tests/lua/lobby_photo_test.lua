local base = (os.getenv('GF_ROOT') or '.') .. '/server-data/resources/[sol]/'
local handlers, pending, timers = {}, {}, {}
local id, membre = '42', nil
GfLobbyEtat = { Cfx={}, findParty=function() end, sendState=function() end, log=function() end }
local api = { gf_discord = { ProfilMembre = function() return membre end } }
exports = setmetatable(api, {__call=function(_,name,fn) api[name]=fn end})
function GetPlayerIdentifiers() return {'discord:'..id} end
function GetPlayerName() return 'Test' end
function GetResourceState() return 'started' end
function GetConvar() return 'token-test' end
function AddEventHandler(k,fn) handlers[k]=fn end
function SetTimeout(ms,fn) timers[ms]=fn end
function PerformHttpRequest(url,cb) pending[#pending+1]=cb end
json = { decode = function(v) return v end }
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
print('Photos du lobby vérifiées')
