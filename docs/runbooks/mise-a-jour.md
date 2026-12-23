# Runbook — Mise à jour

**Objectif** : déployer une nouvelle image sans interruption prolongée, avec un
retour arrière immédiat possible.

**Principe** : la production ne construit rien et ne déploie jamais un tag
mutable. On déploie un **digest** `@sha256:…`, validé d'abord en préproduction.

Une CI verte, un digest publié sur GHCR et une sauvegarde récente sont
nécessaires. Sur le VPS, installer Python 3.10+, `flock`, Docker Compose v2 et
les scripts listés dans [mise en ligne](../mise-en-ligne.md).

## 0. Migrer les volumes avant le premier démarrage non-root

Le conteneur tourne désormais avec l'utilisateur `fivem` (uid 10001). Un volume
`sol-prod-txdata` ou `sol-prod-maps` créé par l'ancienne image root
appartient encore à `root` : FXServer ne pourra pas y écrire. Fais cette
migration **une seule fois**, serveur arrêté, avant le premier `up` de l'image
durcie :

```bash
docker compose -f docker-compose.yml -f docker-compose.prod.yml stop fxserver
docker run --rm \
  -v sol-prod-txdata:/data/txdata \
  -v sol-prod-maps:/data/maps \
  --user 0:0 --entrypoint sh \
  debian:bookworm-slim@sha256:e67eeead736ff7bbe258ef088bff683635c561b1fcfefad0806c1df4ab49ce0e \
  -c 'chown -R 10001:10001 /data/txdata /data/maps && ls -ld /data/txdata /data/maps'
```

Vérifie que les deux lignes affichent `10001 10001`. Un volume neuf créé par
l'image durcie hérite déjà du bon propriétaire : la commande est sans effet.
Si tu utilises d'autres noms de volumes, adapte-les ; ne touche jamais aux
volumes d'un autre environnement.

## 1. Identifier le digest

```bash
docker buildx imagetools inspect ghcr.io/<compte>/sol:v1.2.3
```

Relève la ligne `Digest: sha256:…` et forme la référence complète :

```bash
export IMAGE='ghcr.io/<compte>/sol@sha256:<64 hex>'
```

Un tag seul est refusé par `deployer.sh` : il peut être réécrit et rend le
déploiement impossible à reproduire.

## 2. Valider en préproduction

```bash
export STAGING_IMAGE_REF="$IMAGE"
export TXADMIN=false MAX_PLAYERS=48
docker compose -f docker-compose.staging.yml pull
docker compose -f docker-compose.staging.yml up -d --wait
docker compose -f docker-compose.staging.yml logs --tail=200 fxserver
HEALTH_URL=http://127.0.0.1:30121/dynamic.json \
  GF_DB_HEALTH_URL=http://127.0.0.1:30121/gf_db/sante \
  SANTE_STATE_FILE=backups/.sante-staging ALERT_WEBHOOK= \
  SANTE_COMPOSE_FILES=docker-compose.staging.yml bash scripts/verifier-sante.sh
```

La préproduction écoute sur **30121** (jeu). Le port **127.0.0.1:40121** est
réservé à txAdmin, désactivé pour ce démarrage sur un volume neuf. Vérifie
`Started resource gf_…`, une connexion sur `connect 127.0.0.1:30121`, puis :

```bash
docker compose -f docker-compose.staging.yml down
unset TXADMIN MAX_PLAYERS
```

Garde `STAGING_IMAGE_REF` définie pour `logs` et `down` : Compose résout tout
le modèle à chaque commande, même sans recréer de conteneur.

Vérifier le démarrage de MariaDB sur un volume neuf puis sur le même volume
réutilisé. L'image officielle ajuste le propriétaire et démarre sous l'identité
mysql. La préproduction conserve pour cela les capacités par défaut de Docker
et `no-new-privileges`, comme le socle de production. FXServer reste sans
capacité Linux.

## 3. Sauvegarder

```bash
bash scripts/sauvegarder.sh
```

Note le dossier produit. Sans sauvegarde récente, arrête la procédure.

### Répéter une migration et son retour

Quand une image ajoute des migrations, préparer un autre digest du même dépôt
avec **le même registre SQL que la cible** et un code applicatif de secours
validé sur ces données. Définir `SECOURS` avec ce digest. Ne jamais modifier les
sommes déjà enregistrées en base pour permettre un retour. La cible et le
secours doivent tous deux exposer `/gf_db/sante`. Une ancienne image sans
sonde ne convient pas, même avec un registre SQL identique.

Sur une copie jetable de la sauvegarde, suivre les étapes 1 à 3 du guide de
[restauration](restauration.md). Dans son shell, démarrer successivement la
cible, la cible une deuxième fois puis le secours, sur la même base. Exécuter
les contrôles après chaque démarrage.

