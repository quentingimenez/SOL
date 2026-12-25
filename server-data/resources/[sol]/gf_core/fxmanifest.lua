fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'gf_core'
description 'SOL PVP : base commune (modes, spawn, armes, morts, anti friendly-fire)'
version '1.0.0'

shared_script 'config.lua'
server_script 'config_serveur.lua'
server_script 'config_degats.lua'
server_script 'validation.lua'
server_script 'rate_limit.lua'
server_script 'shot_validation.lua'
-- Droits et bans : règles pures d'abord, puis le serveur (rôles en base, bans).
-- Le MySQL de oxmysql sert aux lectures synchrones de Peut() et aux écritures.
server_script '@oxmysql/lib/MySQL.lua'
server_script 'droits.lua'
server_script 'bans_pur.lua'
server_script '@gf_db/visites.lua'
server_script 'roles.lua'
server_script 'joueurs.lua'
server_script 'bans.lua'
server_script 'victimes.lua'
-- Le garde des state bags doit être chargé avant server.lua : le handler de
-- changement d'état y est enregistré et s'appuie sur les tables du serveur.
server_script 'state_guard.lua'
-- Garde réseau (SEC-06) : s'appuie sur shot_validation.lua et state_guard.lua.
server_script 'net_guard.lua'
server_script 'server_net_guard.lua'
-- Le registre des modes est pur (aucune native) ; server_modes.lua l'instancie
-- et reçoit les enregistrements. Les deux précèdent server.lua.
server_script 'modes.lua'
server_script 'server_modes.lua'
-- Rejeu d'une apparition ratée : règle pure, puis sa coque serveur.
server_script 'apparition.lua'
server_script 'server_apparition.lua'
server_script 'server_armes.lua'
-- Départ en combat (SEC-21, ADR 0019) : règle pure, avant server.lua.
server_script 'depart_combat.lua'
server_script 'server.lua'
client_script 'daylight.lua'
client_script 'obstacle_client.lua'
client_scripts { 'crash_marker.lua', 'ecrasement.lua', 'vehicule_mode.lua', 'chute.lua', 'client.lua' }

dependencies {
    'baseevents',
    'gf_ui',
    'oxmysql',
}
