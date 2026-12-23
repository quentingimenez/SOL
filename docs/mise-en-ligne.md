# Mettre le serveur en ligne et l'exploiter

Déployer sur un VPS l'image publiée par la CI, la mettre à jour, revenir en
arrière, sauvegarder et restaurer. Ce document donne la vue d'ensemble ; les
procédures pas à pas du jour de l'incident sont les
[runbooks](README.md#exploitation).

## Mettre le serveur en ligne (VPS)

La production **ne clone pas le dépôt et ne construit rien** : elle télécharge l'image
publiée sur GitHub Container Registry (GHCR) par la CI. Le dossier de déploiement ne
contient que :

- `docker-compose.yml`, `docker-compose.prod.yml` et, pour les essais, `docker-compose.staging.yml`
- `.env.example` (modèle) et `.env` (configuration, dont `IMAGE_REF`) ;
- `docker/` (`mariadb.cnf` et `db/init/`, montés par le socle ; le schéma vient des migrations de `gf_db`, pas de `db/init/`) ;
- `scripts/` avec `deployer.sh`, `schema_image.py`, `verifier-sante.sh`,
  `verifier-journal-serveur.sh`, `sauvegarder.sh`, `archives_sol.py`,
  `restaurer.sh`, `recopier-volumes.sh` et `verifier-cible-reprise.sh`,
  ainsi que `docs/runbooks/`.

L'image fournit `server-data/`. Les volumes persistants préservent les
données créées en jeu. Les scripts utilisent Bash, Python 3.10+ avec sa
bibliothèque standard, `flock`, les outils GNU usuels, `tar`, `gzip` et
`curl` ou `wget`.

1. Loue un VPS Linux (Ubuntu/Debian) avec disque NVMe. Ordre de grandeur :
   **4 vCPU / 8 Go** pour une trentaine de joueurs simultanés, **8 vCPU / 16 Go**
   pour viser plusieurs centaines de places.
2. Installe Docker : `curl -fsSL https://get.docker.com | sh`
3. Crée un dossier de déploiement (par exemple `/opt/sol`) et copies-y les fichiers
   listés ci-dessus depuis ton poste (WinSCP, `scp`). Git n'est pas nécessaire sur le VPS.
4. L'image GHCR est **privée** : connecte-toi avec un token GitHub limité à
   `read:packages` (Settings → Developer settings → Personal access tokens).
   ```
   echo "$GHCR_TOKEN" | docker login ghcr.io -u TON_COMPTE --password-stdin
   ```
   Ne mets jamais ce token dans `.env`, dans une commande enregistrée ou dans le dépôt.
5. Copier `.env.example` dans `.env`, régler `MAX_PLAYERS` et préparer les
   [fichiers secrets](../docker/secrets.exemple/README.md) de production.
   Renseigner `IMAGE_REF` dans `.env` et fournir ce même digest au script.
   ```
   export IMAGE_REF='ghcr.io/compte/sol@sha256:0123456789abcdef...'
   ```
   Le digest se lit avec `docker buildx imagetools inspect ghcr.io/compte/sol:v1.2.3`
   (ligne `Digest`). Un tag peut être réécrit ; le digest non.
6. Contrôle le plan, puis déploie :
   ```
   bash scripts/deployer.sh --dry-run
   bash scripts/deployer.sh --force
   ```
   Le script vérifie le digest et le registre de migrations, puis contrôle
   l'identité de l'image, Docker, `dynamic.json` et `/gf_db/sante`. Il actualise
   la ligne `IMAGE_REF` de `.env` après succès. Retirer ensuite la surcharge
   du shell avec `unset IMAGE_REF` pour laisser Compose lire cette ligne.
7. Ouvre seulement les ports **30120 TCP et UDP** dans le pare-feu du VPS : c'est tout
   pour le jeu. txAdmin (40120) n'écoute que sur la boucle locale ; pour y accéder, vois
   le tunnel SSH du [panneau txAdmin](installation.md#panneau-web-txadmin).
8. Les joueurs se connectent avec `connect IP_DU_VPS` (ou via la liste des serveurs FiveM).

Les volumes de production s'appellent **`sol-prod-txdata`** (comptes txAdmin),
**`sol-prod-dbdata`** (base MariaDB), **`sol-prod-maps`** (`maps.json`),
**`sol-prod-characters`** (ancien fichier des personnages, importé en base), **`sol-prod-thumbs`** (photos des menus,
`/thumbs`), **`sol-prod-vehicles`** (véhicule de base et customs),
**`sol-prod-journal`** (reprise des parties) et
**`sol-prod-discordbot`** (état des tickets et concours du bot). Ils
sont distincts de ceux du développement (`sol_txdata`, `sol_dbdata`) : lancer
le mauvais fichier Compose ne peut donc pas écrire dans l'autre environnement.

Au premier démarrage, la base est initialisée par MariaDB et Docker recopie le contenu
de l'image dans le volume `maps` neuf. Si le volume existait déjà mais sans `maps.json`
(volume préparé à la main, ancien déploiement), `docker/entrypoint.sh` copie le modèle
fourni par l'image (amorçage automatique, activé par `GF_SEED_MAPS: "true"` dans la
surcouche prod). Les photos et les customs de véhicules sont **complétées** à chaque
démarrage (`GF_SEED_DATA: "true"`) : ce que l'image apporte de nouveau (une photo ajoutée au
dépôt, par exemple) est copié dans le volume, sans jamais écraser ce qui a été fait en jeu.
Ne supprime pas ces volumes : `down -v` efface la base, txAdmin et les
maps. Si tu reprends des données d'un ancien déploiement, copie-les dans les volumes,
conteneurs arrêtés, **avant** le premier démarrage.

