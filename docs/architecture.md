# Architecture

## Vue d'ensemble

```mermaid
flowchart LR
  J["Joueurs<br/>FiveM"] -->|"30120 TCP/UDP"| S["Conteneur fxserver<br/>FXServer + txAdmin"]
  T["Navigateur<br/>admin"] -->|"40120 TCP<br/>txAdmin"| S
  S -->|"mysql://sol@mariadb"| D[("Conteneur mariadb<br/>volume dbdata")]
  S -->|"dev : bind mount"| V[("server-data/ du dépôt")]
  S -->|"prod : image GHCR"| I[("server-data embarqué<br/>dans l'image")]
  S --- X[("Volume txdata<br/>comptes txAdmin")]
  S --- M[("Volume maps<br/>maps.json")]
```

Le serveur est un empilement de trois choses :

1. une **image Docker** qui contient FXServer (téléchargé depuis Cfx.re), un
   script de démarrage et un **`server-data/` par défaut** (copié dans
   `/opt/fivem/server-data/`, et seuls les dossiers amorcés par l'entrypoint —
   maps, photos des menus, personnalisations de véhicules — dans
   `/opt/fivem/defaults/`) ;
2. le dossier **`server-data/`** : monté depuis le dépôt en développement pour
   modifier `server.cfg` et les ressources Lua sans reconstruire l'image ; en
   production, c'est celui de l'image, et seules les maps sont un volume ;
3. un conteneur **MariaDB** (statistiques, journal des matchs, inventaire,
   journal admin, via `oxmysql`), sans port exposé.

## Trois fichiers Compose

Le socle ne se lance **jamais seul** : il ne déclare ni `build` ni `image` pour
`fxserver`, précisément pour qu'une commande incomplète échoue au lieu de
démarrer une pile ambiguë.

| Fichier | Rôle |
|---|---|
| `docker-compose.yml` | socle commun : services `fxserver` et `mariadb`, réseau, healthchecks, plafonds mémoire, volumes `txdata` et `dbdata` (noms `sol_txdata` / `sol_dbdata`), variables communes |
| `docker-compose.dev.yml` | surcouche développement : build local (contexte `.`, argument `BUILD_SHA` avec repli `dev`) et bind mount `./server-data:/opt/fivem/server-data` ; garde les volumes du socle (un poste créé avant le renommage du projet a encore des volumes `gunfight_*`, voir le [runbook de renommage](runbooks/renommage-sol.md)) |
| `docker-compose.prod.yml` | surcouche production : `image: ${IMAGE_REF:?...}`, `GF_SEED_MAPS: "true"`, volume `maps` monté sur `resources/[sol]/gf_maps/data`, volumes renommés `sol-prod-*`, aucun bind mount de `server-data/` |

