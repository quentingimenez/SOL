# Installer et lancer le serveur en local

Guide pas à pas pour faire tourner le serveur sur un PC Windows avec Docker
Desktop, du premier démarrage aux réglages. Les règles du jeu et les
commandes sont dans [jouer.md](jouer.md), les accès détaillés et les
scénarios de test dans [debug-test.md](debug-test.md), la mise en ligne sur
un VPS dans [mise-en-ligne.md](mise-en-ligne.md). En cas de blocage :
[depannage.md](depannage.md).

## Ce qu'il te faut (une seule fois)

1. **GTA V** sur PC + **FiveM** installé (https://fivem.net).
2. Un compte **Cfx.re** (https://forum.cfx.re).
3. Une **clé de licence serveur** : https://portal.cfx.re → *Server Registration Keys* → crée une clé.
   Garde-la secrète.
4. **Docker Desktop** pour Windows : https://www.docker.com/products/docker-desktop/
   - Pendant l'installation, laisse **« Use WSL 2 »** coché.
   - Redémarre le PC, puis lance Docker Desktop et attends que l'icône baleine soit verte.

> **Plus de 48 joueurs ?** La clé gratuite est limitée à 48 places. Pour 64 joueurs ou plus,
> il faut un abonnement *Element Club* Cfx.re (via https://portal.cfx.re) lié à ton compte.
> Le nombre de places est aussi plafonné par ce que couvre ton abonnement : le défaut du dépôt
> est `MAX_PLAYERS=48`. Si FiveM refuse la valeur demandée, baisse `MAX_PLAYERS` dans le fichier
> `.env` à la valeur autorisée.
> Une clé peut être **révoquée à tout moment** si elle circule : ne la mets jamais dans un dépôt,
> une capture d'écran ou un message.

## Premier démarrage

1. Double-clique sur **`start.bat`**.
   La première fois, il crée le fichier **`.env`** et l'ouvre dans le Bloc-notes.
2. Dans `.env`, remplace `change_moi` après `LICENSE_KEY=` par ta clé. Change aussi
   les deux mots de passe `MARIADB_...` (sans caractères `@ : / ? #`). Enregistre et ferme.
3. Double-clique à nouveau sur **`start.bat`**. La première fois, Docker télécharge et
   construit tout (quelques minutes). Les journaux du serveur s'affichent ensuite.
   Quand tu vois `Started resource gf_redzone`, c'est prêt.
4. Lance FiveM, appuie sur **F8** et tape :
   ```
   connect 127.0.0.1:30120
   ```
5. À la première connexion, crée ton personnage (nom, genre, apparence) : tu arrives
   ensuite dans le lobby. Les connexions suivantes ouvrent directement le lobby.

Pour connaître l'état du serveur à tout moment : double-clic sur **`status.bat`**
(conteneurs, santé de la base, dernières lignes de journal).

`start.bat`, `stop.bat` et `status.bat` combinent déjà le socle et la surcouche
de développement. Pour piloter Docker à la main, garde toujours **les deux**
fichiers (le socle seul ne définit ni image ni build et ne peut pas démarrer) :

```
docker compose -f docker-compose.yml -f docker-compose.dev.yml up -d --build
docker compose -f docker-compose.yml -f docker-compose.dev.yml logs -f fxserver
docker compose -f docker-compose.yml -f docker-compose.dev.yml down
```

## Devenir administrateur

1. Connecte ton compte Cfx.re à FiveM et rejoins le serveur. Dans la console
   F8 de ton jeu, saisis `whoami`. La réponse est personnelle. Les journaux
   ordinaires ne contiennent plus la liste des identifiants.
2. Recopie la valeur complète commençant par `fivem:` dans ton fichier local
   `.env`. Exemple fictif
   ```
   ADMIN_IDENTIFIERS=fivem:1234567
   ```
   (plusieurs admins : séparés par des virgules)
3. Relance `start.bat`.

## Panneau web txAdmin

txAdmin est **le lanceur** du serveur : au démarrage, FXServer se met en « mode moniteur »,
txAdmin ouvre son panneau web sur le port 40120, puis lance lui-même le serveur de jeu. C'est
le fonctionnement normal de FiveM (le même que sous Windows), il n'y a rien à installer.

1. Ouvre **http://127.0.0.1:40120** (`localhost` peut viser l'IPv6 sur Windows et échouer).
2. Le **code PIN** est affiché à chaque démarrage dans les journaux :
   `docker compose -f docker-compose.yml -f docker-compose.dev.yml logs fxserver | Select-String "PIN"`.
3. Crée ton compte administrateur, puis, à l'étape « Existing Server Data », choisis le
   dossier **`/opt/fivem/server-data`** (les données du serveur : montées depuis le dépôt
   en développement, fournies par l'image en production).
4. Enregistre : le serveur de jeu démarre juste après et apparaît dans
   `docker compose -f docker-compose.yml -f docker-compose.dev.yml logs -f fxserver`.

Ce premier réglage n'est à faire qu'une fois : ensuite txAdmin redémarre le serveur tout seul.

Particularités du mode moniteur :

- le conteneur lance `run.sh +set monitorMode true`, **sans** `+exec server.cfg` : c'est txAdmin
  qui transmet les arguments de lancement (`+exec server.cfg`). Ajouter des arguments au
  conteneur fait planter txAdmin ;
- pour revenir à un démarrage direct (sans txAdmin, utile pour un test rapide), mets
  `TXADMIN=false` dans `.env` : le conteneur lance alors `run.sh +exec server.cfg` ;
- les commandes tapées dans `console.bat` vont au **mode moniteur**, pas au serveur de jeu :
  utilise la console de txAdmin pour les commandes de jeu.

Ses comptes administrateurs et sa configuration sont conservés dans le volume `sol_txdata`
en développement (`sol-prod-txdata` en production), monté sur `/opt/fivem/txData` :
un `docker compose -f docker-compose.yml -f docker-compose.dev.yml down` ne les efface pas.
Pour repartir de zéro, ajoute `-v` (**attention : efface aussi la base de données et les maps ;
ne le fais jamais sur les volumes de production sans sauvegarde**).

Le port 40120 n'est publié que sur **127.0.0.1** : le panneau reste invisible depuis le
réseau, même sur un VPS. Pour y accéder depuis ton PC quand le serveur tourne ailleurs,
utilise un tunnel SSH (le trafic est chiffré, aucun port de plus à ouvrir) :

```
ssh -L 40120:127.0.0.1:40120 utilisateur@IP_DU_VPS
```

puis ouvre http://127.0.0.1:40120 sur ton PC. Un reverse proxy TLS (Caddy, nginx) est
l'autre option si plusieurs personnes doivent y accéder ; dans les deux cas, garde des
mots de passe forts et active la double authentification de txAdmin.

## Base de données MariaDB

Le serveur démarre sans base, mais les statistiques persistantes (`gf_stats` via
`oxmysql`) en dépendent. Le schéma est créé et mis à jour par la ressource
`gf_db` au démarrage de FXServer, même sur une base existante. Ce qui est déjà en place :

- Base `sol`, utilisateur `sol` et mot de passe root créés au premier démarrage
  à partir des valeurs `MARIADB_*` de `.env`.
- **Aucun port n'est exposé** : la base n'est joignable que depuis le réseau Docker,
  via le nom d'hôte `mariadb`. Rien à ouvrir sur le pare-feu.
- Réglages dans `docker/mariadb.cnf` : 1 Go de cache InnoDB, 200 connexions, `utf8mb4`.
- Le serveur attend que la base soit **saine** avant de démarrer, et non simplement
  que le conteneur existe : plus de course au démarrage.
- `gf_db` applique les migrations listées dans `gf_db/migrations.lua` et enregistre
  leur version et leur somme dans `gf_schema_version`. Les logs `[gf_db]` signalent
  chaque migration appliquée puis `[gf_db] schéma à jour (version N)`.
- `docker/db/init/` reste monté dans MariaDB, mais ses scripts ne s'exécutent que sur
  un volume vide : le schéma du jeu ne vient plus de là.

Ouvrir la console SQL :

```
docker compose -f docker-compose.yml -f docker-compose.dev.yml exec mariadb mariadb -u sol -p sol
```

Sauvegarder la base en développement :

```
docker compose -f docker-compose.yml -f docker-compose.dev.yml exec mariadb \
  mariadb-dump -u root -p sol > sauvegarde.sql
```

En production, [`scripts/sauvegarder.sh`](../scripts/sauvegarder.sh) conserve
la base, txAdmin, les cartes, les anciens personnages, les photos, les
personnalisations et l'état du bot en activité. Voir la procédure de
[sauvegarde et restauration](mise-en-ligne.md#sauvegarde-et-restauration).

## Personnaliser

Les réglages du jeu sont dans les fichiers `config.lua` :

| Fichier | Contenu |
|---|---|
| `server-data/resources/[sol]/gf_core/config.lua` | catalogue des armes, personnage, régénération, collisions et chutes |
| `server-data/resources/[sol]/gf_core/config_serveur.lua` | lobby, armes de départ, gilet, délai des multi-kills, validation des tirs et contrôles réseau |
| `server-data/resources/[sol]/gf_menu/config_serveur.lua` | contenu du menu et limites de débit |
| `server-data/resources/[sol]/gf_lobby/config.lua` | scène, caméra et apparence |
| `server-data/resources/[sol]/gf_lobby/config_serveur.lua` | taille d'escouade, catalogue des modes, limites de débit et stockage des personnages |
| `server-data/resources/[sol]/gf_attack/config.lua` | objets, couleurs d'équipes et opacité de la zone sur la carte |
| `server-data/resources/[sol]/gf_attack/config_serveur.lua` | durées, voiture, manches gagnantes et zones de secours |
| `server-data/resources/[sol]/gf_redzone/config.lua` | véhicule des points véhicule |
| `server-data/resources/[sol]/gf_redzone/config_serveur.lua` | nombre de places (`MaxPlayers`), durée de partie, équipement, délai de réapparition et zones de secours |
| `server-data/resources/[sol]/gf_vehicles/` | modèles 3D (`stream/`) et réglages (`data/*.meta`) des véhicules ajoutés ; changer de véhicule de base = `Config.Vehicle` dans `gf_attack/config_serveur.lua` et `gf_redzone/config.lua` (un véhicule ajouté demande un redémarrage complet du serveur) |

Le volume des sons de touche et de kill se règle en haut de
`gf_ui/html/app.js` (`const VOLUME = 0.35`).

**Appliquer un changement** sans tout redémarrer : double-clic sur **`console.bat`**, puis tape
`restart gf_attack` (ou le nom de la ressource modifiée). Pour quitter la console sans arrêter
le serveur : **Ctrl+P puis Ctrl+Q**.
