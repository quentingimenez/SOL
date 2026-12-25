fx_version 'cerulean'
game 'gta5'
lua54 'yes'
name 'gf_domination'
description 'SOL PVP • Domination'
version '1.0.0'
dependency 'gf_core'
dependency 'gf_nuketown'
shared_script 'config.lua'
server_scripts {'@gf_db/participants.lua','rules.lua','server.lua'}
client_scripts {'client.lua','survey.lua'}
ui_page 'html/index.html'
files {'html/index.html','html/hud.css','html/hud.js','html/*.woff2'}
