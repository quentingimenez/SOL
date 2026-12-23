# Runbook — Restauration d'une sauvegarde

## Objectif

Récupérer la base MariaDB, les comptes txAdmin, les cartes, les anciennes fiches
de personnages, les photos, les personnalisations de véhicules et, s'il tournait,
l'état du bot Discord. Viser une sauvegarde par jour (RPO 24 h) et un essai
complet en moins d'une heure (RTO 1 h).

Prévoir le digest de l'image utilisée au moment de la sauvegarde, les fichiers
`secrets/license_key`, `secrets/db_password` et `secrets/db_root_password`,
Docker Compose v2, Python 3.10+ et le dossier `scripts/` du même déploiement.
Prévoir de la place pour les archives, le SQL décompressé, les volumes et une
éventuelle extraction précédente. Travailler dans un dossier privé. Un dump SQL
est exécutable à l'import. Ne restaurer qu'un lot dont la provenance est connue.

## 1. Choisir et vérifier le lot

Depuis la racine du déploiement, ouvrir un shell Bash dédié et conserver les
variables entre les étapes.

```bash
set -euo pipefail
export HORODATAGE=20260101-030000
ls -lh backups/
bash scripts/restaurer.sh --verifier "backups/$HORODATAGE"
```

Le script compare la liste des fichiers et leurs empreintes au
`manifeste.sha256` avant tout déchiffrement. Il contrôle le SQL et le contenu
des archives tar. En v2, il exige les tables du socle SOL, les quatre colonnes
du registre de migrations, une suite continue depuis la version 1 au moins
jusqu'à la version 15 et la marque de fin du dump MariaDB. À chaque migration
supplémentaire, il contrôle aussi les données nécessaires à la reprise des
comptes (16), des statistiques (17), des règlements (18), des actions admin
(19) et des événements de partie (20). La version 20 impose également le
répertoire `gf_journal/reprise` dans les données de jeu. Une table de reprise
ou une clé ajoutée après la dernière migration déclarée signale un registre
incomplet et bloque la restauration. Le script contrôle
les générations présentes, les clés des lots et le nombre de lignes.
Le contrôle des cartes reprend les deux groupes de l'éditeur, l'unicité des
identifiants, les apparitions, les garages et le contour des zones d'attaque.
Sur les anciennes Redzones sans garage, les points d'apparition servent de
points véhicule. Le script contrôle le format des personnalisations. En v2,
il exige `gf_vehicles/custom/custom.json`, fourni par l'image de production
même avant la première modification d'un véhicule. Un ancien fichier de
personnages non vide doit contenir au moins une fiche importable. Les
personnages actifs se trouvent dans MariaDB.
`format-sol-v2` indique si `discordbot.tar.gz` est attendu. Pour les concours,
le contrôle couvre les gagnants, l'ordre des mentions et les annonces en
attente, y compris les tirages supplémentaires.
Avec `TXADMIN=false` et un volume vierge, `txadmin=non` indique l'absence
volontaire de `txdata.tar.gz`. Dans les autres cas, l'archive txAdmin doit
contenir au moins un fichier non vide. Les comptes d'un panneau désactivé
restent ainsi récupérables.
`jeu.tar.gz` est obligatoire dans ce format. Les variantes chiffrées exigent
`age` et `AGE_IDENTITY`. Protéger séparément le manifeste et les clés d'accès
à la copie hors site. La trace locale `.controle-age-<horodatage>` sert à la
rétention sur le serveur de sauvegarde. La restauration hors site ne la
demande pas.

Une sauvegarde historique sans manifeste déclenche un avertissement. Son
intégrité ne peut pas être attestée. Les plus anciennes n'ont que le SQL,
txAdmin et les cartes. Les nouvelles tables de reprise présentes dès la
version 16 exigent `format-sol-v2`. Le contrôle structurel ne prouve ni l'import SQL ni
la disponibilité de l'application. Les étapes 3 et 4 sont indispensables.

