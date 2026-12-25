fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'gf_redzone'
description 'SOL PVP : Redzone (zones de combat libres, réapparition rapide, classement)'
version '1.0.0'

shared_script 'config.lua'
shared_script 'regles.lua'
server_script '@gf_db/participants.lua'
server_script '@gf_db/visites.lua'
server_script 'config_serveur.lua'
server_script '@gf_core/rate_limit.lua'
server_script 'tableau.lua'
server_script 'apparitions.lua'
server_script 'server.lua'
server_script 'mode.lua'
client_script 'client.lua'

dependencies {
    'gf_core',
    'gf_ui',
    'gf_maps',
}
