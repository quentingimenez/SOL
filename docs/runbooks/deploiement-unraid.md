# Runbook — Déploiement sur Unraid

**Objectif** : le badge `BUILD <sha>` affiché dans le lobby doit suivre le sha de
l'image réellement déployée, sans intervention manuelle sur les fichiers à
l'intérieur du conteneur.

**Périmètre** : serveur de production hébergé sur Unraid, conteneur Docker
`SOL-FXServer`, image `ghcr.io/quentingimenez/sol:main`. Les
commandes se lancent depuis une console SSH sur Unraid ou depuis le terminal
Unraid. Aucune commande de ce runbook ne modifie le dépôt ni le registre.

Les ressources viennent de l'image. Les répertoires persistants sont
`gf_maps/data`, `gf_lobby/data`, `gf_thumbs/thumbs`, `gf_vehicles/custom`,
`gf_journal/reprise` et `txData`. Ils correspondent aux données du modèle
`docker-compose.prod.yml`. Le serveur conserve ses comptes Cfx dans MariaDB.

## Pourquoi le montage complet casse la version

L'ancienne configuration monte le dossier complet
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

Sélectionne le digest vérifié de l'image contenant `oxmysql`, `gf_db` et
`gf_stats`. Compare le numéro de la dernière migration du registre
`gf_db/migrations.lua` avec le schéma attendu de cette image. Cette révision
va jusqu'à la version 20. Sur une base existante, `gf_db` contrôle les
migrations enregistrées dans `gf_schema_version` et applique les suivantes.
Il crée notamment `gf_stats_players`, le registre des comptes Cfx et les
tables de reprise. Ne modifie jamais une migration appliquée.

Après le démarrage de l'image, examine les lignes du lancement courant et
la réponse de `gf_db/sante`. Le schéma affiché doit correspondre à la version
attendue. Une erreur de migration ou une réponse HTTP 503 interdit la
réouverture du serveur.

```bash
debut=$(docker inspect SOL-FXServer --format '{{.State.StartedAt}}')
docker logs --since "$debut" SOL-FXServer 2>&1 | grep '\[gf_db\]'
docker exec SOL-FXServer curl -fsS http://127.0.0.1:30120/gf_db/sante
```

La sonde Docker exige le succès des deux requêtes sur `dynamic.json` et
`gf_db/sante`. La seconde indique que les migrations ont abouti pour cette
instance. Pour confirmer l'accès actuel à MariaDB, effectue aussi une
lecture avec le compte applicatif et vérifie le dernier schéma enregistré.

## Migration d'un conteneur existant

Fais cette migration à un moment sans match, en prévenant les joueurs. Les étapes
1 à 3 se font avec le conteneur arrêté. Vérifie chaque chemin avant de copier :
les crochets dans `resources/[sol]/...` exigent des guillemets doubles.

1. Ferme les accès et suspends aussi les écritures du bot s'il est installé.
   Note le nom de la base et les montages. Conserve séparément la référence
   complète du registre de l'image précédente (`dépôt@sha256:…`) pour la
   télécharger à nouveau. Le fichier `image` créé plus bas contient seulement
   l'identifiant local de l'image du conteneur. Si l'image est une construction
   locale sans référence de registre, conserve aussi une copie de cette image.
   Les commandes supposent que le conteneur MariaDB fournit son compte
   applicatif ou son secret root. Si la base effective ou les chemins diffèrent,
   adapte la copie avant toute bascule. Depuis un shell Bash dédié sur Unraid,
   arrête FXServer puis sauvegarde les fichiers et la base ensemble.

   ```bash
   set -euo pipefail
   umask 077
   racine=/mnt/user/appdata/sol
   DATE=$(date +%Y%m%d-%H%M%S)
   copie="$racine/sauvegardes/$DATE"
   mkdir -p "$racine/sauvegardes"
   mkdir -m 700 "$copie"
   docker inspect SOL-FXServer --format '{{.Image}}' > "$copie/image"
   docker stop SOL-FXServer
   test -d "$racine/server-data/resources"
   for dossier in server-data txdata maps characters thumbs vehicles journal discordbot; do
     if [ -d "$racine/$dossier" ]; then
       cp -a -- "$racine/$dossier" "$copie/$dossier"
     fi
   done
   docker exec SOL-MariaDB sh -ec '
     if [ -s /run/secrets/db_root_password ]; then
       MYSQL_PWD=$(cat /run/secrets/db_root_password)
       utilisateur=root
     elif [ -n "${MARIADB_ROOT_PASSWORD:-}" ]; then
       MYSQL_PWD=$MARIADB_ROOT_PASSWORD
       utilisateur=root
     else
       MYSQL_PWD=${MARIADB_PASSWORD:?}
       utilisateur=${MARIADB_USER:?}
     fi
     export MYSQL_PWD
     exec mariadb-dump --single-transaction --quick --routines --triggers --comments --dump-date \
       -u"$utilisateur" -- "${MARIADB_DATABASE:?}"
   ' > "$copie/base.sql"
   grep -q '^CREATE TABLE ' "$copie/base.sql"
   tail -n 1 "$copie/base.sql" | grep -q '^-- Dump completed on '
   (cd "$copie" && sha256sum base.sql image > controles.sha256)
   ```

   Conserve la sauvegarde et l'image précédente hors de l'appdata active. Les
   fichiers peuvent contenir des secrets. Prépare une copie chiffrée hors site.
   Vérifie les empreintes, l'import dans une base jetable et le redémarrage avec
   les volumes copiés avant de continuer. Suis les contrôles d'isolement et de
   lecture applicative du [guide de reprise](restauration.md). Ici le SQL est
   déjà extrait. Les outils de restauration du format v2 ne doivent pas traiter
   ce répertoire brut. Pour une base SOL en version 15 ou ultérieure, exécute
   aussi `python3 scripts/archives_sol.py sql "$copie/base.sql"` depuis une
   copie des outils, sans déplacer de secret dans le dépôt. Si un contrôle
   échoue, conserve l'installation existante et arrête la migration.