Certaines sauvegardes anciennes incluent un `txdata.tar.gz` composé uniquement
de répertoires. Si la configuration de l'époque confirme que txAdmin était
désactivé, utiliser `--txadmin-desactive` lors de la vérification **et** de
l'extraction. L'option refuse une archive manquante ou contenant un seul
fichier, même de taille nulle. Elle ne s'applique ni à la création d'un lot,
ni à sa rétention. Dans ce cas précis, utiliser la commande suivante pour
la vérification.

```bash
bash scripts/restaurer.sh --verifier --txadmin-desactive "backups/$HORODATAGE"
```

## 2. Extraire hors production

```bash
bash scripts/restaurer.sh --oui --destination "restauration/$HORODATAGE" \
  "backups/$HORODATAGE"
cd "restauration/$HORODATAGE"
```

L'extraction prépare `base.sql`, `maps/` et `txdata/`, puis `jeu/` et
`discordbot/` si les archives les contiennent. Quand `txadmin=non`, elle crée
le témoin `sans-txadmin` à la place de `txdata/`. La recopie laisse alors
intact tout volume txAdmin existant. Source et destination doivent
être disjointes, y compris via un lien. Le remplacement d'une destination non
vide exige `--force` et intervient après validation et extraction complètes.
Le script n'accède à aucun volume Docker.

Conserver `inventaire-sol` dans le dossier extrait. Il recense les répertoires
et les empreintes des fichiers, y compris le SQL et le témoin d'omission de
txAdmin. La recopie vérifie ce contenu avant toute écriture. Si l'inventaire
manque ou diffère, refaire l'extraction depuis le lot d'origine dans un
nouveau dossier. Les fichiers de préparation de l'essai à la racine restent
en dehors de ce contrôle.

## 3. Importer dans une pile jetable

Créer `restore-compose.yml` dans ce dossier. Le nom de projet et tous les
volumes sont réservés à l'essai. Aucun port n'est publié. Le bot reste arrêté
pour éviter tout envoi Discord.

```yaml
name: sol-restore
services:
  mariadb:
    image: &image-mariadb mariadb:11.4@sha256:a106fece95d9c406df814614fb6c7922df0687a04b38810c794223e12758eca0
    environment:
      MARIADB_ROOT_PASSWORD_FILE: /run/secrets/db_root_password
      MARIADB_DATABASE: ${MARIADB_DATABASE:-sol}
      MARIADB_USER: ${MARIADB_USER:-sol}
      MARIADB_PASSWORD_FILE: /run/secrets/db_password
    secrets:
      - db_root_password
      - db_password
    volumes:
      - restore-db:/var/lib/mysql
    networks: [base]
    healthcheck:
      test: ["CMD", "healthcheck.sh", "--connect", "--innodb_initialized"]
      interval: 10s
      timeout: 5s
      retries: 20
      start_period: 30s
  fxserver:
    init: true
    stdin_open: true
    tty: true
    image: ${RESTORE_IMAGE_REF:?}
    environment:
      TXADMIN: "false"
      MAX_PLAYERS: "48"
      GF_SEED_MAPS: "false"
      GF_SEED_DATA: "false"
      TXHOST_DATA_PATH: /opt/fivem/txData
      MARIADB_DATABASE: ${MARIADB_DATABASE:-sol}
      MARIADB_USER: ${MARIADB_USER:-sol}
      MARIADB_PASSWORD: ""
      LICENSE_KEY: ""
    secrets:
      - license_key
      - db_password
    volumes:
      - restore-txdata:/opt/fivem/txData
      - restore-maps:/opt/fivem/server-data/resources/[sol]/gf_maps/data
      - restore-characters:/opt/fivem/server-data/resources/[sol]/gf_lobby/data
      - restore-thumbs:/opt/fivem/server-data/resources/[sol]/gf_thumbs/thumbs
      - restore-vehicles:/opt/fivem/server-data/resources/[sol]/gf_vehicles/custom
      - restore-journal:/opt/fivem/server-data/resources/[sol]/gf_journal/reprise
    networks: [default, base]
    depends_on:
      mariadb:
        condition: service_healthy
    healthcheck:
      test: ["CMD-SHELL", "curl -fsS --max-time 3 http://127.0.0.1:30120/dynamic.json >/dev/null && curl -fsS --max-time 3 http://127.0.0.1:30120/gf_db/sante | grep -Eq '^[1-9][0-9]*$$'"]
      interval: 5s
      timeout: 8s
      retries: 20
      start_period: 120s
  outils:
    image: *image-mariadb
    profiles: ["outils"]
    user: "0:0"
    network_mode: none
    read_only: true
    entrypoint: ["bash", "/recopier-volumes.sh", "/source", "/volumes"]
    volumes:
      - ../../scripts/recopier-volumes.sh:/recopier-volumes.sh:ro
      - .:/source:ro
      - restore-txdata:/volumes/txdata
      - restore-maps:/volumes/maps
      - restore-characters:/volumes/characters
      - restore-thumbs:/volumes/thumbs
      - restore-vehicles:/volumes/vehicles
      - restore-journal:/volumes/journal
      - restore-discordbot:/volumes/discordbot
networks:
  default:
  base:
    internal: true
volumes:
  restore-db:
    name: sol-restore-db
  restore-txdata:
    name: sol-restore-txdata
  restore-maps:
    name: sol-restore-maps
  restore-characters:
    name: sol-restore-characters
  restore-thumbs:
    name: sol-restore-thumbs
  restore-vehicles:
    name: sol-restore-vehicles
  restore-journal:
    name: sol-restore-journal
  restore-discordbot:
    name: sol-restore-discordbot
secrets:
  license_key:
    file: ../../secrets/license_key
  db_password:
    file: ../../secrets/db_password
  db_root_password:
    file: ../../secrets/db_root_password
```

