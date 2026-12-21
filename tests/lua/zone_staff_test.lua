local core = {}
local modes = {[1]='lobby',[2]='lobby',[3]='attack'}
local roles = {[1]=true,[3]=true}
local events = {}
exports = { gf_core=core, gf_lobby={ EnRecherche=function() return false end } }
function core:GetMode(id) return modes[id] end
function core:Peut(id) return roles[id] end
function core:SetMode(id,m) modes[id]=m return true end
function core:Notify() end
function core:Spawn() end
function RegisterNetEvent(k,f) events[k]=f end
AddEventHandler=RegisterNetEvent
function TriggerClientEvent() end
function GetPlayerRoutingBucket() return 900001 end
function GetPlayerName(id) return tostring(id) end
function GetGameTimer() return demandesTest or 5000 end
function SetRoutingBucketPopulationEnabled() end
function GetCurrentResourceName() return 'gf_admin' end
function TriggerEvent() end
dofile('server-data/resources/[sol]/gf_admin/service.lua')
for id=1,3 do
    source=tostring(id)
    events['gf_admin:service'](true)
end
assert(modes[1]=='staff' and modes[2]=='lobby' and modes[3]=='attack')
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
roles[1] = nil
events['gf_admin:roleRetire'](1)
assert(modes[1]=='lobby' and not Service.actif(1))
print('Zone staff : accès, convocation et retour validés')
