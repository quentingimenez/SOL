fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'gf_killcam'
description "SOL PVP : killcam, la victime revoit la vraie vidéo de l'écran de son tueur"
version '1.0.0'

shared_scripts {
    'config.lua',
    'parts.lua',
    'debit.lua',
}

client_scripts {
    'enregistrement.lua',
    'capture.lua',
}

server_scripts {
    'config_serveur.lua',
    'store.lua',
    '@gf_db/visites.lua',
    'server.lua',
}

ui_page 'html/index.html'

files {
    'html/index.html',
    'html/style.css',
    'html/fonts/saira-condensed-400.woff2',
    'html/fonts/saira-condensed-500.woff2',
    'html/fonts/saira-condensed-800.woff2',
    'html/fonts/sol-display-800-italic.woff2',
    'html/fonts/jetbrains-mono-700.woff2',
    'html/fonts/OFL-saira-condensed.txt',
    'html/fonts/OFL-jetbrains-mono.txt',
    'html/ring.js',
    'html/webm.js',
    'html/support.js',
    'html/cadence.js',
    'html/nettoyage.js',
    'html/hud_etat.js',
    'html/hud_formes.js',
    'html/hud_panneaux.js',
    'html/hud_dessin.js',
    'html/timecode.js',
    'html/photos.js',
    'html/incrustation.js',
    'html/demux.js',
    'html/lecteur.js',
    'html/capture.js',
    'html/liste_admin.js',
    'html/app.js',
    'html/vendor/three.min.js',
    'html/vendor/LICENSE-three.txt',
}

dependencies {
    'gf_core',
    'gf_ui',
}
