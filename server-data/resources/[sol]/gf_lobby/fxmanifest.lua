fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'gf_lobby'
description 'Lobby statique SOL PVP : personnage, escouade et selection de mode'
author 'SOL PVP'
version '1.1.0'

shared_script 'config.lua'
shared_script 'appearance_schema.lua'

client_scripts {
  'appearance.lua',
  'backdrop.lua',
  'scene.lua',
  'weather.lua',
  'client.lua',
  'maintien.lua',
  'file_client.lua',
  'match_client.lua',
  'touches.lua',
  'hub.lua',
}

-- Les erreurs SQL arrivent à la fonction de retour (characters.lua).
mysql_option 'return_callback_errors'

server_scripts {
    'config_serveur.lua',
  '@oxmysql/lib/MySQL.lua',
  'queue.lua',
  'diffusion.lua',
  '@gf_db/visites.lua',
  'etat.lua',
  'character_store.lua',
  'characters.lua',
  'cfx.lua',
  'cfx_serveur.lua',
  'fichier.lua',
  'escouade.lua',
  'lancement.lua',
  'server.lua',
}

ui_page 'html/index.html'

files {
  'html/index.html',
  'html/css/base.css',
  'html/css/modes.css',
  'html/css/squad.css',
  'html/css/creator.css',
  'html/css/customization.css',
  'html/css/hub.css',
  'html/css/economy.css',
  'html/css/pass.css',
  'html/css/boutique.css',
  'html/css/finitions.css',
  'html/css/parametres.css',
  'html/css/pages.css',
  'html/css/home.css',
  'html/css/match.css',
  'html/js/match.js',
  'html/img/zones/*',
  'html/img/zones/nuketown.png',
  'html/img/sol-logo.png',
  'html/img/trefle.png',
  'html/img/modes.png',
  'html/js/nui.js',
  'html/js/avatar.js',
  'html/js/file.js',
  'html/js/app.js',
  'html/js/places.js',
  'html/js/modes.js',
  'html/js/votes.js',
  'html/js/squad.js',
  'html/js/nombres.js',
  'html/js/creator.js',
  'html/js/customization.js',
  'html/js/hub.js',
  'html/js/profile.js',
  'html/js/trefle.js',
  'html/js/coin.js',
  'html/js/economy.js',
  'html/js/crates.js',
  'html/js/pass.js',
  'html/js/boutique.js',
  'html/js/musique.js',
  'html/js/parametres.js',
  -- Musique du lobby : html/audio/lobby.mp3, hors Git (droits d auteur, pas d apostrophe ici : le test lit les chaines entre apostrophes) ;
  -- .gitkeep garde le dossier et le motif valides sans morceau.
  'html/audio/*',
  'html/data/tattoos.json',
  -- Polices embarquées : aucun CDN (règle N3).
  'html/fonts/saira-condensed-400.woff2',
  'html/fonts/saira-condensed-500.woff2',
  'html/fonts/saira-condensed-800.woff2',
  'html/fonts/sol-display-800-italic.woff2',
  'html/fonts/jetbrains-mono-500.woff2',
  'html/fonts/jetbrains-mono-700.woff2',
  'html/fonts/OFL-saira-condensed.txt',
  'html/fonts/OFL-jetbrains-mono.txt',
  -- Image du fond de scène, chargée par CreateRuntimeTextureFromImage (client.lua).
  'img/backdrop.jpg',
  'html/img/caisse-armes.png',
  'html/img/caisse-voitures.png',
}

dependencies {
  'oxmysql',
  'gf_core',
}
