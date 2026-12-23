fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'gf_vehicles'
description 'SOL PVP : véhicules du serveur, voitures du pack carspack, véhicule de base et menu de custom'
version '1.3.0'

-- Modèles 3D et pièces : tout le dossier stream/ est envoyé aux joueurs automatiquement.
-- Réglages : data/<modèle>/*.meta (un dossier par véhicule, listé dans Config.Vehicles).
--  - Bravado Bison XL Hellfire (pack « cfx-gomstyling-gstbisxl3 ») : « gstbisxl3 »,
--    pièces de carrosserie gstbisxl2_*.yft, son moteur « lg247hemi57 ».
--  - Jeep Trackhawk (pack « keyhawk ») : « keyhawk », utilise le son du Bison.
ui_page 'html/index.html'

files {
    'data/gstbisxl3/vehicles.meta',
    'data/gstbisxl3/handling.meta',
    'data/gstbisxl3/carvariations.meta',
    'data/gstbisxl3/carcols.meta',
    'data/keyhawk/vehicles.meta',
    'data/keyhawk/handling.meta',
    'data/keyhawk/carvariations.meta',
    'audioconfig/lg247hemi57_game.dat151.rel',
    'audioconfig/lg247hemi57_sounds.dat54.rel',
    'sfx/dlc_lg247hemi57/lg247hemi57.awc',
    'sfx/dlc_lg247hemi57/lg247hemi57_npc.awc',
    'data/gbbisonhf/carcols.meta',
    'data/gbbisonhf/carvariations.meta',
    'data/gbbisonhf/handling.meta',
    'data/gbbisonhf/vehicles.meta',
    'data/gbbisonhf/names.json',
    'data/astronmans/carcols.meta',
    'data/astronmans/carvariations.meta',
    'data/astronmans/handling.meta',
    'data/astronmans/vehicles.meta',
    'html/index.html',
    'html/style.css',
    'html/app.js',
    'html/fonts/saira-condensed-400.woff2',
    'html/fonts/saira-condensed-500.woff2',
    'html/fonts/saira-condensed-800.woff2',
    'html/fonts/sol-display-800-italic.woff2',
    'html/fonts/jetbrains-mono-500.woff2',
    'html/fonts/jetbrains-mono-700.woff2',
    'html/fonts/OFL-saira-condensed.txt',
    'html/fonts/OFL-jetbrains-mono.txt',
}

data_file 'HANDLING_FILE' 'data/**/handling.meta'
data_file 'VEHICLE_METADATA_FILE' 'data/**/vehicles.meta'
data_file 'CARCOLS_FILE' 'data/**/carcols.meta'
data_file 'VEHICLE_VARIATION_FILE' 'data/**/carvariations.meta'
data_file 'AUDIO_GAMEDATA' 'audioconfig/lg247hemi57_game.dat'
data_file 'AUDIO_SOUNDDATA' 'audioconfig/lg247hemi57_sounds.dat'
data_file 'AUDIO_WAVEPACK' 'sfx/dlc_lg247hemi57'

dependencies {
    'gf_core',
    'gf_ui',
}

shared_script 'config.lua'
server_script 'config_serveur.lua'
server_script '@gf_core/stockage.lua'
server_script 'server.lua'
client_script 'client.lua'