2. Crée les dossiers de données persistantes. Conserve les fichiers déjà
   présents, y compris les photos, les personnalisations et les deux
   générations du journal. En cas de doublon avec un contenu différent,
   examine les deux versions sans écraser un dossier. Pour cette migration
   depuis un montage complet, toute destination non vide exige une source
   concordante. Si l'ancienne installation n'avait pas de journal de reprise,
   conserve un éventuel dossier `journal` résiduel à l'écart et prépare un
   dossier neuf et vide. Une reprise étrangère pourrait rejouer des événements
   sur une autre base. Si les données utilisaient déjà des montages séparés,
   vérifie leur provenance avec les montages actifs relevés à l'étape 1 et
   conserve uniquement les répertoires issus du même lot que la base.

   ```bash
   set -euo pipefail
   racine=/mnt/user/appdata/sol
   ancien="$racine/server-data/resources"
   copier_famille() {
     local nom="$1" chemin="$2" cible="$racine/$1" src contenu reference=''
     test ! -L "$cible" || return 1
     for src in "$ancien/[sol]/$chemin" "$ancien/[gunfight]/$chemin"; do
       test ! -L "$src" || return 1
       if [ -e "$src" ]; then
         test -d "$src" || return 1
         if [ -n "$reference" ]; then
           diff -qr -- "$reference" "$src" || return 1
         else
           reference=$src
         fi
       fi
     done
     mkdir -p -- "$cible" || return 1
     contenu=$(find "$cible" -mindepth 1 -maxdepth 1 -print -quit) || return 1
     if [ -n "$contenu" ]; then
       if [ -z "$reference" ]; then
         printf 'Dossier non vide sans source vérifiée %s\n' "$cible" >&2
         return 1
       fi
       diff -qr -- "$reference" "$cible" || return 1
     elif [ -n "$reference" ]; then
       cp -a -- "$reference/." "$cible/" || return 1
       diff -qr -- "$reference" "$cible" || return 1
     fi
     chown -R 10001:10001 "$cible" || return 1
     printf 'Dossier prêt %s\n' "$nom"
   }
   copier_famille maps gf_maps/data
   copier_famille characters gf_lobby/data
   copier_famille thumbs gf_thumbs/thumbs
   copier_famille vehicles gf_vehicles/custom
   copier_famille journal gf_journal/reprise
   ```

   L'image initialise les cartes et complète les photos manquantes avec
   `GF_SEED_MAPS=true` et `GF_SEED_DATA=true`. S'il existe un ancien fichier
   `characters.json`, vérifie sa copie avant la première connexion. Son import
   ne remplace jamais un personnage déjà créé.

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
   - ajoute `/mnt/user/appdata/sol/journal` →
     `/opt/fivem/server-data/resources/[sol]/gf_journal/reprise`, accessible en écriture pour `10001:10001`.
   - ajoute les variables `GF_SEED_MAPS=true` et `GF_SEED_DATA=true` ;
   - conserve le montage txdata, le réseau `fivem-net`, les ports 30120 TCP et
     UDP, le port 40120 TCP et toutes les variables déjà présentes (licence,
     nom du serveur, joueurs max, identifiants admin, base MariaDB).

   Vérifie que seuls les sous-dossiers listés sont montés et reprends les
   paramètres de la sonde fournis par `ExtraParams`. Pour une nouvelle
   installation, le gabarit `deploy/unraid/SOL-FXServer.xml` contient déjà
   cette configuration.