Définir `RESTORE_IMAGE_REF` avec le digest de l'image à valider. Si la base ou
le compte portent un nom personnalisé, exporter également `MARIADB_DATABASE`
et `MARIADB_USER` dans ce shell. Sans surcharge, les deux valent `sol`.
Contrôler la configuration et refuser tout volume déjà présent pour éviter
de confondre les résultats de deux essais.

```bash
export RESTORE_IMAGE_REF='ghcr.io/compte/sol@sha256:...'
[[ "$RESTORE_IMAGE_REF" =~ @sha256:[0-9a-f]{64}$ ]]
readonly image_essai="$RESTORE_IMAGE_REF"
readonly base_essai="${MARIADB_DATABASE:-sol}"
readonly compte_essai="${MARIADB_USER:-sol}"
reprise() {
  docker compose -p sol-restore -f restore-compose.yml "$@"
}
reprise --profile outils config -q
existants="$(docker volume ls -q --filter 'name=^sol-restore-')"
test -z "$existants"
reprise --profile outils run --rm --no-deps outils --verifier
reprise up -d --wait mariadb
reprise exec -T mariadb sh -ec '
  MYSQL_PWD="$(cat /run/secrets/db_root_password)"
  export MYSQL_PWD
  exec mariadb -uroot --database="$MARIADB_DATABASE"
' < base.sql
```

L'import passe par l'entrée standard. Le dump extrait reste en mode privé
sur l'hôte. Contrôler la lecture avec le compte applicatif et relever les
comptages attendus avant le démarrage du jeu.

```bash
reprise exec -T mariadb sh -ec '
  MYSQL_PWD="$(cat /run/secrets/db_password)"
  export MYSQL_PWD
  exec mariadb --user="$MARIADB_USER" --database="$MARIADB_DATABASE" \
    -e "SELECT DATABASE(), CURRENT_USER(), COUNT(*), MAX(version) FROM gf_schema_version;
        SELECT COUNT(*) AS joueurs FROM gf_stats_players;
        SELECT COUNT(*) AS soldes FROM gf_coins;
        SELECT COUNT(*) AS garage FROM gf_player_vehicles;"
'
reprise --profile outils run --rm --no-deps outils
```

Le dernier appel vérifie les montages avant toute copie. Il compare ensuite
chaque arborescence à sa source et contrôle les propriétaires, y compris sur
les sous-dossiers. Exiger une ligne de réussite pour chaque famille présente.

