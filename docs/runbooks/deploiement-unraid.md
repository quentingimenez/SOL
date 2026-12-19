# Runbook — Déploiement sur Unraid

**Objectif** : le badge `BUILD <sha>` affiché dans le lobby doit suivre le sha de
l'image réellement déployée, sans intervention manuelle sur les fichiers à
l'intérieur du conteneur.

**Périmètre** : serveur de production hébergé sur Unraid, conteneur Docker
`SOL-FXServer`, image `ghcr.io/quentingimenez/sol:main`. Les
commandes se lancent depuis une console SSH sur Unraid ou depuis le terminal
Unraid. Aucune commande de ce runbook ne modifie le dépôt ni le registre.

**Principe** : les ressources viennent de l'image. Seules les données qui doivent
survivre aux mises à jour sont montées depuis l'appdata : `maps.json` pour
l'éditeur de maps, `characters.json` (ancien fichier des personnages, importé une
fois en base), `txData` pour txAdmin. Le modèle de production équivalent est `docker-compose.prod.yml` : il ne
monte aucun `server-data` complet, seulement `gf_maps/data` et `gf_lobby/data`,
avec `GF_SEED_MAPS: "true"`.

## Pourquoi le montage complet casse la version

Le conteneur monte actuellement le dossier complet
`/mnt/user/appdata/sol/server-data` sur `/opt/fivem/server-data`. Un
montage masque le contenu de l'image à cet emplacement : toutes les ressources
embarquées dans l'image, y compris `gf_lobby/server.lua`, sont remplacées par les
fichiers figés de l'appdata. Le `Force Update` ne remplace donc que l'image,
jamais le code réellement servi. Au démarrage, `docker/entrypoint.sh` écrit bien
`set gf_build_sha "<sha>"` dans `server-data/secrets.cfg`, mais l'ancien
`gf_lobby/etat.lua` du dossier monté ne lit pas cette convar : il affiche une
valeur codée à la main, ici `BUILD b8b4a5c · HOTFIX`, alors que ce texte n'existe
pas dans le commit `b8b4a5c`. Le badge devient menteur. La chaîne fiable reste
la convar : CI (`BUILD_SHA` = 7 premiers caractères de `github.sha`) →
`Dockerfile` (`ENV GF_BUILD_SHA`) → `entrypoint.sh` (`secrets.cfg`) →
`gf_lobby/etat.lua` (`GetConvar('gf_build_sha')`) → NUI (`applyBuild`). Elle ne
fonctionne que si le code qui lit la convar vient de l'image.

## Prérequis

L'image déployée doit contenir `[standalone]/oxmysql`, `gf_db` et `gf_stats`.
Une image plus ancienne démarre sans ces ressources : les statistiques ne sont
pas enregistrées et les logs ne contiennent pas les lignes attendues. En cas de
doute, tirer `:main` avec *Force Update* avant la migration.

Aucun import SQL manuel n'est nécessaire, même sur une base MariaDB déjà
initialisée : la ressource `gf_db` applique les migrations au démarrage de
FXServer, via `oxmysql`. Elle crée les tables `gf_stats_players` et
`gf_schema_version` (qui enregistre la version et la somme de chaque migration)
puis logue `[gf_db] migration 0001 gf_stats_players appliquée` et
`[gf_db] schéma à jour (version 1)`. Les migrations sont idempotentes : un
redémarrage après une interruption les rejoue sans danger. Une migration déjà
appliquée ne doit jamais être modifiée, sous peine d'erreur
`migration-modifiee:<version>`.

Après le démarrage, vérifier les tables et les logs dans cet ordre :

```bash
docker exec SOL-MariaDB sh -c 'mariadb -usol -p"$MARIADB_PASSWORD" sol -e "SHOW TABLES"' | grep -E 'gf_stats_players|gf_schema_version'
docker logs SOL-FXServer 2>&1 | grep '\[gf_db\]'
```

La première commande doit renvoyer `gf_stats_players` et `gf_schema_version`.
La seconde doit afficher la migration appliquée puis le schéma à jour ; toute
ligne `[gf_db] ERREUR ...` indique un problème de connexion ou de migration, à
corriger avant de poursuivre. Le `$MARIADB_PASSWORD` est étendu à l'intérieur du
conteneur MariaDB, pas dans l'historique du shell Unraid : le mot de passe
n'apparaît pas en clair.

