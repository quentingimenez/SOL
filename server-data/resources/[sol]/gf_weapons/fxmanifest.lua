fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'gf_weapons'
description 'SOL PVP : armes ajoutées (modèles stream/, réglages data/<ARME>/*.meta), ajoutées par scripts/ajouter_arme.py'
version '1.0.0'

-- Modèles 3D : tout le dossier stream/ est envoyé aux joueurs automatiquement.
-- Réglages : data/<ARME>/*.meta (un dossier par arme, accessoires dans components/).
-- Le catalogue des armes (nom, catégorie, munitions) reste Config.Weapons de gf_core.
-- Motifs plutôt qu'une ligne par fichier : avec des centaines d'armes la liste
-- dépassait la limite de taille d'un fichier Lua (règle A6 de docs/regles-de-code.md).
files {
    'data/index.json',
    'data/**/weaponcomponents.meta',
    'data/GF_VANILLA_60/vanilla60.patch.meta',
    'data/**/weaponarchetypes.meta',
    'data/**/weaponanimations.meta',
    'data/**/pedpersonality.meta',
    'data/**/weapons.meta',
    'data/**/names.json',
}

data_file 'WEAPONCOMPONENTSINFO_FILE' 'data/**/weaponcomponents.meta'
data_file 'WEAPONINFO_FILE_PATCH' 'data/GF_VANILLA_60/vanilla60.patch.meta'
data_file 'WEAPON_METADATA_FILE' 'data/**/weaponarchetypes.meta'
data_file 'WEAPON_ANIMATIONS_FILE' 'data/**/weaponanimations.meta'
data_file 'PED_PERSONALITY_FILE' 'data/**/pedpersonality.meta'
data_file 'WEAPONINFO_FILE' 'data/**/weapons.meta'

client_script 'client.lua'
server_script 'server.lua'
