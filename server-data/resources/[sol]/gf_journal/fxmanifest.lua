fx_version 'cerulean'
game 'gta5'
server_only 'yes'
lua54 'yes'

name 'gf_journal'
author 'SOL'
description 'Journal des événements de match, écrit par lots dans MariaDB via oxmysql.'
version '1.0.0'

dependencies {
    'oxmysql',
    'gf_db',
}

server_scripts {
    '@oxmysql/lib/MySQL.lua',
    '@gf_db/participants.lua',
    'journal.lua',
    'reprise.lua',
    'ecriture.lua',
    'server.lua',
}