**Mise à jour** : quand un tag `v*` est publié, la CI produit l'image et son
digest. Valide-le en préproduction (`docker-compose.staging.yml`), sauvegarde,
puis déploie :

```
IMAGE_REF='ghcr.io/compte/sol@sha256:...' bash scripts/deployer.sh --dry-run
IMAGE_REF='ghcr.io/compte/sol@sha256:...' bash scripts/deployer.sh --force
```

Lors d'une migration, fournir `--image-secours <digest>` avec une image du
même dépôt éprouvée sur le nouveau schéma. Le script mémorise le digest
compatible dans `backups/.image-precedente` et contrôle le rétablissement du
service après un retour automatique. Suivre la [procédure de mise à jour](runbooks/mise-a-jour.md).

Pour revenir au digest compatible, utiliser
`bash scripts/deployer.sh --force --rollback`. Un changement d'image conserve
les volumes. En cas d'échec, suivre le [guide d'incident](runbooks/incident.md).

Sur **Unraid**, monte séparément les six dossiers persistants de FXServer
`gf_maps/data`, `gf_lobby/data`, `gf_thumbs/thumbs`, `gf_vehicles/custom`,
`gf_journal/reprise` et `txData`. Monter tout `server-data` masquerait les
ressources de l'image et figerait le badge du lobby. Suis le
[guide de déploiement Unraid](runbooks/deploiement-unraid.md) pour la migration.

Une installation créée avant le renommage du projet en SOL (volumes
`gunfight-prod-*`, base `gunfight`) se migre une fois, avant de recevoir une
image récente : [runbooks/renommage-sol.md](runbooks/renommage-sol.md).

La préproduction se lance avec une image désignée par digest et n'expose pas
les ports de production :

```
export STAGING_IMAGE_REF='ghcr.io/compte/sol@sha256:...'
export TXADMIN=false MAX_PLAYERS=48
docker compose -f docker-compose.staging.yml up -d --wait
docker compose -f docker-compose.staging.yml down   # sans -v : volumes conservés
unset TXADMIN MAX_PLAYERS
```

La variable `STAGING_IMAGE_REF` doit rester définie pour **toutes** les
commandes Compose sur ce fichier, y compris `logs` et `down` : Compose résout
le modèle entier à chaque appel.

## Sauvegarde et restauration

Depuis le dossier de déploiement (avec `.env` et les deux fichiers Compose) :

```
bash scripts/sauvegarder.sh
```

Le script publie `backups/<horodatage>/` après contrôle des archives
`base.sql.gz` (dump MariaDB), `txdata.tar.gz` (txAdmin), `maps.tar.gz` (cartes)
et `jeu.tar.gz` (anciens personnages, photos, véhicules et reprise du journal).
Avec `TXADMIN=false` dans le conteneur et un volume vierge, le lot indique
`txadmin=non` et omet `txdata.tar.gz`. Les comptes existants sont toujours
sauvegardés, même si le panneau est désactivé.
Le journal est copié avant le dump SQL. Si un lot a été validé entre les deux,
sa clé empêche un doublon lors de la reprise. Si le bot tourne,
une lecture de son fichier d'état atomique produit aussi `discordbot.tar.gz`.
Le lot contient `format-sol-v2` et `manifeste.sha256`. Il utilise la surcouche
prod et exige `IMAGE_REF`. Une tentative à la même seconde échoue sans
réécrire le lot existant.