| Source extraite | Volume d'essai | Propriétaire |
|---|---|---|
| `txdata/` | `sol-restore-txdata` | `10001:10001` |
| `maps/` | `sol-restore-maps` | `10001:10001` |
| `jeu/gf_lobby/data/` | `sol-restore-characters` | `10001:10001` |
| `jeu/gf_thumbs/thumbs/` | `sol-restore-thumbs` | `10001:10001` |
| `jeu/gf_vehicles/custom/` | `sol-restore-vehicles` | `10001:10001` |
| `jeu/gf_journal/reprise/` | `sol-restore-journal` | `10001:10001` |
| `discordbot/etat.json` | `sol-restore-discordbot` | `1000:1000` |

Si le lot contient le bot, définir `RESTORE_BOT_IMAGE_REF` avec le digest de
l'image Discord prévue. Vérifier la lecture avec son module de stockage sur
le volume d'essai, sans jeton et sans connexion à Discord.

```bash
if [ -d discordbot ]; then
  [[ "$RESTORE_BOT_IMAGE_REF" =~ @sha256:[0-9a-f]{64}$ ]]
  docker run --rm --network none --read-only --entrypoint node \
    --mount type=volume,source=sol-restore-discordbot,target=/app/data,readonly \
    "$RESTORE_BOT_IMAGE_REF" -e '
      const fs = require("node:fs");
      const fichier = "/app/data/etat.json";
      fs.accessSync(fichier, fs.constants.R_OK);
      const etat = require("./src/lib/stockage").ouvrir(fichier).donnees;
      console.log(etat.compteur, etat.giveaways.length);
    '
fi
```

## 4. Vérification applicative

```bash
reprise up -d --wait --wait-timeout 300 fxserver
reprise exec -T fxserver curl -fsS http://127.0.0.1:30120/gf_db/sante
reprise logs --no-color fxserver > fxserver.log
bash ../../scripts/verifier-journal-serveur.sh --exiger-db fxserver.log
reprise ps
```

- Exiger une version décimale identique au maximum de `gf_schema_version`
  avec l'image de la sauvegarde. Son journal doit confirmer `schéma à jour`
  sans migration rejouée. Une erreur de planification coupe la procédure.
- Rechercher une carte connue, une photo, une personnalisation et, si le lot
  les contient, les comptes txAdmin. Les personnages actifs se trouvent dans
  MariaDB. Contrôler aussi le compteur de tickets et les concours de
  `discordbot/etat.json` si présent.
- Pour préparer une migration, répéter sur une nouvelle copie avec le digest
  cible. Relire le registre après migration, puis démarrer l'image de secours
  sur ces mêmes données et vérifier les mêmes contrôles. Les instructions
  détaillées figurent dans [mise-a-jour.md](mise-a-jour.md).
- Une ancienne image sans sonde HTTP exige une répétition sur une version
  compatible qui expose la sonde avant toute remise en service.

Après validation, retirer uniquement le projet jetable et ses volumes, puis
revenir à la racine du déploiement.

```bash
reprise --profile outils down -v
cd ../..
```

## 5. Bascule en production

**Cette étape remplace les données de production.** Elle exige une décision
explicite de l'exploitant après l'essai réussi. Prévoir une fenêtre de
maintenance. Écarter les joueurs et les autres écritures pendant la bascule.
Garder le lot choisi hors de la rétention automatique avant de lancer une
nouvelle sauvegarde. Conserver cette copie de sécurité hors site.

Avant tout remplacement, contrôler que l'image définie dans le `.env` de
production est le digest éprouvé. Le nom de la base et le compte doivent
correspondre à l'essai, dans la configuration et dans MariaDB en cours.
Cette procédure vise la base du service Compose local avec `DB_HOST=mariadb`.
Si le bot doit redémarrer, épingler également le digest vérifié dans
`DISCORD_BOT_IMAGE_REF`. Tout écart exige de reprendre l'essai sur une copie.

