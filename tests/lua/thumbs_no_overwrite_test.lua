-- Une photo PNG valide parmi les fichiers serveur ne doit jamais être
-- remplacée par une prise automatique concurrente. Le mode manuel le permet.
local T = dofile('tests/lua/lib/assert.lua')
local serveur = dofile('tests/lua/lib/stockage.lua')
local path = 'thumbs/weapons/WEAPON_TEST.png'
local code = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII='
local files = {}
local sb,d = serveur('gf_thumbs',files)
local photo = assert(sb.env.Base64.decode(code))
local function enregistrer(automatique)
    sb:emit('gf_thumbs:save','weapons','WEAPON_TEST','data:image/png;base64,'..code,automatique)
end

files[path]=photo
enregistrer(true)
T.check(d.ecritures==0 and d:compter('gf_thumbs:updated')==1,'photo existante conservée')
files[path]=nil
enregistrer(true)
T.equal(d.ecritures,1,'nouvelle photo automatique enregistrée')
T.check(files[path]==photo,'photo automatique complète')
files[path]=photo
enregistrer(false)
T.equal(d.ecritures,2,'photo manuelle remplaçable')
T.equal(d.actions,1,'action manuelle confirmée')
T.finish('Photos')
