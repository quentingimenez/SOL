fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'gf_menu'
description 'SOL PVP : menu pause personnalisé (remplace le menu pause de GTA V)'
version '1.0.0'

ui_page 'html/index.html'

client_script 'config.lua'
server_script 'config_serveur.lua'
server_script 'menu_state.lua'
server_script '@gf_db/visites.lua'
server_script 'server.lua'
client_scripts {
    'crosshair_regles.lua',
    'crosshair.lua',
    'client.lua',
}

dependencies {
    'gf_core',
    'gf_ui',
}

files {
    'html/index.html',
    'html/css/menu.css',
    'html/css/crosshair.css',
    'html/js/nui.js',
    'html/js/nav.js',
    'html/js/app.js',
    'html/js/catalogue.js',
    'html/js/partie.js',
    'html/js/profil.js',
    'html/js/crosshair_geo.js',
    'html/js/crosshair.js',
    'html/data/coloris.json',
    'html/img/sol-logo.png',
    'html/fonts/saira-condensed-400.woff2',
    'html/fonts/saira-condensed-500.woff2',
    'html/fonts/saira-condensed-800.woff2',
    'html/fonts/sol-display-800-italic.woff2',
    'html/fonts/jetbrains-mono-500.woff2',
    'html/fonts/jetbrains-mono-700.woff2',
    'html/fonts/OFL-saira-condensed.txt',
    'html/fonts/OFL-jetbrains-mono.txt',
}
