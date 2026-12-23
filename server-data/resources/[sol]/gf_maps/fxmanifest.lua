fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'gf_maps'
description 'SOL PVP : éditeur de maps en jeu (redzones et zones d\'attaque) + stockage'
version '1.0.0'

ui_page 'html/index.html'

files {
    'html/index.html',
    'html/style.css',
    'html/app.js',
    'html/fonts/saira-condensed-400.woff2',
    'html/fonts/saira-condensed-500.woff2',
    'html/fonts/saira-condensed-800.woff2',
    'html/fonts/sol-display-800-italic.woff2',
    'html/fonts/jetbrains-mono-500.woff2',
    'html/fonts/jetbrains-mono-700.woff2',
    'html/fonts/OFL-saira-condensed.txt',
    'html/fonts/OFL-jetbrains-mono.txt',
}

server_scripts {
    '@gf_core/stockage.lua',
    'validation.lua',
    'server.lua',
}
client_scripts {
    'config.lua',
    'camera.lua',
    'atlas.lua',
    'client.lua',
}

dependencies {
    'gf_core',
    'gf_ui',
}