## Migration d'un conteneur existant

Fais cette migration à un moment sans match, en prévenant les joueurs. Les étapes
1 à 3 se font avec le conteneur arrêté. Vérifie chaque chemin avant de copier :
les crochets dans `resources/[sol]/...` exigent des guillemets doubles.

1. Arrête le conteneur et crée une sauvegarde datée de l'ancien dossier :

   ```bash
   DATE=$(date +%Y%m%d-%H%M%S)
   docker stop SOL-FXServer
   mkdir -p "/mnt/user/appdata/sol/sauvegardes/$DATE"
   cp -a /mnt/user/appdata/sol/server-data/. \
     "/mnt/user/appdata/sol/sauvegardes/$DATE/server-data/"
   ```

   Le dossier sauvegardé contient au minimum `server.cfg` et
   `resources/<dossier>/gf_maps/data/maps.json`, où `<dossier>` vaut `[sol]`
   ou, dans un `server-data` monté avant le renommage du projet, `[gunfight]`.
   La copie `-a` conserve les droits et les sous-dossiers.

2. Crée les dossiers de données persistantes et copies-y les fichiers existants :

   ```bash
   mkdir -p /mnt/user/appdata/sol/maps
   # L'étoile couvre [sol] et l'ancien [gunfight].
   src="$(ls /mnt/user/appdata/sol/server-data/resources/*/gf_maps/data/maps.json 2>/dev/null | head -n 1)"
   if [ -f "$src" ]; then
     cp "$src" /mnt/user/appdata/sol/maps/maps.json
   fi
   ls -l /mnt/user/appdata/sol/maps/

   mkdir -p /mnt/user/appdata/sol/characters
   src="$(ls /mnt/user/appdata/sol/server-data/resources/*/gf_lobby/data/characters.json 2>/dev/null | head -n 1)"
   if [ -f "$src" ]; then
     cp "$src" /mnt/user/appdata/sol/characters/characters.json
   fi
   chown -R 10001:10001 /mnt/user/appdata/sol/characters
   ls -l /mnt/user/appdata/sol/characters/

   # Photos des menus et véhicules : dossiers vides, remplis au démarrage
   # depuis l'image (GF_SEED_DATA=true), puis à l'arrivée d'un admin au lobby.
   mkdir -p /mnt/user/appdata/sol/thumbs /mnt/user/appdata/sol/vehicles
   chown -R 10001:10001 /mnt/user/appdata/sol/thumbs /mnt/user/appdata/sol/vehicles
   ```

   La copie est conditionnelle : si le `maps.json` source est absent, le
   dossier reste vide et `GF_SEED_MAPS=true` amorcera le fichier depuis le
   modèle de l'image au premier démarrage. Si l'ancien
   `characters.json` est absent, le dossier personnages reste vide : il n'y a
   rien à importer, les personnages sont en base. **S'il existe, copie-le avant
   le premier démarrage de la nouvelle image** : sans lui, les joueurs
   referaient leur personnage, et l'import ne remplace jamais un personnage
   refait. Le conteneur tourne en uid 10001 : le `chown` lui permet de lire le
   fichier.

3. Édite le conteneur dans l'UI Unraid (onglet Docker, clic sur
   `SOL-FXServer`, puis *Edit*) :

   - supprime le chemin `/mnt/user/appdata/sol/server-data` →
     `/opt/fivem/server-data` ;
   - ajoute `/mnt/user/appdata/sol/maps` →
     `/opt/fivem/server-data/resources/[sol]/gf_maps/data`, en lecture-écriture ;
   - ajoute `/mnt/user/appdata/sol/characters` →
     `/opt/fivem/server-data/resources/[sol]/gf_lobby/data`, en lecture-écriture ;
   - ajoute `/mnt/user/appdata/sol/thumbs` →
     `/opt/fivem/server-data/resources/[sol]/gf_thumbs/thumbs`, en lecture-écriture ;
   - ajoute `/mnt/user/appdata/sol/vehicles` →
     `/opt/fivem/server-data/resources/[sol]/gf_vehicles/custom`, en lecture-écriture ;
   - ajoute les variables `GF_SEED_MAPS=true` et `GF_SEED_DATA=true` ;
   - conserve le montage txdata, le réseau `fivem-net`, les ports 30120 TCP et
     UDP, le port 40120 TCP et toutes les variables déjà présentes (licence,
     nom du serveur, joueurs max, identifiants admin, base MariaDB).

   Ne monte rien d'autre sur `/opt/fivem/server-data` lui-même : les sous-dossiers
   de données (maps, personnages, txData) sont les seules exceptions. Pour une nouvelle
   installation, le gabarit `deploy/unraid/SOL-FXServer.xml` contient déjà
   cette configuration.

