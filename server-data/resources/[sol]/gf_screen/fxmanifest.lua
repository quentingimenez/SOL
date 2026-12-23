fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'gf_screen'
description "SOL PVP : visionnage discret de l'écran d'un joueur par un administrateur"
version '1.0.0'

ui_page 'html/index.html'

shared_scripts { 'config.lua', 'flux.lua' }
client_scripts { 'base64.lua', 'client.lua' }
server_script 'config_serveur.lua'
server_script '@gf_db/visites.lua'
server_script 'server.lua'

dependencies { 'gf_core', 'gf_admin', 'gf_ui' }

files {
    'html/index.html',
    'html/style.css',
    'html/capture.js',
    'html/lecteur.js',
    'html/app.js',
    'html/vendor/three.min.js',
    'html/fonts/saira-condensed-400.woff2',
    'html/fonts/saira-condensed-500.woff2',
    'html/fonts/saira-condensed-800.woff2',
    'html/fonts/sol-display-800-italic.woff2',
    'html/fonts/jetbrains-mono-500.woff2',
    'html/fonts/jetbrains-mono-700.woff2',
    'html/fonts/OFL-saira-condensed.txt',
    'html/fonts/OFL-jetbrains-mono.txt',
}
