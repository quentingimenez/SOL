<div align="center">

<img src="server-data/resources/%5Bsol%5D/gf_lobby/html/img/sol-logo.png" alt="Logo SOL" width="180">

# SOL

**Serveur FiveM PvP : Attaque de zone et Redzone, sans framework, livré dans Docker.**

[![Qualité](https://github.com/quentingimenez/SOL/actions/workflows/qualite.yml/badge.svg?branch=main)](https://github.com/quentingimenez/SOL/actions/workflows/qualite.yml)
[![Docker](https://github.com/quentingimenez/SOL/actions/workflows/docker.yml/badge.svg?branch=main)](https://github.com/quentingimenez/SOL/actions/workflows/docker.yml)

[Modes de jeu](#modes-de-jeu) · [Fonctionnalités](#fonctionnalités) · [Démarrage rapide](#démarrage-rapide) · [Documentation](#documentation) · [Contribuer](#contribuer)

</div>

SOL est un serveur [FiveM](https://fivem.net) pour GTA V consacré au combat entre
joueurs. Il est « standalone » : ni ESX ni QBCore, seulement ses propres
ressources Lua et leurs interfaces. Le serveur de jeu, la base MariaDB et le
panneau txAdmin tournent dans Docker, en local comme en production.

## Modes de jeu

| Mode | Principe |
|---|---|
| **Attaque de zone** | 20 à 30 joueurs. Une équipe attaque une zone, l’autre la défend. Chacun choisit 2 armes, les défenseurs se placent, puis la zone s'ouvre. La dernière équipe en vie gagne la manche, sans réapparition. La première à 2 manches gagne le match. |
| **Domination** | 12 à 20 joueurs. Les deux équipes capturent des drapeaux et marquent des points en les gardant. À égalité à 200, le premier avantage décide de la victoire. |
| **Redzone** | Chacun pour soi, jusqu'à 100 joueurs, par parties de 10 minutes. On ne peut tirer et être touché que dans la zone. Podium à la fin, puis nouvelle partie sur la map suivante. |

Règles complètes, touches et commandes : [docs/jouer.md](docs/jouer.md).

## Fonctionnalités

- **Lobby** avec création du personnage, escouade de 10 joueurs maximum, invitations, recherche de match et vote de la carte.
- **Combat** : HUD de vie, de kevlar et d'armes, kill feed, chiffres de dégâts, classement sur TAB et killcam vidéo.
- **Progression** : casier d'armes et de voitures, pass de combat saisonnier, statistiques enregistrées en base.
- **Éditeur de maps** : zones d'attaque et redzones tracées en jeu, en vue du ciel, avec `/editor`.
- **Administration** : panneau F10, rôles, bannissements, journal des actions, écran des joueurs en direct.
- **Discord** : accès au jeu réservé aux membres du serveur Discord, bot de bienvenue, de tickets et de giveaways.
- **Exploitation** : image publiée par la CI, déploiement par digest avec retour arrière, sauvegarde et restauration par script.

## Démarrage rapide

Il te faut GTA V avec [FiveM](https://fivem.net),
[Docker Desktop](https://www.docker.com/products/docker-desktop/) et une clé de
licence serveur créée sur le [portail Cfx.re](https://portal.cfx.re).

1. Double-clique sur `start.bat` : il crée le fichier `.env` et l'ouvre.
2. Dans `.env`, mets ta clé après `LICENSE_KEY=` et change les deux mots de passe `MARIADB_…`.
3. Relance `start.bat` et attends le démarrage des modes et la confirmation du schéma par `gf_db`.
4. Dans FiveM, appuie sur **F8** et tape `connect 127.0.0.1:30120`.

La suite (devenir administrateur, txAdmin, base de données, réglages) est dans
le [guide d'installation](docs/installation.md). Un blocage ? Regarde le
[dépannage](docs/depannage.md).

## Documentation

| Tu veux… | Lis |
|---|---|
| installer le serveur et le régler | [Installation](docs/installation.md) |
| connaître les règles, les commandes et l'éditeur de maps | [Jouer](docs/jouer.md) |
| résoudre un problème | [Dépannage](docs/depannage.md) |
| mettre le serveur en ligne, sauvegarder, restaurer | [Mise en ligne](docs/mise-en-ligne.md) |
| suivre une procédure d'exploitation | [incident](docs/runbooks/incident.md) · [restauration](docs/runbooks/restauration.md) · [mise à jour](docs/runbooks/mise-a-jour.md) · [rotation des secrets](docs/runbooks/rotation-secrets.md) · [Unraid](docs/runbooks/deploiement-unraid.md) · [renommage en SOL](docs/runbooks/renommage-sol.md) |
| comprendre comment le serveur est assemblé | [Architecture](docs/architecture.md) · [Fichiers du projet](docs/arborescence.md) |
| tester et déboguer en local | [Accès, débogage et tests](docs/debug-test.md) |
| savoir ce que la CI vérifie | [Qualité](docs/qualite.md) |
| voir ce qui est prévu | [Fonctionnalités à venir](docs/must-have.md) |

Tous les documents sont listés dans l'[index de la documentation](docs/README.md).

<details>
<summary>Les ressources du serveur</summary>

| Ressource | Rôle |
|---|---|
| `gf_core` | modes, apparition, armes, morts, anti-tir sur coéquipier |
| `gf_db` | migrations du schéma MariaDB au démarrage |
| `gf_lobby` | création de personnage, escouade, invitations, choix du mode |
| `gf_attack` | mode Attaque de zone |
| `gf_nuketown` | Carte de Domination, à recharger uniquement sans joueur connecté |
| `gf_domination` | Domination sur Nuketown, dès 12 joueurs |
| `gf_redzone` | mode Redzone |
| `gf_maps` | éditeur de maps en jeu (`/editor`) |
| `gf_ui` | HUD, kill feed, dégâts, multi-kills, sons, classement |
| `gf_killcam` | killcam : la victime revoit la vidéo de l'écran de son tueur |
| `gf_menu` | menu pause (Échap) : profil, règlement, Discord, quitter |
| `gf_loadscreen` | écran de chargement |
| `gf_inventory` | armes possédées et équipées par joueur |
| `gf_vehicles` | véhicules ajoutés au serveur |
| `gf_weapons` | armes ajoutées au serveur |
| `gf_thumbs` | photos des menus, prises en jeu |
| `gf_stats` | statistiques persistantes |
| `gf_pass` | pass de combat saisonnier |
| `gf_journal` | journal brut des matchs |
| `gf_audit` | audit passif de la vie, des soins et des déplacements |
| `gf_admin` | panneau d'administration (F10) |
| `gf_screen` | écran en direct des joueurs pour les admins |
| `gf_discord` | accès réservé aux membres du serveur Discord |
| `gf_testbridge` | passerelle de test des interfaces, en développement uniquement |

Dépendances et ordre de démarrage : [docs/architecture.md](docs/architecture.md#ressources-fivem).

</details>

<details>
<summary>Les décisions d'architecture (ADR)</summary>

| ADR | Sujet |
|---|---|
| [0001](docs/adr/0001-protection-branche.md) | protection de `main` |
| [0002](docs/adr/0002-fxserver-epingle.md) | FXServer épinglé par URL et SHA256 |
| [0003](docs/adr/0003-methode-de-developpement.md) | méthode de développement |
| [0004](docs/adr/0004-architecture-cible.md) | architecture cible |
| [0005](docs/adr/0005-charte-graphique-nui.md) | charte graphique des interfaces |
| [0006](docs/adr/0006-killcam-video.md) | killcam vidéo (remplacé par 0012) |
| [0007](docs/adr/0007-genre-modifiable.md) | genre du personnage modifiable |
| [0008](docs/adr/0008-bot-discord.md) | bot Discord et accès réservé aux membres |
| [0009](docs/adr/0009-pack-voitures-hors-git.md) | pack de voitures hors du dépôt Git |
| [0010](docs/adr/0010-hud-combat-jauges-et-trefle.md) | HUD de combat |
| [0011](docs/adr/0011-sans-degats-de-chute.md) | pas de dégâts de chute |
| [0012](docs/adr/0012-killcam-video-pov.md) | killcam : vraie vidéo du joueur |
| [0013](docs/adr/0013-classement-touche-tab.md) | classement sur TAB |
| [0014](docs/adr/0014-pass-de-combat-v1.md) | pass de combat v1 |
| [0015](docs/adr/0015-boutique-v1-sans-paiement-reel.md) | boutique v1 sans paiement réel |
| [0016](docs/adr/0016-redzone-100-places.md) | redzone à 100 places |
| [0017](docs/adr/0017-personnages-en-base.md) | personnages en base |
| [0018](docs/adr/0018-roles-et-bannissements.md) | rôles et bannissements |
| [0019](docs/adr/0019-quitter-un-combat.md) | quitter un combat compte comme une mort |
| [0020](docs/adr/0020-preferences-affichage-sur-le-poste.md) | préférences d'affichage sur le poste |
| [0021](docs/adr/0021-renommage-sol.md) | le projet s'appelle SOL |
| [0024](docs/adr/0024-ecran-admin-direct.md) | direct admin en VP8 et budget réseau partagé avec la killcam |
| [0026](docs/adr/0026-killcam-binaire.md) | transfert binaire de la killcam et relecture des archives |
| [0027](docs/adr/0027-fluidite-ecran-admin.md) | reprise du direct admin et fermeture de la visionneuse |
| [0028](docs/adr/0028-protection-addons.md) | limiter les fichiers transmis et refuser les armes sans attribution |
| [0030](docs/adr/0030-ecriture-ressources.md) | Vérifier les écritures des cartes, du véhicule et des photos |
| [0031](docs/adr/0031-parties-escouades.md) | escouades intactes, équilibrage des équipes et parties de test |
| [0032](docs/adr/0032-reprise-journal.md) | rattachement des parties et reprise du journal |
| [0033](docs/adr/0033-compte-cfx.md) | clé de compte Cfx.re, UID public et réconciliation des règlements |

Statut de chaque décision et modèle d'ADR : [docs/adr/README.md](docs/adr/README.md).

</details>

## Structure du dépôt

```text
server-data/   configuration FiveM et ressources du jeu (resources/[sol]/)
docker/        démarrage du conteneur, réglages MariaDB, image de vérification
scripts/       vérification, déploiement, sauvegarde, outils de développement
tests/         tests automatiques du dépôt
docs/          guides, architecture, runbooks et décisions
discord-bot/   bot Discord du serveur
deploy/        gabarits de conteneur pour Unraid
```

## Contribuer

Rien ne part directement sur `main` : une branche, une pull request, une CI
verte, puis une fusion en squash. Avant d'ouvrir une pull request, lance les
mêmes contrôles que la CI (Docker Desktop démarré) :

```bash
bash scripts/verifier-docker.sh
```

À lire d'abord : [CONTRIBUTING.md](CONTRIBUTING.md) et la
[méthode de développement](docs/methode/README.md). Les agents de codage suivent
[AGENTS.md](AGENTS.md). Une faille se signale comme l'explique
[SECURITY.md](SECURITY.md).
