fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'gf_admin'
description "SOL PVP : panneau d'administration"
version '1.0.0'

ui_page 'html/index.html'

shared_script 'commands.lua'
server_scripts {
    'config.lua',
    '@oxmysql/lib/MySQL.lua',
    'texte.lua',
    'file_journal.lua',
    'audit.lua',
    '@gf_db/visites.lua',
    'droits.lua',
    'sanctions.lua',
    'panneau.lua',
    'service.lua',
    'annuaire.lua',
    'dons.lua',
    'server.lua',
}
client_scripts { 'demandes.lua', 'client.lua', 'terrasse.lua', 'raccourcis.lua' }

data_file 'DLC_ITYP_REQUEST' 'stream/sol_staff_types_v2.ytyp'

mysql_option 'return_callback_errors'
dependencies { 'oxmysql', 'gf_core', 'gf_ui', 'gf_lobby' }

files {
    'stream/sol_staff_types_v2.ytyp',
    'html/index.html',
    'html/etiquettes.html',
    'html/style.css',
    'html/service.js',
    'html/identite.js',
    'html/staff.js',
    'html/staff.css',
    'html/sol-logo.png',
    'html/app.js',
    'html/don.js',
    'html/trefles.js',
    'html/vehicules.js',
    'html/sanctions.js',
    'html/onglets.js',
    'html/sanctions_ui.js',
    'html/fonts/saira-condensed-400.woff2',
    'html/fonts/saira-condensed-500.woff2',
    'html/fonts/saira-condensed-800.woff2',
    'html/fonts/sol-display-800-italic.woff2',
    'html/fonts/jetbrains-mono-500.woff2',
    'html/fonts/jetbrains-mono-700.woff2',
    'html/fonts/OFL-saira-condensed.txt',
    'html/fonts/OFL-jetbrains-mono.txt',
}
