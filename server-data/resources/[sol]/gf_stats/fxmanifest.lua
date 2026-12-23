fx_version 'cerulean'
game 'gta5'
server_only 'yes'

name 'gf_stats'
author 'SOL'
description 'Statistiques persistantes des joueurs (kills, morts, parties, victoires) via MariaDB/oxmysql.'
version '1.0.0'

dependency 'oxmysql'
dependency 'gf_db'

mysql_option 'return_callback_errors'

server_scripts {
    '@oxmysql/lib/MySQL.lua',
    '@gf_db/visites.lua',
    '@gf_db/participants.lua',
    'server.lua',
    'social.lua',
    'economie.lua',
    'transactions.lua',
    'trefles.lua',
    'boutique.lua',
}
