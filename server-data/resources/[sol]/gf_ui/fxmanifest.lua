fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'gf_ui'
description 'SOL PVP : interface (HUD, kill feed, annonces, classement)'
version '1.0.0'

ui_page 'html/index.html'

files {
    'html/index.html',
    'html/style.css',
    'html/weapon-data.js',
    'html/weapon-card.js',
    'html/hudfmt.js',
    'html/loadout.js',
    'html/scoreboard.js',
    'html/combat-audio.js',
    'html/radio.js',
    'html/mic.svg',
    'html/app.js',
    'html/hitmarker.wav',
    'html/fonts/saira-condensed-400.woff2',
    'html/fonts/saira-condensed-500.woff2',
    'html/fonts/saira-condensed-800.woff2',
    'html/fonts/sol-display-800-italic.woff2',
    'html/fonts/jetbrains-mono-500.woff2',
    'html/fonts/jetbrains-mono-700.woff2',
    'html/fonts/OFL-saira-condensed.txt',
    'html/fonts/OFL-jetbrains-mono.txt',
}

client_scripts {
    'layers.lua',
    'prefs.lua',
    'reload.lua',
    'client.lua',
}
