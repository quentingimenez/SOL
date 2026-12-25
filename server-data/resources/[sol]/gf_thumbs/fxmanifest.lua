fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'gf_thumbs'
description 'SOL PVP : photos (miniatures) générées en jeu à partir des modèles 3D (/thumbs), pour tous les menus'
version '1.0.0'
dependency 'gf_core'

-- Page invisible qui capture l'image du jeu (studio photo)
ui_page 'html/index.html'

files {
    'html/index.html',
    'html/capture.js',
    -- Photos présentes au démarrage : téléchargées une fois avec la ressource et
    -- gardées dans le cache du jeu ; les menus les affichent sans attendre le serveur.
    'thumbs/**/*.png',
}

shared_scripts { 'config.lua', 'index.lua' }
server_scripts {
    '@gf_db/visites.lua',
    'config_serveur.lua',
    '@gf_core/rate_limit.lua',
    '@gf_core/stockage.lua',
    'base64.lua',
    'server.lua',
}
client_scripts { '@gf_core/crash_marker.lua', 'client.lua' }