```bash
for reference in "$IMAGE" "$IMAGE" "$SECOURS"; do
  export RESTORE_IMAGE_REF="$reference"
  reprise up -d --wait --wait-timeout 300 --force-recreate --no-deps fxserver
  reprise logs --no-color fxserver > fxserver.log
  bash ../../scripts/verifier-journal-serveur.sh --exiger-db fxserver.log
  reprise exec -T fxserver curl -fsS http://127.0.0.1:30120/gf_db/sante
  reprise exec -T mariadb sh -ec '
    MYSQL_PWD="$(cat /run/secrets/db_password)"
    export MYSQL_PWD
    exec mariadb --user="$MARIADB_USER" --database="$MARIADB_DATABASE" \
      -e "SELECT version, somme FROM gf_schema_version ORDER BY version"
  '
done
```

Le premier démarrage doit appliquer uniquement les migrations attendues.
Les suivants conservent les mêmes lignes, les données et le même numéro
publié par `gf_db`. À la fin de l'essai, suivre l'étape 4 du guide pour
retirer la pile jetable. Sans image de secours compatible, reporter la
migration et conserver la production existante.

## 4. Répéter à blanc en production

```bash
IMAGE_REF="$IMAGE" bash scripts/deployer.sh --dry-run
```

Le script affiche les commandes, vérifie le format du digest et ne modifie
rien. Contrôle les deux URL de santé et les digests. En cas de migration,
ajouter `--image-secours "$SECOURS"` dès cette répétition.

## 5. Déployer

```bash
options=()
if [ -n "${SECOURS:-}" ]; then options+=(--image-secours "$SECOURS"); fi
IMAGE_REF="$IMAGE" bash scripts/deployer.sh --force "${options[@]}"
```

Le script identifie le conteneur actif, son ID d'image et le digest de ce
dépôt. Une erreur d'inspection bloque la procédure. Il vérifie les signatures
`cosign` configurées et interrompt le déploiement si le téléchargement échoue,
même si l'image existe en cache.

Avant le premier `up`, il lit le registre des images sans les démarrer et
compare les versions et sommes à `gf_schema_version`. Les historiques à trou,
plus récents ou divergents sont refusés. Si un volume de base existe sans
conteneur MariaDB, démarrer d'abord `mariadb` seul pour permettre la lecture.
Le secours validé est mémorisé dans `backups/.image-precedente`. Avec une base
existante, si FXServer manque, est en panne ou porte déjà le digest demandé,
le script recontrôle le secours mémorisé avant de le réutiliser. Un digest étranger
au dépôt ou incompatible impose de fournir un autre `--image-secours`.
Un registre vide dans une base qui contient des tables bloque le déploiement.
Seule une installation neuve réussie, sans conteneur précédent, sans historique
et sans secours choisi, efface une référence périmée.

Après `up`, le script contrôle l'ID d'image, l'état Docker, `dynamic.json`,
la version publiée par `/gf_db/sante` et le registre réellement appliqué.
Il met `IMAGE_REF` à jour dans `.env` après validation. Sur échec de démarrage
ou de santé, il relit la base avant toute tentative de retour sur le digest
local de secours. Les migrations déjà présentes avant la tentative doivent
toutes rester en tête du registre, avec leurs sommes d'origine. Une ligne
disparue impose une intervention manuelle. Le code de sortie reste non nul,
même si les mêmes contrôles confirment le rétablissement du service.

## 6. Vérifier

```bash
bash scripts/verifier-sante.sh
docker compose -f docker-compose.yml -f docker-compose.prod.yml ps
docker compose -f docker-compose.yml -f docker-compose.prod.yml logs --tail=200 fxserver
```

Puis, côté joueur : connexion, une manche, vérification des maps et des comptes
txAdmin. Ne considère pas le déploiement terminé tant que ces contrôles ne sont
pas passés.

## 7. Revenir en arrière

```bash
bash scripts/deployer.sh --force --rollback
```

Avant tout téléchargement du retour, le script compare le dépôt du digest
mémorisé aux références `IMAGE_REF` du shell et de `.env` quand elles sont
définies. Utiliser un digest littéral du même dépôt. En l'absence de
conteneur FXServer, il faut au moins une référence indépendante du fichier
de secours. Le retour refuse les options `--image-ref` et `--image-secours`,
y compris à blanc.

Pendant le retour, le fichier conserve la cible de la tentative. Le script
n'y inscrit le digest quitté que si cette image était saine, que le retour
est confirmé et que `.env` a été mis à jour. Si le conteneur manquait ou
était en panne, le fichier peut donc désigner l'image rétablie.

Si `backups/.image-precedente` manque, utiliser un digest de secours vérifié
sur le schéma effectivement présent.

```bash
IMAGE_REF='ghcr.io/...@sha256:...' bash scripts/deployer.sh --force
```

Un retour d'image conserve les données. Si la base est corrompue ou le schéma
incompatible, suspendre les écritures et suivre [la restauration](restauration.md).

## 8. Vérification finale

- `scripts/verifier-sante.sh` code 0 ;
- `docker compose ... ps` : `fxserver` et `mariadb` `healthy` ;
- les joueurs se connectent, une manche démarre ;
- le digest affiché par `docker inspect` correspond à `$IMAGE` ;
- le digest compatible reste dans `backups/.image-precedente` pour un retour
  ultérieur ;
- la préproduction est arrêtée et ses volumes peuvent être supprimés.