4. Sélectionne le digest qui a réussi l'essai sur une copie de la base.
   Démarre le conteneur en maintenant le serveur fermé aux joueurs.
5. Contrôle le démarrage des ressources et le schéma selon les prérequis.
   Le marqueur `[gf_db] schéma à jour (version 20)` est attendu pour cette
   révision, même quand aucune nouvelle migration n'est nécessaire.
6. Compare le badge du lobby, le SHA de l'image testée et le SHA du journal
   de démarrage. Le premier accès peut rattacher un ancien dossier à un
   compte Cfx. Un conflit doit bloquer cette admission sans fusion de données.

## Mise à jour courante

Avant chaque mise à jour, refais une sauvegarde cohérente au repos en
copiant les volumes actifs, même quand l'ancien `server-data` n'existe plus.
Dans ce cas, retire le test d'existence de l'ancienne arborescence à
l'étape 1 et vérifie chacun des six dossiers persistants à sa place.
Le tag `:main` est mobile. Sélectionne le digest testé avant d'appliquer la
mise à jour selon [le guide de déploiement](mise-a-jour.md). Vérifie le
schéma et les comptes avant de rouvrir les accès.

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
set -euo pipefail
modele=/boot/config/plugins/dockerMan/templates-user/my-SOL-FXServer.xml
test ! -e "$modele" && test ! -L "$modele" || exit 1
wget -O "$modele" \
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
  `/opt/fivem/server-data/resources/[sol]/gf_vehicles/custom`,
  `/opt/fivem/server-data/resources/[sol]/gf_journal/reprise` et
  `/opt/fivem/txData`, plus `/opt/fivem/server-data/resources/carspack` en
  lecture seule si les voitures du pack sont installées ;
- `docker inspect SOL-FXServer --format '{{.State.Health.Status}}'` vaut
  `healthy` deux minutes après le démarrage (avec `TXADMIN=false`) ;
- le compte applicatif peut lire `gf_stats_players` et `gf_schema_version`
  dans la base SOL et `SELECT MAX(version) FROM gf_schema_version` donne 20
  pour cette image, comme `gf_db/sante`.
- si un ancien `characters.json` existait, les logs affichent une fois
  `import des personnages terminé : N en base` et le fichier est toujours là ;
- un personnage créé en jeu survit à un redémarrage du conteneur :
  `docker restart SOL-FXServer` puis reconnexion au lobby ;
- les logs affichent `Build            : <sha court>`, `Started resource oxmysql`,
  `Started resource gf_db`, la confirmation du schéma attendu de l'image,
  `Started resource gf_stats`, le message de connexion MariaDB de `gf_stats` et `Started resource gf_...`
  pour les ressources du jeu ;
- en jeu, le lobby affiche `BUILD <sha> · OK` avec le même sha. Une connexion et
  une manche de test confirment que les maps jouées sont les bonnes.

Ne considère pas la migration terminée si l'un de ces contrôles échoue.

## Retour arrière

Laisse les accès fermés. Arrête les écritures de FXServer et du bot et garde
une copie distincte de l'état en échec, y compris le SQL et le journal. Note
les transactions et les nouveaux comptes créés depuis la sauvegarde.

- Si l'image précédente accepte **le schéma actuel et les comptes Cfx**,
  confirme cette compatibilité sur une copie avant d'utiliser son digest.
- Si la version précédente repose sur les licences, la relancer sur la base
  migrée peut créer deux casiers pour un même joueur. Restaure l'image,
  MariaDB et les volumes de la **même sauvegarde** sur des destinations
  isolées. Applique les contrôles de [restauration](restauration.md),
  notamment la lecture des soldes, des reçus et des droits. Compare les
  écritures postérieures à la sauvegarde avant toute bascule. Préserve
  les deux historiques si leur rapprochement est incertain.

Ne recouvre pas le dossier actif. Rouvre les accès seulement après validation
du schéma, de l'image, des droits et des connexions de test.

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
- Le moteur MariaDB, txAdmin et le réseau restent en place. Le schéma SQL
  et le rattachement des données de compte peuvent changer. Conserve les
  sauvegardes datées de la base et des volumes ensemble.