4. Clique sur *Force Update* pour tirer `:main`, puis démarre le conteneur. Le
   `Force Update` est nécessaire : sans lui, Unraid peut relancer l'ancienne
   image en cache.

5. Lis les logs du conteneur (`docker logs SOL-FXServer` ou bouton *Log*
   dans l'UI) et vérifie, dans cet ordre : la ligne d'entrypoint
   `Build            : <sha court>`, `Started resource oxmysql`, `Started resource gf_db`,
   `[gf_db] migration 0001 gf_stats_players appliquée`, `[gf_db] schéma à jour
   (version 1)`, `Started resource gf_stats`, `[gf_stats] MariaDB connectée,
   statistiques persistantes actives`, puis les lignes `Started resource gf_...`
   du jeu. Une ligne `maps.json amorcé depuis
   le modèle de l'image` est normale si le dossier maps était vide.

6. Compare le badge du lobby au sha courant de `origin/main`. `gh` n'est pas
   forcément installé sur Unraid : lance cette commande depuis un poste qui a
   `gh` authentifié, ou lis le sha directement sur la page GitHub du commit
   `main` :

   ```bash
   gh api repos/quentingimenez/SOL/commits/main --jq '.sha[0:7]'
   ```

   Les trois valeurs doivent coïncider : sha dans les logs, sha lu sur GitHub,
   badge affiché en jeu.

## Mise à jour courante

Après la migration, chaque nouvelle image publiée se déploie par un
*Force Update* du conteneur. Les ressources sont relues depuis l'image, le badge
suit automatiquement le sha construit par la CI ; aucun fichier n'est à éditer à
la main dans l'appdata.

`:main` est un tag mobile : il pointe vers le dernier commit de la branche, donc
deux *Force Update* à des moments différents peuvent donner deux versions
différentes. Si une version précise doit être figée, remplace le tag par un
digest `@sha256:...` relevé avec `docker buildx imagetools inspect`, comme dans
[`mise-a-jour.md`](mise-a-jour.md). Le digest exige un renouvellement explicite à
chaque mise à jour, mais il rend le déploiement reproductible.

## Mettre à jour le gabarit d'un conteneur installé

Le dépôt fait évoluer les gabarits `deploy/unraid/SOL-FXServer.xml` et
`deploy/unraid/SOL-DiscordBot.xml` (icône, garde-fous, chemins, textes). Un
conteneur déjà installé ne les suit pas tout seul : Unraid garde ses réglages
dans `/boot/config/plugins/dockerMan/templates-user/my-SOL-FXServer.xml`, **avec
les valeurs secrètes** (licence, mot de passe de la base, jeton du bot). Ne
remplace jamais ce fichier par celui du dépôt : ces valeurs seraient perdues.
Reporte les changements dans l'UI :

1. Onglet **Docker**, clic sur `SOL-FXServer`, **Edit**, puis bascule
   **Basic View** → **Advanced View** (en haut à droite).
2. **Icon URL** :
   `https://raw.githubusercontent.com/quentingimenez/SOL/main/deploy/unraid/sol-icon.png`.
3. **Extra Parameters** : remplace la valeur par le contenu de la balise
   `<ExtraParams>` du gabarit du dépôt (mêmes garde-fous que
   `docker-compose.yml` : mémoire, capacités retirées, nombre de processus,
   descripteurs, `/tmp` en mémoire, contrôle de santé).
4. Compare les chemins et variables au gabarit : ajoute ce qui manque
   (**Add another Path, Port, Variable, Label or Device**), sans toucher aux
   valeurs secrètes. Le chemin des voitures du pack se règle comme dit dans
   [Voitures du pack](#voitures-du-pack).
5. `SERVER_NAME` reste libre ; le dépôt propose `SOL PVP` par défaut. Le nom
   affiché dans la liste publique se règle sur `portal.cfx.re`.
6. **Apply** : Unraid recrée le conteneur avec la même image. Fais-le hors
   match, puis lance les contrôles de la section [Vérification](#vérification).

Pour `SOL-DiscordBot`, seule l'**Icon URL** change (même adresse).

Une nouvelle installation n'a rien à reporter : elle part du gabarit du dépôt,
puis **Add Container** > **Template** : `SOL-FXServer`.

```bash
wget -O /boot/config/plugins/dockerMan/templates-user/my-SOL-FXServer.xml \
  https://raw.githubusercontent.com/quentingimenez/SOL/main/deploy/unraid/SOL-FXServer.xml
```

## Vérification

La vérification porte sur trois points : le montage, la convar et le rendu en
jeu. Après chaque mise à jour ou migration :

```bash
docker exec SOL-FXServer grep -n gf_build_sha /opt/fivem/server-data/secrets.cfg
docker inspect SOL-FXServer --format '{{json .Mounts}}'
docker logs SOL-FXServer 2>&1 | grep -E 'Build|Started resource gf_'
```

- la première commande affiche `set gf_build_sha "<sha>"`, sans `dev` ni valeur
  ancienne ;
- le `docker inspect` ne contient aucun montage dont la cible est exactement
  `/opt/fivem/server-data` ; il contient les cibles
  `/opt/fivem/server-data/resources/[sol]/gf_maps/data`,
  `/opt/fivem/server-data/resources/[sol]/gf_lobby/data`,
  `/opt/fivem/server-data/resources/[sol]/gf_thumbs/thumbs`,
  `/opt/fivem/server-data/resources/[sol]/gf_vehicles/custom` et
  `/opt/fivem/txData`, plus `/opt/fivem/server-data/resources/carspack` en
  lecture seule si les voitures du pack sont installées ;
- `docker inspect SOL-FXServer --format '{{.State.Health.Status}}'` vaut
  `healthy` deux minutes après le démarrage (avec `TXADMIN=false`) ;
- les tables `gf_stats_players` et `gf_schema_version` existent dans la base
  `sol` (commandes du paragraphe Prérequis) ;
- si un ancien `characters.json` existait, les logs affichent une fois
  `import des personnages terminé : N en base` et le fichier est toujours là ;
- un personnage créé en jeu survit à un redémarrage du conteneur :
  `docker restart SOL-FXServer` puis reconnexion au lobby ;
- les logs affichent `Build            : <sha court>`, `Started resource oxmysql`,
  `Started resource gf_db`, les lignes `[gf_db] migration 0001 gf_stats_players
  appliquée` et `[gf_db] schéma à jour (version 1)`, `Started resource gf_stats`,
  le message de connexion MariaDB de `gf_stats` et `Started resource gf_...`
  pour les ressources du jeu ;
- en jeu, le lobby affiche `BUILD <sha> · OK` avec le même sha. Une connexion et
  une manche de test confirment que les maps jouées sont les bonnes.

Ne considère pas la migration terminée si l'un de ces contrôles échoue.

## Retour arrière

Si le serveur ne démarre plus après la migration, réédite le conteneur dans
l'UI Unraid et remets l'ancien chemin complet
`/mnt/user/appdata/sol/server-data` → `/opt/fivem/server-data`, en
retirant les deux nouveaux chemins (maps, personnages) et la variable
`GF_SEED_MAPS`. Redémarre le conteneur : le code figé de l'appdata reprend le
service.

Restaure ensuite, si besoin, les fichiers de la sauvegarde datée créée à
l'étape 1. Le badge redeviendra `BUILD b8b4a5c · HOTFIX` ou une autre valeur
figée : c'est le symptôme attendu de l'ancien montage, pas une régression de
l'image. Le retour arrière ne supprime ni `maps`, ni `characters`, ni `txdata` ;
il remet seulement le conteneur dans son état antérieur.

## Dépannage

| Symptôme | Cause probable | Action |
|---|---|---|
| `denied` ou `manifest unknown` au *Force Update* | image GHCR privée, session Docker non authentifiée | sur Unraid, `echo "$GHCR_TOKEN" | docker login ghcr.io -u TON_COMPTE --password-stdin` avec un token GitHub limité à `read:packages`, saisi depuis un gestionnaire de secrets ; ne mets jamais le token dans le dépôt ni dans une variable du conteneur |
| Badge `BUILD dev` | convar absente ou valeur filtrée | vérifie `gf_build_sha` dans `secrets.cfg` ; la valeur doit être hexadécimale (7 caractères), sinon `entrypoint.sh` la remplace par `dev` ; confirme que le code servi vient de l'image |
| Badge figé sur `b8b4a5c · HOTFIX` | montage complet toujours actif | relis `docker inspect SOL-FXServer` : toute cible `/opt/fivem/server-data` exacte masque l'image ; refais l'étape 3 |
| Maps vides ou éditeur repart de zéro | mauvais chemin de montage ou guillemets oubliés autour de `[sol]` | vérifie `ls -l /mnt/user/appdata/sol/maps/maps.json` et la cible exacte du montage ; `GF_SEED_MAPS=true` ne remplace pas un fichier existant |
| `[gf_stats] MariaDB sans réponse` | migrations `gf_db` non appliquées, mot de passe différent ou `DB_HOST` erroné | cherche d'abord `[gf_db] ERREUR ...` dans les logs du conteneur jeu et corrige la connexion ou la migration signalée ; vérifie ensuite que `MARIADB_PASSWORD` du conteneur jeu correspond à celui du conteneur MariaDB, et que `DB_HOST=mariadb` sur le réseau `fivem-net`. Ne jamais importer un SQL à la main : `gf_db` applique le schéma au démarrage, même sur une base existante |
| Pas de ligne `import des personnages terminé` alors que le fichier existe ; joueurs sans personnage provisoires, création refusée | dossier `characters` illisible pour l'uid 10001, ou fichier abîmé (`ERREUR data/characters.json illisible`) | `chown -R 10001:10001 /mnt/user/appdata/sol/characters`, ou remets le fichier depuis une sauvegarde, puis redémarre `SOL-FXServer` (les joueurs qui ont une ligne en base ne sont pas touchés) |
| « personnage provisoire » en jeu | la base ne répond pas | comme pour `[gf_stats] MariaDB sans réponse` ; aucun personnage n'est perdu, ils reviennent seuls. Pendant la panne, une création ou une retouche est refusée (« Enregistrement impossible ») et ne reste pas à moitié enregistrée |
| `server.cfg` personnalisé perdu après la migration | modifications faites à la main dans l'ancien `server-data` | porte-les dans `server-data/server.cfg` du dépôt par une pull request : un conteneur mis à jour ne lit plus l'ancien fichier |
| Erreur de licence au démarrage | variable `LICENSE_KEY` retirée par erreur pendant l'édition | conserve toutes les variables existantes ; la valeur est à saisir dans l'UI Unraid, jamais dans un fichier versionné |

## Voitures du pack

Le [pack SOL 64](https://github.com/quentingimenez/SOL/releases/tag/carspack-64-v1)
contient les 60 voitures de la sélection et une copie de référence des quatre
véhicules déjà dans l’image, dont le Bison HF de départ (`gbbisonhf`).
Les modèles additionnels restent hors de l’image ([ADR 0009](../adr/0009-pack-voitures-hors-git.md)).
Une mise à jour de l’image seule ne remplace donc pas le pack monté.

1. Télécharger `SOL-64.zip` et `SOL-64.zip.sha256` depuis la release.
   Vérifier avec `sha256sum -c SOL-64.zip.sha256` puis extraire le ZIP.
   Conserver le dossier `carspack/` seul. Les photos sont déjà fournies par
   l’image. Conserver les personnalisations existantes de `gf_vehicles`.
2. Serveur arrêté, sauvegarder le dossier précédent hors du montage, puis
   copier le nouveau dossier `carspack/` vers
   `/mnt/user/appdata/sol/carspack` (partage réseau ou `scp -r`),
   puis `chown -R 10001:10001 /mnt/user/appdata/sol/carspack`.
3. Dans le modèle du conteneur `SOL-FXServer`, ajouter un chemin
   (*Add another Path*) en lecture seule :
   `/mnt/user/appdata/sol/carspack` →
   `/opt/fivem/server-data/resources/carspack`.
   Avec Compose, c'est la variable `CARSPACK_DIR` de `docker-compose.prod.yml`.
4. Redémarrer le conteneur et vérifier
   `docker logs SOL-FXServer 2>&1 | grep -E "Started resource (carspack|gf_vehicles)"`.

Sans ce dossier, le serveur démarre quand même (« Couldn't find resource
carspack ») : les voitures du pack manquent seulement dans les menus et la
caisse.

## Bot Discord

Le bot Discord (bienvenue, tickets, giveaways, modération, règlement :
[`docs/discord.md`](../discord.md)) tourne dans son propre conteneur,
`SOL-DiscordBot`. Son image est publiée par la CI à côté de celle du jeu :
`ghcr.io/quentingimenez/sol-discord-bot:main`. Il n'y a rien à
construire ni à copier depuis le dépôt.

### Ce que le propriétaire du Discord transmet

Le bot existe déjà sur le portail développeur Discord et sur le serveur Discord.
Le propriétaire transmet **en privé** au gérant (message privé, gestionnaire de
mots de passe, jamais dans le dépôt ni dans un salon) :

- le **jeton du bot** ;
- les **identifiants** : serveur Discord, salon de bienvenue, catégorie des
  tickets, salon des logs, rôle staff, salon du règlement, rôle donné par la
  coche ✅ ;
- l'**invitation** `https://discord.gg/…`.

Un même jeton ne doit faire tourner **qu'un seul bot** : sinon chaque arrivée
reçoit deux messages de bienvenue et chaque commande est traitée deux fois. Le
propriétaire coupe sa copie locale (`docker compose stop discord-bot`, puis
retire `discord` de `COMPOSE_PROFILES` dans son `.env`) **avant** le démarrage
sur Unraid.

### Ajouter le conteneur du bot

Depuis le terminal Unraid :

1. Dossier de l'état du bot (numéros de tickets, giveaways en cours). Le bot
   tourne sous l'uid 1000 :

   ```bash
   mkdir -p /mnt/user/appdata/sol/discordbot
   chown -R 1000:1000 /mnt/user/appdata/sol/discordbot
   ```

2. Gabarit du conteneur :

   ```bash
   wget -O /boot/config/plugins/dockerMan/templates-user/my-SOL-DiscordBot.xml \
     https://raw.githubusercontent.com/quentingimenez/SOL/main/deploy/unraid/SOL-DiscordBot.xml
   ```

3. Dans l'interface Unraid : onglet **Docker** > **Add Container** >
   **Template** : `SOL-DiscordBot`. Les identifiants du serveur Discord
   SOLPVP (serveur, salons, catégorie, rôles) sont **déjà remplis** : seul
   `DISCORD_BOT_TOKEN` est à coller. Pour un autre serveur Discord, remplacer
   ces identifiants par ceux reçus (`DISCORD_RULES_CHANNEL_ID` et
   `DISCORD_MEMBER_ROLE_ID` sont facultatifs, mais sans eux la bienvenue ne
   cite pas le règlement et la coche ✅ ne donne aucun rôle). **Show more
   settings** donne l'invitation, le lien `cfx.re/join/…` du bouton
   « Rejoindre le serveur », la couleur et le nom du serveur. Puis **Apply**.

4. Vérifier :

   ```bash
   docker logs SOL-DiscordBot 2>&1 | tail -n 20
   ```

   Attendu : « connecté en tant que … », puis « 8 commandes enregistrées
   sur … ». Le conteneur redémarre seul après un plantage ou un redémarrage
   d'Unraid (`--restart=unless-stopped`).

### Activer le volet jeu (accès réservé et photo Discord)

Le même jeton sert au serveur FiveM : la ressource `gf_discord` refuse
l'entrée à qui n'est pas membre du serveur Discord, et le lobby affiche la photo
Discord du joueur. Un conteneur `SOL-FXServer` déjà installé ne reçoit
pas ces variables tout seul :

1. **Edit** sur `SOL-FXServer`, puis, pour chaque variable,
   **Add another Path, Port, Variable, Label or Device** > *Config Type*
   **Variable** :
   - `DISCORD_BOT_TOKEN` : le jeton du bot ;
   - `DISCORD_GUILD_ID` : l'identifiant du serveur Discord (`1568991815514984458` pour SOLPVP, déjà rempli dans le gabarit des nouvelles installations) ;
   - `DISCORD_INVITE` : l'invitation `https://discord.gg/…`, montrée au joueur
     refusé ;
   - `DISCORD_REQUIRED` : `true` (`false` garde la photo mais laisse entrer
     les non-membres).
2. **Apply** : le conteneur redémarre. À faire sans match en cours.
3. Vérifier :

   ```bash
   docker logs SOL-FXServer 2>&1 | grep -E 'gf_discord'
   ```

   Attendu : « accès réservé aux membres du serveur Discord … » et
   « Started resource gf_discord ». « contrôle Discord inactif » signifie qu'il
   manque le jeton ou l'identifiant du serveur.

Les admins (`ADMIN_IDENTIFIERS`) entrent toujours. Si Discord ne répond pas, les
joueurs entrent aussi et la panne est écrite dans les logs : une panne Discord
ne ferme jamais le serveur.

### Mise à jour et retour arrière

- **Mise à jour** : *Force Update* sur `SOL-DiscordBot`, comme pour le jeu.
- **Couper le bot** : *Stop* sur le conteneur (*Autostart* sur off pour qu'il
  ne revienne pas au redémarrage d'Unraid).
- **Couper l'accès réservé sans toucher au bot** : `DISCORD_REQUIRED=false`
  sur `SOL-FXServer`, ou vider `DISCORD_BOT_TOKEN` pour couper aussi la
  photo.
- **Jeton compromis** : *Reset Token* sur le portail développeur Discord, puis
  remplacer la valeur dans **les deux** conteneurs.

| Symptôme | Cause probable | Action |
|---|---|---|
| `denied` au téléchargement de l'image | image GHCR privée, session Docker non authentifiée | même `docker login ghcr.io` que pour le jeu (section Dépannage) |
| `arrêt : complète la configuration` | un identifiant obligatoire manque ou n'est pas un identifiant Discord | relire la liste affichée juste au-dessus dans les logs |
| `An invalid token was provided` | jeton mal copié ou régénéré depuis | recopier le jeton actuel du portail développeur |
| `EACCES` sur `/app/data/etat.json` | dossier `discordbot` créé sans `chown` | `chown -R 1000:1000 /mnt/user/appdata/sol/discordbot`, puis *Restart* |
| Deux messages de bienvenue par arrivée | deux bots tournent avec le même jeton | couper l'autre copie (poste du propriétaire) |

## Ce que cette migration ne couvre pas

- Les personnalisations faites directement dans l'appdata (`server.cfg` édité à
  la main, `config.lua` modifié, resources ajoutées) ne sont pas conservées par
  l'image. Elles doivent être portées dans le dépôt via une pull request, sinon
  elles disparaissent au prochain *Force Update*.
- Les ressources tierces ajoutées manuellement dans l'ancien dossier ne sont pas
  héritées. Installe-les dans une image dérivée ou dans le dépôt, avec une
  procédure dédiée.
- `oxmysql`, `gf_db` et `gf_stats` sont dans l'image : aucun montage
  supplémentaire n'est nécessaire pour eux. `gf_db` crée ou met à jour le
  schéma au démarrage via `oxmysql`, même sur une base déjà initialisée : aucun
  import SQL manuel n'est à faire ni à prévoir.
- La migration ne change pas MariaDB, txAdmin ni le réseau `fivem-net`. Elle ne
  modifie pas les sauvegardes, qui restent sous
  `/mnt/user/appdata/sol/`.
