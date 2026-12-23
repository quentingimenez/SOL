fx_version 'cerulean'
game 'gta5'
server_only 'yes'

name 'gf_pass'
author 'SOL'
description 'Pass de combat v1 : XP de kills et de parties, paliers, piste premium et récompenses saisonnières (ADR 0014).'
version '1.0.0'

dependency 'oxmysql'
dependency 'gf_db'
dependency 'gf_core'
dependency 'gf_stats'

mysql_option 'return_callback_errors'

server_scripts {
    '@oxmysql/lib/MySQL.lua',
    '@gf_db/visites.lua',
    '@gf_db/participants.lua',
    '@gf_stats/transactions.lua',
    'config.lua',
    'regles.lua',
    'server.lua',
}