```bash
unset IMAGE_REF MARIADB_DATABASE MARIADB_USER
prod() {
  docker compose -f docker-compose.yml -f docker-compose.prod.yml "$@"
}
bash scripts/verifier-cible-reprise.sh "$image_essai" "$base_essai" "$compte_essai"
bot_actif="$(prod --profile discord ps --status running -q discord-bot)"
bash scripts/sauvegarder.sh
prod --profile discord stop fxserver discord-bot
source_reprise="$PWD/restauration/$HORODATAGE"
test -s "$source_reprise/base.sql"
montages=()
for famille in txdata maps characters thumbs vehicles journal discordbot; do
  if [ "$famille" = journal ] && [ ! -d "$source_reprise/jeu/gf_journal/reprise" ]; then
    continue
  fi
  if [ "$famille" = discordbot ] && [ ! -d "$source_reprise/discordbot" ]; then
    continue
  fi
  docker volume inspect "sol-prod-$famille" >/dev/null
  montages+=(--mount "type=volume,source=sol-prod-$famille,target=/volumes/$famille")
done
image_outils="$(prod config --images mariadb)"
recopie() {
  docker run --rm --network none --read-only --user 0:0 --entrypoint bash \
    --mount "type=bind,source=$source_reprise,target=/source,readonly" \
    --mount "type=bind,source=$PWD/scripts/recopier-volumes.sh,target=/recopier-volumes.sh,readonly" \
    "${montages[@]}" "$image_outils" /recopier-volumes.sh /source /volumes "$@"
}
recopie --verifier
```

Vérifier sur l'hôte les volumes `sol-prod-txdata`, `sol-prod-maps`,
`sol-prod-characters`, `sol-prod-thumbs`, `sol-prod-vehicles`, `sol-prod-journal` et
`sol-prod-discordbot`. Les familles absentes d'un lot ancien restent intactes.
Confirmer séparément que les anciennes données conviennent au digest prévu.
Le SQL et la reprise de `gf_journal` doivent venir du même lot. Avec une
ancienne sauvegarde sans reprise, utiliser un volume de journal neuf et
conserver le précédent à l'écart avant de lancer une version récente.
Un journal d'une autre date pourrait rejouer des parties étrangères à la base.
N'exécuter la suite qu'après vérification de la base sélectionnée.

```bash
bash scripts/verifier-cible-reprise.sh "$image_essai" "$base_essai" "$compte_essai"
prod exec -T mariadb sh -ec '
  case "$MARIADB_DATABASE" in ""|*[!a-zA-Z0-9_]*) exit 1 ;; esac
  MYSQL_PWD="$(cat /run/secrets/db_root_password)"
  export MYSQL_PWD
  mariadb -uroot -e "DROP DATABASE IF EXISTS \`$MARIADB_DATABASE\`;
    CREATE DATABASE \`$MARIADB_DATABASE\` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;"
  exec mariadb -uroot --database="$MARIADB_DATABASE"
' < "$source_reprise/base.sql"

recopie --remplacer
prod up -d --wait mariadb fxserver
bash scripts/verifier-cible-reprise.sh "$image_essai" "$base_essai" "$compte_essai" --demarree
bash scripts/verifier-sante.sh
if [ -n "$bot_actif" ]; then
  prod --profile discord up -d --wait discord-bot
fi
```

En cas d'erreur, garder le serveur et le bot arrêtés et examiner la copie de
sécurité. Le remplacement de plusieurs volumes et de MariaDB n'est pas une
transaction unique.

## 6. Vérification finale

- `scripts/verifier-sante.sh` sort en 0, la version de `gf_db` correspond à
  l'image et le journal ne contient aucune erreur de migration.
- Un joueur se connecte et voit les cartes, ses personnages et son garage.
  Vérifier les photos et les personnalisations restaurées dans les menus.
- Si le panneau est actif, vérifier les comptes txAdmin. Si le profil Discord
  était actif, contrôler le démarrage du bot, le compteur de tickets et les
  concours.
- Conserver le lot initial et la copie de sécurité jusqu'à validation finale.
