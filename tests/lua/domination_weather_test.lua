local hooks,sky,rain,loop={},nil,-1,nil
local env=setmetatable({
    RegisterNetEvent=function(k,f) hooks[k]=f end,
    AddEventHandler=function(k,f) hooks[k]=f end,
    CreateThread=function(f) loop=coroutine.wrap(f) end, Wait=coroutine.yield,
    SetOverrideWeather=function(w) sky=w end, ClearOverrideWeather=function() sky=nil end,
    SetRainLevel=function(v) rain=v end, SendNUIMessage=function() end,
    GetCurrentResourceName=function() return 'gf_domination' end
},{__index=_G})
assert(loadfile((os.getenv('GF_ROOT') or '.')..'/server-data/resources/[sol]/gf_domination/client.lua','t',env))()
local mode=hooks['gf_core:modeChanged']
mode('attack')
assert(not sky and rain==-1)
mode('domination')
assert(sky=='EXTRASUNNY' and rain==0)
sky=nil
loop()
assert(sky=='EXTRASUNNY')
mode('lobby')
assert(not sky and rain==-1)
sky='CLEAR'
loop()
assert(sky=='CLEAR')
mode('domination')
hooks.onResourceStop('gf_domination')
assert(not sky and rain==-1)
print('Météo Domination : entrée, réapplication, sortie et arrêt vérifiés')
