fx_version 'cerulean'
game 'gta5'
server_only 'yes'
lua54 'yes'

name 'gf_audit'
author 'SOL'
description 'Audit passif côté serveur des déplacements, de la vie et de l\'armure : journalise les anomalies, sans sanction.'
version '1.0.0'

dependency 'gf_core'

server_scripts {
    '@gf_db/visites.lua',
    '@gf_core/validation.lua',
    '@gf_core/state_guard.lua',
    'audit.lua',
    'position.lua',
    'config.lua',
    'server.lua',
}