| Élément | Développement (socle + dev) | Production (socle + prod) |
|---|---|---|
| Image de `fxserver` | construite localement (`build:`, argument `BUILD_SHA`) | téléchargée depuis GHCR (`IMAGE_REF`) |
| `server-data/` | bind mount du dépôt | fourni par l'image, aucun bind mount |
| Maps | `server-data/resources/[sol]/gf_maps/data/` du dépôt | volume `maps` monté sur ce même chemin |
| `GF_SEED_MAPS` | `"false"` (les maps du dépôt sont déjà là) | `"true"` (amorce `maps.json` si le volume n'en a pas) |
| Volume txAdmin | `sol_txdata` | `sol-prod-txdata` |
| Volume MariaDB | `sol_dbdata` | `sol-prod-dbdata` |
| Volume maps | aucun | `sol-prod-maps` |
| Lancement | `docker compose -f docker-compose.yml -f docker-compose.dev.yml up -d --build` | `docker compose -f docker-compose.yml -f docker-compose.prod.yml pull` puis `docker compose -f docker-compose.yml -f docker-compose.prod.yml up -d` |

Les volumes de production portent des noms distincts : un `up` lancé avec le
mauvais fichier ne peut pas écrire dans la base ou les maps de l'autre
environnement. `start.bat` / `stop.bat` / `status.bat` utilisent toujours
`docker-compose.yml` + `docker-compose.dev.yml`.

## Version du build affichée par le lobby

Le badge du lobby (`BUILD <sha>`) ne code plus aucune version : il affiche le
sha court du commit **réellement construit**, et suit donc l'image déployée.

| Maillon | Fichier | Rôle |
|---|---|---|
| Calcul | `.github/workflows/docker.yml` | étape « Calculer le sha du build » dans les jobs `image` et `smoke` : `cut -c1-7` de `github.sha` |
| Construction | `Dockerfile` | `ARG BUILD_SHA=dev` puis `ENV GF_BUILD_SHA=${BUILD_SHA}` |
| Publication | `docker/entrypoint.sh` | nettoie la valeur et écrit `set gf_build_sha "<sha>"` dans `server-data/secrets.cfg` (repli `dev`) |
| Lecture | `gf_lobby/etat.lua` | `GetConvar('gf_build_sha')` → `state.build` |
| Affichage | `gf_lobby/html/js/app.js` | `applyBuild(next.build)` met le badge à jour |

Le passage par la convar est volontaire : la convar est posée par l'image qui
tourne, donc le badge ne peut pas annoncer plus récent qu'elle. En production,
les ressources viennent **toujours** de l'image. Les répertoires de données
`gf_journal/reprise` (lots en attente), `gf_maps/data` (maps),
`gf_lobby/data` (ancien fichier des personnages), `gf_thumbs/thumbs` (photos des menus) et
`gf_vehicles/custom` (véhicule de base, customs) peuvent être des volumes. Les deux
derniers sont complétés depuis l'image au démarrage (`GF_SEED_DATA`, `cp -Rn` : rien
n'est écrasé). Monter tout `server-data`
depuis un volume (cas rencontré sur Unraid) masque les ressources de l'image :
le code servi devient une copie figée, la convar écrite par l'entrypoint est
ignorée par l'ancien code de `gf_lobby`, et le badge ment. La valeur n'est
lue que par le code de l'image. Hors CI (build local, FXServer lancé à la main)
la valeur est `dev`. Voir [`runbooks/deploiement-unraid.md`](runbooks/deploiement-unraid.md).

En développement, le sha local se transmet au build via l'environnement :
`BUILD_SHA=$(git rev-parse --short HEAD) docker compose -f docker-compose.yml
-f docker-compose.dev.yml build`.

## Amorçage de `maps.json`

En production, `gf_maps/data` est monté depuis le volume `maps`. Docker recopie
le contenu de l'image dans un volume nommé **neuf**, mais un volume créé vide
(volume préparé à la main, déploiement antérieur au volume) peut ne pas contenir
de `maps.json`. Après avoir généré `secrets.cfg`, `docker/entrypoint.sh` vérifie
donc `$DATA/resources/[sol]/gf_maps/data/maps.json`. Si `GF_SEED_MAPS=true`
et que le fichier manque, il copie le modèle de l'image depuis
`/opt/fivem/defaults/resources/[sol]/gf_maps/data/maps.json` et affiche
« maps.json amorcé depuis le modèle de l'image ».

- En développement, `GF_SEED_MAPS` vaut `"false"` : le dossier du dépôt est
  monté, il n'y a rien à amorcer.
- En production, l'amorçage ne remplace **jamais** un `maps.json` existant : une
  mise à jour de l'image ne touche pas aux maps créées en jeu.
- Pour repartir des maps par défaut, il faut vider le volume `maps` (après
  sauvegarde) : le prochain démarrage y recopie le contenu de l'image, donc le
  `maps.json` par défaut.

## Composants

| Fichier | Rôle |
|---|---|
| `Dockerfile` | Debian `bookworm-slim` épinglé par digest, télécharge FXServer épinglé par `.fxserver-version` (la CI passe `FX_URL` et `FX_SHA256` ; le mode `FX_CHANNEL` reste un repli local), vérifie l'empreinte, copie `server-data/` dans `/opt/fivem/server-data/` et seulement les dossiers amorcés par l'entrypoint (maps, photos des menus, personnalisations de véhicules) dans `/opt/fivem/defaults/`, expose 30120/TCP-UDP et 40120/TCP, puis s'exécute en utilisateur non-root `fivem` (uid 10001) |
| `docker-compose.yml` | `name: sol` fige le préfixe des volumes du dev quel que soit le nom du dossier ; deux services : `fxserver` (sans `build` ni `image`, sans `env_file` : les secrets sont montés dans `/run/secrets`, `cap_drop: ALL`, `no-new-privileges`, volume `txdata`, healthcheck HTTP sur `30120/dynamic.json`, plafond mémoire `${FXSERVER_MEMORY_LIMIT:-4g}`) et `mariadb:11.4` épinglée par digest (volume `dbdata`, secrets `_FILE`, `docker/mariadb.cnf`, montage `docker/db/init/` (scripts exécutés seulement sur volume vide ; le schéma vient des migrations de `gf_db`), réseau interne `backend`, plafond mémoire `${MARIADB_MEMORY_LIMIT:-2g}`) ; le serveur attend que la base soit `healthy` |
| `docker-compose.dev.yml` | publie les ports de jeu et de gestion sur la boucle locale uniquement, ajoute `build: .`, le bind mount `./server-data` et conserve l'utilisateur root pour que le montage Windows reste inscriptible |
| `docker-compose.prod.yml` | utilise `${IMAGE_REF}` par digest, monte les quatre secrets, active l'amorçage des maps et renomme les volumes en `sol-prod-*` |
| `docker/entrypoint.sh` | lit les secrets dans `/run/secrets` (repli sur les variables en développement), valide `LICENSE_KEY`, génère `server-data/secrets.cfg` sous `umask 077`, remet le fichier en `chmod 600`, retire les variables secrètes de l'environnement, amorce `maps.json` si demandé, puis lance FXServer |
| `server-data/server.cfg` | endpoints réseau, `exec secrets.cfg`, contrôle des fichiers, confidentialité des adresses et verrous réseau ([ADR 0028](adr/0028-protection-addons.md)), ordre de démarrage des ressources, permissions admin |
| `discord-bot/` | bot Discord (Node.js, discord.js) : bienvenue, tickets avec transcript en MP, giveaways ; service Compose `discord-bot` du profil `discord`, voir [`discord.md`](discord.md) |
| `.env.example` | modèle de configuration, copié en `.env` au premier `start.bat` |

Le fichier `secrets.cfg` est **généré**, jamais édité à la main : il contient la
clé de licence, le nombre de joueurs, le nom du serveur, la chaîne de connexion
MySQL et les identifiants administrateurs.

## Démarrage du conteneur

```text
/run/secrets/*  ──> entrypoint.sh ──> server-data/secrets.cfg ──> FXServer
   (ou .env en dev)                         │
        TXADMIN=true  (défaut)              └─> run.sh  (mode moniteur : txAdmin pilote le serveur)
        TXADMIN=false                       └─> run.sh +set onesync on +exec server.cfg  (démarrage direct, CI)
```

En mode moniteur, **aucun argument** ne doit être ajouté après `run.sh` :
txAdmin plante (SIGSEGV) au démarrage. Le mode direct sert aux tests rapides et
au job Docker de la CI (`TXADMIN=false`).

## Durcissement de l'exploitation

Le « lot 1 » du durcissement verrouille les réglages qui exposent la machine ou
les secrets. Ces invariants sont vérifiés par la classe `InfraDocker` de
`tests/test_depot.py` : les retirer fait échouer la CI.

- **txAdmin n'écoute que sur la boucle locale** : le port est publié en
  `127.0.0.1:40120:40120/tcp`, donc injoignable depuis le réseau, même sur un
  VPS. L'accès distant passe par un tunnel SSH
  (`ssh -L 40120:127.0.0.1:40120 utilisateur@IP_DU_VPS`) ou par un reverse
  proxy TLS (Caddy, nginx).
- **`secrets.cfg` reste privé** : le script tourne sous `umask 077` et le fichier
  est remis en `chmod 600` à chaque démarrage. Une mise à jour ne rend donc pas
  lisible un fichier créé en 644 par une ancienne version.
- **Healthcheck fxserver** : `curl -fsS http://127.0.0.1:30120/dynamic.json`,
  avec 120 s de `start_period` pour le démarrage à froid. En mode moniteur,
  « unhealthy » est attendu tant que l'assistant txAdmin n'est pas terminé.
- **Plafonds mémoire** : 4 Go pour `fxserver`, 2 Go pour `mariadb`,
  surchargeables par `FXSERVER_MEMORY_LIMIT` / `MARIADB_MEMORY_LIMIT` dans
  `.env` (voir `.env.example`).
- **Volumes historiques** : un volume `sol-prod-*` créé avant le passage
  non-root appartient à `root` et FXServer ne peut plus y écrire. La migration
  `chown -R 10001:10001` est décrite dans
  [`docs/runbooks/mise-a-jour.md`](runbooks/mise-a-jour.md).

## Ressources FiveM

`server-data/resources/` contient deux familles de ressources.

### Ressources Cfx.re (`[cfx-default]`)

`mapmanager`, `spawnmanager`, `baseevents` — fournies par Cfx.re, non
modifiées, démarrées avant nos ressources.

### Ressources du jeu (`[sol]`)

| Ressource | Responsabilité | Fichiers |
|---|---|---|
| `gf_db` | migrations MariaDB via `oxmysql`, admission par compte Cfx et [identité en partie](adr/0033-compte-cfx.md) | `server.lua`, `migrations.lua`, `migrations/`, `comptes.lua`, `participants.lua` |
| `gf_journal` | Événements par partie et reprise des lots dans `gf_match_events` et `gf_journal_lots`. Le lecteur `scripts/recalculer_match.py` contrôle les résultats. [ADR 0032](adr/0032-reprise-journal.md) | `journal.lua`, `reprise.lua`, `ecriture.lua`, `server.lua`, volume privé `journal` |
| `gf_thumbs` | photos des menus prises en jeu par un admin à son arrivée au lobby (familles armes, véhicules) | `config_serveur.lua` (serveur), `config.lua` (partagé), `base64.lua`, `@gf_db/visites.lua`, `server.lua`, `client.lua`, `html/`, `thumbs/` |
| `gf_weapons` | armes ajoutées : modèles 3D et fichiers `.meta` par arme, via `scripts/ajouter_arme.py` (puis `scripts/coloris_armes.py` pour regrouper les coloris dans le casier et `/armes`) | `stream/`, `data/<ARME>/`, `client.lua` |
| `gf_vehicles` | véhicules du serveur (`stream/`, `data/<modèle>/`, sons) véhicule de base, menu de custom, liste du pack `carspack` | `config_serveur.lua` (serveur), `config.lua`, `server.lua`, `client.lua`, `html/`, `custom/` |
| `gf_core` | base commune : modes, apparition, armes (catalogue, armes possédées, choix validé côté serveur), morts, anti-tir entre coéquipiers, anti-écrasement en redzone et en attaque, multi-kills | `config.lua` (partagé), `config_serveur.lua` et `config_degats.lua` (serveur), `server.lua`, `ecrasement.lua`, `client.lua` |
| `gf_killcam` | Vidéo VP8 locale avec HUD et heure sur 30 s. À `gf:playerKilled`, transfert du clip WebM par morceaux binaires, archivage en RAM jusqu’à 10 minutes et lecture WebCodecs. Une victime qui coupe la killcam ne reçoit ni clip ni attente. Seul le fondateur peut relire les archives. [ADR 0012](adr/0012-killcam-video-pov.md) et [0026](adr/0026-killcam-binaire.md) | `config_serveur.lua` (serveur), `config.lua` partagé, `enregistrement.lua` pour la capture locale, `capture.lua` pour le transfert et la lecture, `parts.lua`, `debit.lua`, `store.lua`, `server.lua`, `html/` pour la page NUI |
| `gf_ui` | interface NUI : HUD, kill feed, dégâts, annonces, classement, menu de choix des armes ; **pile des calques NUI** : une ressource qui ouvre une page appelle `exports.gf_ui:PushLayer(GetCurrentResourceName())`, puis `PopLayer` à la fermeture, et gf_lobby masque sa page tant qu'un calque est ouvert ; **préférences d'affichage** du joueur (`hitmarker`, `killfeed`, `killcam`), gardées en KVP `gf_ui:prefs` sur le poste, exports `GetPrefs` et `SetPref`, événement local `gf_ui:prefsChanged` ([ADR 0020](adr/0020-preferences-affichage-sur-le-poste.md)) | `html/` (page `ui_page`), `layers.lua` et `prefs.lua` (modules purs), `client.lua` |
| `gf_inventory` | armes possédées et équipées par joueur, casier, accessoires | `accessories.lua`, `server.lua` ; dépend de `oxmysql`, `gf_db`, `gf_core` et `gf_weapons` |
| `gf_lobby` | lobby : création de personnage, profil Cfx.re (photo, pseudo), escouade, invitations, file d'attente, vote de la map d'Attaque, onglets du haut (Inventaire, Caisses, Boutique, Pass de combat, Leaderboard) et icônes Amis / Paramètres (panneau SON, AFFICHAGE, COMMANDES, VISEUR : préférences lues et réglées par `gf_ui`, touches lues dans le jeu) | `config_serveur.lua` (serveur), `config.lua`, `appearance_schema.lua` (partagés), `@gf_db/visites.lua` et `etat.lua` (visites et UID), `escouade.lua`, `queue.lua`, `fichier.lua` et `lancement.lua`, `character_store.lua` + `characters.lua` (personnages en base), `cfx.lua` + `cfx_serveur.lua` (profil Cfx.re), `server.lua`, `appearance.lua`, `backdrop.lua`, `scene.lua`, `weather.lua` (météo et heure fixes, pluie masquée dans la scène), `client.lua`, `hub.lua` (onglets : casier, classement, amis, pass de combat, paramètres), `touches.lua` (module pur : liste des touches), `html/` (dont `js/parametres.js`), `data/` ; dépend de `oxmysql`, `gf_db` et `gf_core` ; appelle `gf_ui` (préférences) et `gf_menu` (viseur) en option |
| `gf_discord` | accès au serveur réservé aux membres du serveur Discord : à la connexion (`playerConnecting`, report), l'identifiant `discord:` est vérifié auprès de l'API Discord avec le jeton du bot ; refus avec le lien d'invitation, accès laissé ouvert si Discord est en panne, admins exemptés ; coupé sans jeton ni serveur configurés. Voir [`discord.md`](discord.md) | `acces.lua` (module pur, `tests/lua/discord_acces_test.lua`), `server.lua` |
| `gf_maps` | éditeur de maps en jeu (`/editor`), liste (`/maps`), stockage `data/maps.json` ; caméra orbitale (cap et inclinaison) dans le module pur `camera.lua`, réglages dans `config.lua` | `html/`, `config.lua`, `camera.lua`, `validation.lua`, `server.lua`, `client.lua` |
| `gf_attack` | mode Attaque de zone : deux équipes, manches en 3 phases (choix des armes, placement, combat), voitures, spectateur sur les alliés | `config_serveur.lua` (serveur), `config.lua`, `chrono.lua`, `rules.lua`, `server.lua`, `client.lua` |
| `gf_redzone` | Zone libre pour 100 joueurs au plus, véhicules, réapparition et podium | `config_serveur.lua`, `config.lua`, `regles.lua` (dégâts partagés entre serveur et client), `tableau.lua` (classement et diffusion), `apparitions.lua` (équipement et retour en jeu), `server.lua`, `client.lua` |
| `gf_nuketown` | Carte de Domination, à recharger uniquement sans joueur connecté | `stream/` |
| `gf_domination` | Domination sur Nuketown, instance par match, trois drapeaux et score côté serveur | `config.lua`, `rules.lua`, `server.lua`, `client.lua` |
| `gf_audit` | audit sans sanction des soins, de la vie, de l'armure, des déplacements et des indices de visée | `config.lua`, `audit.lua`, `position.lua`, `server.lua` (+ `@gf_db/visites.lua`, `@gf_core/validation.lua`, `@gf_core/state_guard.lua`) ; dépend de `gf_core` |
| `gf_stats` | statistiques persistantes (MariaDB via `oxmysql`), export `GetPlayerStats` ; classement par victoires en attaque de zone et liste d'amis du lobby ; trèfles (monnaie du jeu, multiplicateur selon le temps de jeu, caisses) | `server.lua`, `social.lua`, `economie.lua` (règles pures), `trefles.lua` (débit et crédit de trèfles exportés : `GagnerTrefles`, `DepenserTrefles`) |
| `gf_pass` | pass de combat saisonnier (mois civil, ADR 0014) : XP d'éliminations et de parties (`gf:modeKill`, `gf:matchEnded`), 30 paliers, piste gratuite et piste premium (5 000 trèfles), récompenses trèfles, armes et véhicules remises par `gf_stats` et `gf_inventory` | `config.lua`, `regles.lua` (règles pures), `server.lua` ; dépend de `gf_db`, `gf_stats` et `oxmysql` |
| `gf_menu` | menu pause NUI (Échap) remplaçant le frontend natif : profil, règlement, Discord, déconnexion, crosshair personnalisé, ouvrable aussi depuis Paramètres > VISEUR du lobby (`gf_menu:openCrosshair`) | `html/` (page `ui_page`), `config.lua` (client), `config_serveur.lua` et `menu_state.lua` (serveur), `server.lua`, `client.lua`, `crosshair.lua` + `crosshair_regles.lua` (crosshair en jeu, profils en KVP) ; dépend de `gf_core`, `gf_stats` et `gf_ui` (calques) |
| `gf_admin` | panneau d'administration : joueurs, parties, outils ; ouverture par F10 ou depuis le menu Échap, données via `gf_admin:requestData`, actions réussies journalisées dans `gf_admin_log` | `html/` (page `ui_page`), `commands.lua` (liste blanche des commandes, partagé), `config.lua` (serveur), `@oxmysql/lib/MySQL.lua`, `audit.lua` (`LogAction`), `server.lua`, `client.lua` ; dépend de `gf_core`, `gf_db` et `oxmysql` |
| `gf_screen` | écran en direct des joueurs pour les admins (`screen <uid>`), flux VP8 relayé à l'admin autorisé, [transport](adr/0024-ecran-admin-direct.md) et [reprise du direct](adr/0027-fluidite-ecran-admin.md) | `config_serveur.lua` (serveur), `config.lua` et `flux.lua` partagés, `server.lua`, `client.lua`, `html/` (capture et lecture WebCodecs), dépend de `gf_core`, `gf_admin` et `gf_ui` pour le calque de l'observateur |
| `gf_loadscreen` | écran de chargement SOL PVP : fond du toit Vinewood, logo dont le trèfle sort du O et se pose sur le L, barre reliée aux événements de chargement de FiveM (100 % = jeu chargé, connexion en cours), musique avec ESPACE pour couper et curseur de volume à course progressive ; reste affiché jusqu'au spawn (`loadscreen_manual_shutdown`, fermé par `gf_core` et `gf_lobby`) | `html/` (page `loadscreen`), `html/js/chargement.js` (logique pure testée), `html/music/theme.mp3` ; aucune dépendance |
| `gf_testbridge` | passerelle de test NUI en développement uniquement. La commande console `gf_bridge` pilote les pages via leurs commandes ou un aperçu local pour `gf_screen` et rapporte les calques. Démarrage réservé à `gf_dev_testbridge="true"`, hors de `server.cfg` | `guard.lua` (garde du convar), `protocol.lua` (pages, commandes, ligne de rapport), `server.lua`, `client.lua`, dépend de `gf_ui` |

Chaque ressource déclare ses scripts dans `fxmanifest.lua`
(`fx_version 'cerulean'`, `game 'gta5'`, `lua54 'yes'`). Les tests vérifient que
**chaque fichier déclaré existe** : un `client.lua` renommé sans mise à jour du
manifeste casse le démarrage de la ressource.

Ordre de démarrage imposé par `server.cfg` (les dépendances vont dans ce sens) :

```text
mapmanager · spawnmanager · baseevents
oxmysql · gf_db · gf_journal · carspack · gf_thumbs · gf_weapons · gf_vehicles · gf_ui · gf_core · gf_killcam · gf_inventory · gf_lobby · gf_discord · gf_maps · gf_attack · gf_nuketown · gf_domination · gf_redzone · gf_audit · gf_stats · gf_pass · gf_menu · gf_admin · gf_screen · gf_loadscreen
```

La page NUI de `gf_screen` embarque `html/vendor/three.min.js`, une copie
vendorisée de `@citizenfx/three` version 0.100.0 sous licence MIT, dont
l'empreinte SHA-256 est
`87A89AA6EF00A49A674FD26318460F06C6452AA25A213EB529EEFC45CCBE6470`.

Les interfaces NUI sont portées par `gf_ui` (HUD, classement, choix des armes),
par `gf_menu` et par `gf_screen` (écran en direct). `gf_menu` remplace le menu
pause natif : son `client.lua`
bloque le frontend à chaque frame, ouvre `html/index.html` avec Échap et reçoit
l'état construit côté serveur à partir de `gf_stats`. Les callbacks
(`ready`, `close`, `quit`, `openAdmin`) répondent une seule fois à la page ;
`openAdmin` ferme le menu puis ouvre le panneau de `gf_admin` par l'événement
client local `gf_admin:open`. Le protocole est détaillé dans
[`menu-pause.md`](menu-pause.md).

`sessionmanager` et `hardcap` n'existent plus dans les artefacts FXServer
récents : ne pas les remettre dans `server.cfg`.

## Autorité du serveur

Le client ne décide jamais de ce qui compte :

- score, victoires et fin de manche sont calculés par `gf_core`/`gf_*` côté
  serveur ;
- les tirs sur un coéquipier ou un joueur protégé sont annulés côté serveur ;
- chaque mode a son propre **routing bucket** : lobby, Attaque et Redzone ne se
  voient pas ;
- un mode peut avoir un **nombre de places** (`maxPlayers` dans
  `RegisterMode`) : `gf_core` le vérifie dans `setMode`, par où passent toutes
  les entrées (lobby, commande, `setmode` admin). Seule la Redzone en a un
  ([ADR 0016](adr/0016-redzone-100-places.md)).

Toute nouvelle fonctionnalité doit respecter cette séparation : une valeur
envoyée par le client est une *proposition*, jamais une vérité.

## Données

### `gf_maps/data/maps.json`

Fichier unique, versionné, écrit par l'éditeur en jeu. Structure :

```json
{
  "redzone": [
    {
      "id": "redzone_1795564101_8318",
      "name": "TEST",
      "radius": 103.0,
      "center": { "x": 30.58, "y": -290.08, "z": 46.77 },
      "spawns": [{ "x": -113.44, "y": -693.10, "z": 33.82, "h": 340.33 }]
    }
  ],
  "attack": [
    {
      "id": "attack_1795564397_1746",
      "name": "Parking",
      "points": [{ "x": -1036.2, "y": -2708.6, "z": 12.8 }, "…"],
      "attackSpawn": { "x": -961.6, "y": -2431.1, "z": 12.8, "h": 162.4 },
      "defenseSpawn": { "x": -1041.6, "y": -2584.0, "z": 12.6, "h": 267.9 }
    }
  ]
}
```

Les noms sont limités à 40 points de code Unicode et chaque identifiant
est unique. Le serveur valide les coordonnées à la saisie et à la lecture
du fichier. Le contour d'Attaque doit être un polygone simple de 3 à 64
sommets, de surface non nulle dans le plan XY. Les anciennes Redzones sans
garage utilisent leurs points d'apparition.

`gf_maps`, `gf_vehicles` et `gf_thumbs` chargent le module serveur
`@gf_core/stockage.lua` pour vérifier l'écriture avant de publier une
modification. En cas de fichier JSON illisible, corriger la copie du volume
puis recharger la ressource. L'index de `gf_thumbs` ne retient que les PNG
dont la structure et les sommes de contrôle sont valides. Une réponse
antérieure à `gf_thumbs:updated` ne peut plus remettre une photo obsolète
en cache. Voir [ADR 0030](adr/0030-ecriture-ressources.md).

Tant qu'aucune map n'est cochée pour un mode, les zones de secours des
`config_serveur.lua` sont utilisées.

### Base MariaDB

Base `sol`, utilisateur `sol`, réglages InnoDB/`utf8mb4` dans
`docker/mariadb.cnf`. Le jeu utilise désormais cette base : les ressources
`oxmysql` et `gf_stats` enregistrent kills, morts, parties et victoires dans la
table `gf_stats_players`. La table `gf_admin_log` (migration `0005`) reçoit le
journal des actions d'administration réussies, écrit de façon asynchrone par
`gf_admin` via `oxmysql` lorsque `gf_db` est démarrée et prête. La migration
`0006` ajoute `attack_wins` (classement du lobby) à `gf_stats_players` et la
table `gf_friends` (amis, par identifiant). La migration `0007` crée
`gf_trefles` (solde de trèfles par identifiant) et `gf_crate_openings`
(journal des caisses ouvertes). La migration `0013` crée `gf_characters`
(personnages du lobby, une ligne par joueur) et `gf_character_imports` (import
de l'ancien fichier terminé). Les tables
sont créées et mises à jour par les migrations de `gf_db` au démarrage de
FXServer, même sur une base existante ; `gf_schema_version` y enregistre la
version et la somme de chaque migration appliquée. La chaîne
`mysql_connection_string` est générée dans `secrets.cfg`.
Le volume `gf_lobby/data` (`characters`) ne garde que l'ancien fichier des
personnages : source de l'import, puis secours
([ADR 0017](adr/0017-personnages-en-base.md)).

### Sauvegarde et restauration

`scripts/sauvegarder.sh` publie dans `backups/<horodatage>/` le dump MariaDB,
txAdmin, les cartes, les anciennes fiches de personnages, les photos et
personnalisations des véhicules et, si le bot est actif, son état Discord.
Un manifeste couvre toutes les archives et leur déclaration de format.
La rétention sélectionne les lots reconnus et vérifiés sur 14 jours et
4 semaines distincts et garde le dernier lot avec Discord.
La [restauration](runbooks/restauration.md) passe
par une extraction séparée, un import SQL isolé, une copie contrôlée des
volumes et une lecture du schéma publié par `gf_db`. La bascule réelle
requiert l'arrêt du jeu et du bot.

## Intégration continue

| Workflow | Déclencheur | Rôle |
|---|---|---|
| `.github/workflows/qualite.yml` | PR, envoi sur `main` | vérifications statiques + tests de cohérence (voir [`qualite.md`](qualite.md)) |
| `.github/workflows/docker.yml` | PR, envoi sur `main`, tags `v*` | construit l'image, la publie sur GHCR (hors PR), puis teste un démarrage réel des ressources, **y compris sur les PR** |

Sur une pull request, le job `smoke` construit l'image localement (sans envoi au
registre) et la démarre ; sur `main` et les tags, il télécharge l'image publiée.
Le test utilise le secret dédié `CFX_LICENSE_KEY` : sans lui, il affiche une
note et saute le démarrage sans échouer.

Les quatre checks (`Qualité du dépôt`, `Sécurité de l'historique`,
`Construire et publier l'image`, `Vérifier le démarrage des ressources`) sont
déclarés **bloquants** par le ruleset « Protection de main » : voir
[`protection-branche.md`](protection-branche.md).

Les actions GitHub sont épinglées par SHA de commit et les images par digest
(Dockerfile, MariaDB, images de base). `.github/dependabot.yml` propose chaque
semaine les mises à jour des actions et des images ; MariaDB ≥ 11.5 est ignorée
pour garder les changements de version manuels.

## Limites connues

- La logique Lua a des tests unitaires dans `tests/lua/`, lancés par
  `scripts/verifier.sh` dans l'image de vérification : les règles de manche
  (`gf_attack/rules.lua`), la file du lobby, les modules purs de `gf_core`,
  le panneau admin, la killcam, le journal, l'inventaire, les photos. Le code
  client reste peu couvert ; la carte de couverture et les niveaux de test
  exigés sont dans [`methode/strategie-de-test.md`](methode/strategie-de-test.md).
- Les liens entre ressources (exports, événements, state bags) sont
  décrits par les `contrat.json` de chaque ressource et vérifiés par
  `tests/test_contrats.py` ; la vue d'ensemble générée est
  [`contrats.md`](contrats.md).
- Le test de démarrage nécessite le secret `CFX_LICENSE_KEY` ; sans lui (PR de
  fork ou de Dependabot), le job reste vert mais le démarrage n'est pas testé.
  Les autres vérifications restent bloquantes.
- Le serveur tourne avec `sv_scriptHookAllowed 0` : aucune ressource cliente
  non signée n'est chargée.
- Ce que le serveur décide, ce que le client applique encore et ce qui reste
  ouvert avant une ouverture au grand public : [`anti-triche.md`](anti-triche.md).
