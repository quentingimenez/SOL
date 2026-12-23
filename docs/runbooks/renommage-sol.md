# Runbook — Passage d'une installation « gunfight » à « sol »

**Objectif** : faire suivre à une installation existante le renommage du projet
en SOL ([ADR 0021](../adr/0021-renommage-sol.md)) sans perdre la base, les
comptes txAdmin, les maps, les photos ni les customs de véhicules.

**Périmètre** : toute installation créée avant le renommage, c'est-à-dire la
production (Unraid ou Docker Compose) et la préproduction. Une installation
neuve n'a rien à faire. Ce document cite les anciens noms : il en a besoin
pour dire quoi déplacer.

**Principe** : on **copie**, on ne déplace pas. Les anciens volumes, dossiers
et la base `gunfight` restent en place jusqu'à la vérification finale ; le
retour arrière consiste à relancer l'ancienne image sur les anciens noms.

**Prérequis** : une sauvegarde du jour
([restauration](restauration.md)), un créneau sans joueur (le serveur est
arrêté pendant toute l'opération), l'espace disque pour une seconde copie des
données.

## 1. Ce qui change de nom

| Élément | Avant | Après |
|---|---|---|
| dépôt GitHub | `quentingimenez/FiveMGunFight` | `quentingimenez/SOL` |
| image du jeu | `ghcr.io/quentingimenez/fivemgunfight` | `ghcr.io/quentingimenez/sol` |
| image du bot | `ghcr.io/quentingimenez/fivemgunfight-discord-bot` | `ghcr.io/quentingimenez/sol-discord-bot` |
| dossier des ressources dans l'image | `resources/[gunfight]/` | `resources/[sol]/` |
| base et utilisateur MariaDB | `gunfight` | `sol` |
| volumes de production | `gunfight-prod-*` | `sol-prod-*` |
| volumes de préproduction | `gunfight-staging-*` | `sol-staging-*` |
| volumes de développement | `gunfight_*` | `sol_*` |
| conteneurs Unraid | `Gunfight-FXServer`, `Gunfight-MariaDB`, `Gunfight-DiscordBot` | `SOL-FXServer`, `SOL-MariaDB`, `SOL-DiscordBot` |
| dossiers Unraid | `/mnt/user/appdata/fivemgunfight/` | `/mnt/user/appdata/sol/` |
| droit d'administration (ACE) | `gunfight.admin` | `sol.admin` |
| champ `source` de l'alerte de santé | `gunfight` | `sol` |

Les nouvelles images sont de **nouveaux paquets** GHCR : ils naissent privés.
Avant la migration, passer `sol` et `sol-discord-bot` en public dans les
réglages du paquet, ou authentifier l'hôte (`docker login ghcr.io`). Les
anciens paquets ne reçoivent plus de nouvelle version : une production pas
encore migrée garde donc sa dernière image d'avant le renommage, même après un
*Force Update*.

Un `add_ace … gunfight.admin` ou un filtre sur `source: gunfight` écrit à la
main hors du dépôt (txAdmin, récepteur d'alertes) se corrige à la main.

## 2. Arrêter le serveur

Unraid : arrêter `Gunfight-FXServer`, `Gunfight-DiscordBot`, puis
`Gunfight-MariaDB`. Docker Compose, depuis le dossier de déploiement, **avec les
fichiers d'avant le renommage** :

```bash
docker compose -f docker-compose.yml -f docker-compose.prod.yml down
```

`down` sans `-v` : les volumes restent.

## 3. Copier les données

### Docker Compose

```bash
for nom in txdata dbdata maps characters thumbs vehicles discordbot; do
  docker volume create "sol-prod-$nom"
  docker run --rm -v "gunfight-prod-$nom:/de:ro" -v "sol-prod-$nom:/vers" \
    mariadb:11.4 sh -c 'cp -a /de/. /vers/'
done
```

Un ancien volume absent (bot Discord jamais lancé, par exemple) est créé vide
par Docker au passage : c'est sans effet, il partira au ménage. Pour la
préproduction, même boucle avec `staging` à la place de `prod`, sans
`discordbot`.

### Unraid

```bash
cp -a /mnt/user/appdata/fivemgunfight /mnt/user/appdata/sol
```

Le dossier de données de MariaDB, s'il est ailleurs, ne bouge pas : seul le
conteneur change de nom.

## 4. Renommer la base et son utilisateur

Le volume copié contient encore une base et un utilisateur `gunfight`.
Dans le nouveau `.env`, passer `MARIADB_DATABASE` et `MARIADB_USER` à `sol`
avant de créer le conteneur. Ces valeurs ne renomment pas les données
existantes. Le contrôle SQL du déploiement s'en servira après le renommage.
Démarrer **MariaDB seule** avec les nouveaux fichiers et ouvrir un shell dedans.

```bash
docker compose -f docker-compose.yml -f docker-compose.prod.yml up -d --wait mariadb
docker compose -f docker-compose.yml -f docker-compose.prod.yml exec mariadb sh
```

(Unraid : `docker exec -it SOL-MariaDB sh`. Préproduction : mêmes commandes
avec `-f docker-compose.staging.yml` seul, ici et à l'étape 8.) Dans ce shell :

```sh
racine="${MARIADB_ROOT_PASSWORD:-$(cat /run/secrets/db_root_password)}"
mariadb -uroot -p"$racine" -e "CREATE DATABASE sol CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci"
mariadb-dump -uroot -p"$racine" --single-transaction --routines --triggers gunfight \
  | mariadb -uroot -p"$racine" sol
mariadb -uroot -p"$racine" -e "RENAME USER 'gunfight'@'%' TO 'sol'@'%'; GRANT ALL PRIVILEGES ON sol.* TO 'sol'@'%'; FLUSH PRIVILEGES"
```

Le mot de passe de l'utilisateur ne change pas. La base `gunfight` reste
intacte : elle sert au retour arrière.

Contrôle, toujours dans ce shell : les deux nombres doivent être égaux.

```sh
for base in gunfight sol; do
  mariadb -uroot -p"$racine" -N -e "SELECT COUNT(*) FROM $base.gf_stats_players"
done
```

## 5. Démarrer sous le nouveau nom

Dans `.env`, retirer ou corriger `DISCORD_BOT_IMAGE_REF` s'il cite l'ancien
nom. Si les variables de base ont changé après la création du conteneur,
recréer MariaDB avec ses nouveaux paramètres avant le déploiement. Suivre la
procédure de [mise à jour](mise-a-jour.md).

```bash
IMAGE_REF='ghcr.io/quentingimenez/sol@sha256:...' bash scripts/deployer.sh --force
```

Sans `--force`, le script affiche son plan. La base copiée a déjà un
historique. Si `backups/.image-precedente` désigne encore l'ancien dépôt ou
si les données exigent une migration, fournir `--image-secours` avec un digest
SOL testé sur le schéma cible selon le guide de [mise à jour](mise-a-jour.md).
Conserver à part l'ancienne référence avec les volumes d'origine.

Unraid : installer les gabarits `deploy/unraid/SOL-FXServer.xml` et
`deploy/unraid/SOL-DiscordBot.xml`, y reporter les valeurs des anciens
conteneurs (licence, mots de passe, identifiants admin, jeton du bot), avec
`MARIADB_DATABASE=sol`, `MARIADB_USER=sol` et les chemins
`/mnt/user/appdata/sol/...`, puis démarrer. Détail des champs :
[déploiement Unraid](deploiement-unraid.md).

## 6. Vérification

- les logs du jeu montrent `[gf_db] schéma à jour`, `[gf_stats] MariaDB
  connectée` et `Started resource gf_...` pour chaque ressource, sans
  `SCRIPT ERROR` ;
- `bash scripts/verifier-sante.sh` sort en code 0 (Docker Compose) ;
- en jeu : un admin ouvre le panneau F10 (droit `sol.admin`), un joueur
  retrouve son personnage, ses statistiques et ses armes, une map créée avant
  la migration est proposée, les photos des menus s'affichent ;
- txAdmin accepte les comptes existants.

## 7. Retour arrière

Arrêter la pile, puis relancer l'ancienne image avec les anciens fichiers
Compose (ou les anciens conteneurs Unraid) : anciens volumes, anciens dossiers
et base `gunfight` n'ont pas été modifiés. L'utilisateur MariaDB n'a changé de
nom que dans le volume copié.

Exception, sur Unraid : si le dossier de données de MariaDB n'était pas sous
`appdata/fivemgunfight`, il n'a pas été copié et c'est l'unique exemplaire qui
porte l'utilisateur `sol`. Avant de relancer les anciens conteneurs, lui rendre
son nom depuis le conteneur MariaDB :

```sh
mariadb -uroot -p"$MARIADB_ROOT_PASSWORD" -e "RENAME USER 'sol'@'%' TO 'gunfight'@'%'; FLUSH PRIVILEGES"
```

## 8. Ménage

Après quelques jours sans incident et une sauvegarde faite sous le nouveau
nom :

```bash
docker compose -f docker-compose.yml -f docker-compose.prod.yml exec mariadb \
  sh -c 'mariadb -uroot -p"${MARIADB_ROOT_PASSWORD:-$(cat /run/secrets/db_root_password)}" -e "DROP DATABASE gunfight"'
docker volume ls --format '{{.Name}}' | grep '^gunfight'
```

Supprimer ensuite, un par un et après relecture de la liste, les volumes
`gunfight-*` (`docker volume rm <nom>`) ou le dossier
`/mnt/user/appdata/fivemgunfight`. Cette étape est la seule qui ne se défait
pas.
