local core = {}
local modes = {[1]='lobby',[2]='lobby',[3]='attack'}
local roles = {[1]=true,[3]=true}
local events = {}
local jetons = {}
exports = { gf_db=dofile('tests/lua/lib/visites.lua')({jeton=function(id) return jetons[id] end}), gf_core=core, gf_lobby={ EnRecherche=function() return false end } }
function core:GetMode(id) return modes[id] end
function core:Peut(id) return roles[id] end
function core:SetMode(id,m) assert(id~=3) modes[id]=m return true end
function core:Notify() end
function core:Spawn(id) assert(id~=3) end
function RegisterNetEvent(k,f) events[k]=f end
AddEventHandler=RegisterNetEvent
local serviceClient = {}
function TriggerClientEvent(nom,id,actif)
    if nom == 'gf_admin:enService' then serviceClient[id] = actif ~= false end
end
function GetPlayerRoutingBucket(id) return id==3 and 600001 or 900001 end
function GetPlayerName(id) return tostring(id) end
function GetGameTimer() return demandesTest or 5000 end
function SetRoutingBucketPopulationEnabled() end
function GetCurrentResourceName() return 'gf_admin' end
function TriggerEvent() end
dofile('server-data/resources/[sol]/gf_db/visites.lua')
dofile('server-data/resources/[sol]/gf_admin/droits.lua')
dofile('server-data/resources/[sol]/gf_admin/service.lua')
for id=1,3 do
    source=tostring(id)
    events['gf_admin:service'](true)
end
assert(modes[1]=='staff' and modes[2]=='lobby' and Service.actif(3))
for _, mode in ipairs({'redzone','domination'}) do
    source=3
    local avant=modes[3]
    events['gf_admin:service'](false)
    assert(modes[3]==avant and not Service.actif(3))
    modes[3]=mode
    demandesTest=(demandesTest or 5000)+1500
    events['gf_admin:service'](true)
    assert(Service.actif(3))
end
assert(not Service.convoquer(3,2))
events['gf:modeLeft'](3,'domination')
assert(not Service.actif(3))
modes[2]='domination'
assert(not Service.convoquer(1,2) and modes[2]=='domination')
modes[2]='lobby'
assert(Service.actif(1) and not Service.actif(2))
-- Une confirmation directe sans rôle reste sans effet.
source = 2
demandesTest = 6500
events['gf_admin:service'](true)
assert(modes[2]=='lobby' and not Service.actif(2))
assert(Service.convoquer(1,2))
assert(modes[2]=='staff' and not Service.actif(2))
source=1
events['gf_admin:service'](false)
assert(modes[1]=='lobby' and modes[2]=='lobby')
source = 1
demandesTest = 8000
events['gf_admin:service'](true)
assert(Service.actif(1))
local visite = exports.gf_db.Session
exports.gf_db.Session = function(self, src)
    if src == 1 then return 'fivem:1200', 'reconnexion', 12 end
    return visite(self, src)
end
assert(not Service.actif(1), 'l’adresse moteur du précédent responsable ne donne aucun droit')
exports.gf_db.Session = visite
roles[1] = nil
events['gf_admin:roleRetire'](1)
assert(modes[1]=='lobby' and not Service.actif(1))
roles[1] = true
demandesTest = 10000
local peut = core.Peut
local nouveau
exports.gf_db.Session = function(self, src)
    if src == nouveau then return 'fivem:900000', 'autre-visite', 600 end
    return visite(self, src)
end
function core:Peut(id) nouveau = id return true end
events['gf_admin:service'](true)
assert(modes[1] == 'lobby' and not Service.actif(1), 'la visite a changé pendant le contrôle de droit')
core.Peut, nouveau = peut, nil
demandesTest = 12000
events['gf_admin:service'](true)
assert(Service.actif(1))
function core:Peut() nouveau = 2 return true end
assert(not Service.convoquer(1,2) and modes[2] == 'lobby', 'une convocation ne vise pas le nouvel arrivant')
core.Peut, nouveau = peut, nil
source, demandesTest = 3, 14000
events['gf_admin:service'](true)
assert(Service.actif(3) and serviceClient[3])
nouveau = 3
events['gf_db:sessionRouverte'](3, 'fivem:900000', 'autre-visite')
assert(not Service.actif(3) and modes[3] == 'domination', 'la partie reste en place')
assert(serviceClient[3] == false, 'les raccourcis staff sont révoqués sur le client')
nouveau = nil
assert(Service.convoquer(1,2))
jetons[2] = 'reprise-2'
events['gf_db:sessionRouverte'](2, 'fivem:100002', jetons[2])
assert(not Service.invite(2) and modes[2] == 'lobby', 'une invitation périmée ne retient pas le joueur')
assert(Service.convoquer(1,2))
jetons[1] = 'reprise-1'
events['gf_db:sessionRouverte'](1, 'fivem:100001', jetons[1])
assert(modes[1]=='lobby' and modes[2]=='lobby' and not Service.actif(1))
source, demandesTest = 1, 20000
function core:Peut()
    events['gf_admin:service'](false)
    return true
end
events['gf_admin:service'](true)
assert(not Service.actif(1) and modes[1]=='lobby', 'une prise de service annulée ne réactive pas le service')
core.Peut = peut
nouveau = 1
events['gf_admin:service'](true)
assert(Service.actif(1), 'une autre visite a son propre délai de prise de service')
nouveau = nil
assert(not Service.actif(1), 'le service ne change pas de compte')
print('Zone staff : accès, convocation et retour validés')
