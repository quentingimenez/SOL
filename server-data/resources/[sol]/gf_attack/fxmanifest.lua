fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'gf_attack'
description 'SOL PVP : Attaque de zone (2 équipes, attaque / défense, dernière équipe en vie)'
version '1.0.0'

shared_script 'config.lua'
server_script '@gf_db/participants.lua'
server_script 'config_serveur.lua'
server_script 'chrono.lua'
server_script 'rules.lua'
server_script 'bilan.lua'
server_script 'visites.lua'
server_script 'livraisons.lua'
server_script 'radio_server.lua'
server_script 'server.lua'
client_script 'radio_client.lua'
server_script 'mode.lua'
client_script 'client.lua'

dependencies {
    'gf_core',
    'gf_ui',
    'gf_maps',
}