Options facultatives :

- `AGE_RECIPIENT=age1…` : chiffre chaque archive en `.age` et supprime le clair ;
- `RCLONE_REMOTE=s3:bucket/sol` : copie le dossier horodaté hors site ;
- verrou `backups/.sauvegarde.lock` : refuse deux sauvegardes simultanées.

La rétention conserve les **14 sauvegardes quotidiennes** les plus récentes
(une par jour) et les **4 hebdomadaires** les plus récentes (une par semaine
ISO). Elle garde aussi le dernier lot avec Discord et le dernier avec txAdmin.
Si le bot repart avec un état vierge, le dernier lot qui contient un compteur
positif, un message de règlement ou des concours reste disponible.
Elle vérifie le manifeste et relit les archives en clair. Pour les archives
chiffrées, elle compare le manifeste à l'empreinte locale enregistrée dans
`.controle-age-<horodatage>` lors de la publication. Pour Discord, ce fichier
indique aussi si l'état contenait des données. Garde ce fichier dans la
racine des sauvegardes. Une trace absente, incomplète ou différente exclut le lot de la
rétention automatique. Les anciens formats, les dossiers incomplets et les
voisins restent intacts. Les archives `*.age` et `backups/` sont ignorés par Git.

Pour vérifier une sauvegarde sans rien écraser :

```
bash scripts/restaurer.sh --verifier backups/<horodatage>
```

Pour l'extraire hors production et l'importer dans une pile jetable
(`sol-restore`, volumes séparés, aucun port publié) :

```
bash scripts/restaurer.sh --oui --destination restauration/<horodatage> backups/<horodatage>
```

La procédure complète, y compris la bascule réelle en production, est dans
[runbooks/restauration.md](runbooks/restauration.md). Le script
`restaurer.sh` ne touche **jamais** aux volumes `sol-prod-*`.

## Outils d'exploitation et runbooks

Les outils d'exploitation vivent dans `scripts/` et sont documentés par des
runbooks courts, à suivre le jour de l'incident plutôt qu'à réinventer :

| Besoin | Outil | Runbook |
|---|---|---|
| constater une panne | `scripts/verifier-sante.sh` | [incident](runbooks/incident.md) |
| déployer un digest | `scripts/deployer.sh` | [mise à jour](runbooks/mise-a-jour.md) |
| sauvegarder | `scripts/sauvegarder.sh` | [restauration](runbooks/restauration.md) |
| vérifier/extraire une sauvegarde | `scripts/restaurer.sh` | [restauration](runbooks/restauration.md) |
| remplacer un secret | procédures manuelles | [rotation](runbooks/rotation-secrets.md) |
| vérifier la protection de `main` | `gh api repos/quentingimenez/SOL/rulesets` | [protection](protection-branche.md) |

## Structure cible

```
production   docker-compose.yml + docker-compose.prod.yml, digest GHCR
préprod      docker-compose.staging.yml, projet sol-staging, ports 30121/40121
sauvegardes  backups/ (14 quotidiennes + 4 hebdomadaires, chiffrement age optionnel)
restauration restauration/ (extraction locale, pile jetable sol-restore)
décisions    docs/adr/ (protection de branche, FXServer épinglé, méthode, architecture cible, charte NUI)
```

## État réel à ne pas surinterpréter

- la protection GitHub de `main` est **active** (ruleset « Protection de
  main », dépôt public) ;
- `cosign` est appelé s'il est présent au déploiement, mais la CI ne signe pas
  encore les images ; FXServer est en revanche épinglé par `.fxserver-version`
  (URL + SHA256) et l'image est scannée par Trivy sur les PR et sur chaque
  image publiée ;
- le conteneur tourne en **non-root** (`fivem`, uid 10001) avec `cap_drop: ALL`
  et `no-new-privileges` ; le système de fichiers n'est pas encore monté en
  `read_only` ;
- la préproduction monte les **mêmes secrets** que la production (licence,
  mots de passe base, clé Steam), mais dans des volumes et des noms distincts.
  Ne la lance pas en parallèle sans accepter le partage de la licence et des
  identifiants de base ;
- les volumes `sol-prod-*` créés avant le passage non-root appartiennent à
  `root` : avant le premier démarrage durci, applique la procédure de migration
  décrite dans [runbooks/mise-a-jour.md](runbooks/mise-a-jour.md).
