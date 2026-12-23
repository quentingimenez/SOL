fx_version 'cerulean'
game 'gta5'
server_only 'yes'
lua54 'yes'

name 'gf_inventory'
description 'Armes possédées et équipées des joueurs'
version '1.0.0'

server_scripts {
    '@oxmysql/lib/MySQL.lua',
    '@gf_db/visites.lua',
    '@gf_core/rate_limit.lua',
    'accessories.lua',
    'coloris.lua',
    'custom.lua',
    'server.lua',
    'dons.lua',
    'garage.lua',
}

dependencies { 'oxmysql', 'gf_db', 'gf_core', 'gf_weapons' }
