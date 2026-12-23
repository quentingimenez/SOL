# Documentation

Index des documents du dépôt. Le `README.md` à la racine présente le projet
et renvoie ici ; les guides ci-dessous couvrent l'installation et le jeu, les
documents suivants le fonctionnement interne et l'exploitation.

## Installer, jouer, mettre en ligne

| Document | À lire si… |
|---|---|
| [`installation.md`](installation.md) | tu installes le serveur sur ton PC : prérequis, premier démarrage, droits d'administrateur, txAdmin, base de données, réglages |
| [`jouer.md`](jouer.md) | tu veux les règles des modes, les touches, les commandes en jeu ou l'éditeur de maps |
| [`depannage.md`](depannage.md) | un message d'erreur ou un comportement te bloque : la table des problèmes fréquents |
| [`mise-en-ligne.md`](mise-en-ligne.md) | tu mets le serveur en ligne sur un VPS : déploiement, volumes, mise à jour, sauvegarde et restauration |
| [`arborescence.md`](arborescence.md) | tu cherches à quoi sert un fichier ou un dossier du dépôt |

## Méthode de développement

Le [tableau des tests](tests.md) recense les contrôles et les commandes associées.

À lire **avant** toute modification, par un agent comme par un humain.

| Document | À lire si… |
|---|---|
| [`methode/README.md`](methode/README.md) | tu commences une tâche : les huit phases, les trois portes, les niveaux S/M/L, ce qu'on capitalise |
| [`methode/fiche-impact.md`](methode/fiche-impact.md) | tu dois situer ton changement avant de coder : le modèle de fiche et comment trouver ce qu'il touche |
| [`methode/strategie-de-test.md`](methode/strategie-de-test.md) | tu dois savoir quels tests et quelle preuve ton type de changement exige (niveaux T0 à T6) |
| [`methode/architecture-cible.md`](methode/architecture-cible.md) | tu ajoutes un lien entre ressources, un export, un événement, un calque NUI ou une ressource |
| [`methode/orchestration-agents.md`](methode/orchestration-agents.md) | tu délègues du travail à un autre agent, ou tu vérifies le sien |

## Architecture et développement

| Document | À lire si… |
|---|---|
| [`architecture.md`](architecture.md) | tu veux comprendre comment le serveur est assemblé (Docker, ressources, données) |
| [`evenements-serveur.md`](evenements-serveur.md) | tu ajoutes ou modifies un événement réseau (validation, limite de débit, droits) |
| [`contrats.md`](contrats.md) | tu cherches qui fournit, appelle, émet ou écoute quoi entre les ressources (généré par `python scripts/contrats.py --doc`) |
| [`lobby.md`](lobby.md) | tu travailles sur le lobby, l'escouade ou la création de personnage |
| [`menu-pause.md`](menu-pause.md) | tu travailles sur le menu pause (Échap), sa page NUI ou son protocole |
| [`front-end/README.md`](front-end/README.md) | tu touches à une page NUI : charte graphique, composants, écrans de référence et ordre de migration |
| [`admin-f10.md`](admin-f10.md) | tu utilises le panneau et les dossiers de modération |
| [`zone-staff.md`](zone-staff.md) | tu prends ton service ou convoques un joueur |
| [`panneau-admin.md`](panneau-admin.md) | tu travailles sur le panneau admin (F10) ou ses actions |
| [`killcam.md`](killcam.md) | tu travailles sur la killcam |
| [`discord.md`](discord.md) | tu configures le bot Discord (bienvenue, tickets, giveaways) ou l'accès au jeu réservé aux membres du Discord |
| [`equilibrage-armes.md`](equilibrage-armes.md) | tu touches aux dégâts ou à l'équilibre des armes |
| [`must-have.md`](must-have.md) | tu veux connaître les fonctionnalités prévues et l'ordre dans lequel les construire |
| [`regles-de-code.md`](regles-de-code.md) | tu écris ou relis du code : les règles à respecter (autorité du serveur, performance, données, tests et preuve) |
| [`chantiers-techniques.md`](chantiers-techniques.md) | tu cherches ce qui doit être revu, corrigé ou ajouté pour que le code existant respecte ces règles |
| [`anti-triche.md`](anti-triche.md) | tu veux savoir ce que le serveur décide, ce que le client applique encore et ce qui reste ouvert avant une ouverture au grand public |
| [`qualite.md`](qualite.md) | tu modifies du code et tu veux savoir ce que la CI vérifie |
| [`performances.md`](performances.md) | tu veux reproduire les mesures par mode, vérifier le coût des interfaces et préparer un essai à plusieurs |
| [`debug-test.md`](debug-test.md) | tu veux les accès (ports, logs, console, admin) et les scénarios de test local |
| [`pieges-fivem.md`](pieges-fivem.md) | tu touches au rendu, à la caméra, au ped ou à un natif, ou tu dois tester en jeu vite (outils d'essai, pièges mesurés) |
| [`ajouter-un-modele.md`](ajouter-un-modele.md) | tu ajoutes un véhicule (ou une autre famille de modèles) et sa photo dans les menus |
| [`protection-addons.md`](protection-addons.md) | tu veux limiter ce que les joueurs téléchargent ou contrôler une livraison privée traitée par Cfx.re |
| [`protection-branche.md`](protection-branche.md) | tu dois configurer ou vérifier les règles de la branche `main` |
| [`../CONTRIBUTING.md`](../CONTRIBUTING.md) | tu ouvres ta première pull request |
| [`../SECURITY.md`](../SECURITY.md) | tu manipules des secrets, ou tu constates une fuite |

## Exploitation

| Document | À lire si… |
|---|---|
| [`runbooks/incident.md`](runbooks/incident.md) | la production est indisponible ou dégradée |
| [`runbooks/restauration.md`](runbooks/restauration.md) | tu dois restaurer une sauvegarde (RPO 24 h, RTO 1 h) |
| [`runbooks/mise-a-jour.md`](runbooks/mise-a-jour.md) | tu déploies une nouvelle image par digest |
| [`runbooks/deploiement-unraid.md`](runbooks/deploiement-unraid.md) | tu déploies ou migres le conteneur Unraid sans figer le badge de build |
| [`runbooks/renommage-sol.md`](runbooks/renommage-sol.md) | une installation créée sous l'ancien nom doit passer à SOL (volumes, base, images) |
| [`runbooks/rotation-secrets.md`](runbooks/rotation-secrets.md) | un secret doit être remplacé ou a fuité |

Outils associés : `scripts/verifier-sante.sh` (santé), `scripts/deployer.sh`
(déploiement et rollback), `scripts/sauvegarder.sh` (sauvegarde),
`scripts/restaurer.sh` (vérification et extraction), et
`docker-compose.staging.yml` (préproduction isolée).

## Décisions

Quand écrire un ADR, et son modèle : [`adr/README.md`](adr/README.md).

| Document | Sujet |
|---|---|
| [`adr/0001-protection-branche.md`](adr/0001-protection-branche.md) | protection de `main` : dépôt public et ruleset |
| [`adr/0002-fxserver-epingle.md`](adr/0002-fxserver-epingle.md) | FXServer épinglé par URL et SHA256 |
| [`adr/0003-methode-de-developpement.md`](adr/0003-methode-de-developpement.md) | méthode de développement en phases et portes |
| [`adr/0004-architecture-cible.md`](adr/0004-architecture-cible.md) | couches, propriétaires et frontières entre ressources |
| [`adr/0005-charte-graphique-nui.md`](adr/0005-charte-graphique-nui.md) | charte graphique des interfaces NUI |
| [`adr/0006-killcam-video.md`](adr/0006-killcam-video.md) | killcam vidéo : capture de l'écran du tueur (remplacé par 0012) |
| [`adr/0012-killcam-video-pov.md`](adr/0012-killcam-video-pov.md) | killcam : vraie vidéo du joueur, HUD et heure dans l'image, envoi par morceaux, lecteur et liste admin |
| [`adr/0013-classement-touche-tab.md`](adr/0013-classement-touche-tab.md) | classement sur TAB au lieu de Z/W |
| [`adr/0014-pass-de-combat-v1.md`](adr/0014-pass-de-combat-v1.md) | pass de combat v1 : 30 paliers saisonniers, XP de kills et de parties, piste premium à 5 000 trèfles |
| [`adr/0015-boutique-v1-sans-paiement-reel.md`](adr/0015-boutique-v1-sans-paiement-reel.md) | boutique v1 sans paiement réel : coins crédités par commande admin, aucun Tebex, aucune conversion avec les trèfles |
| [`adr/0016-redzone-100-places.md`](adr/0016-redzone-100-places.md) | redzone à 100 places, une seule redzone |
| [`adr/0017-personnages-en-base.md`](adr/0017-personnages-en-base.md) | personnages du lobby en base, une ligne par joueur |
| [`adr/0020-preferences-affichage-sur-le-poste.md`](adr/0020-preferences-affichage-sur-le-poste.md) | préférences d'affichage gardées sur le poste, possédées par gf_ui |
| [`adr/0021-renommage-sol.md`](adr/0021-renommage-sol.md) | le projet s'appelle SOL : ce qui change de nom et dans quel ordre |
| [`adr/0024-ecran-admin-direct.md`](adr/0024-ecran-admin-direct.md) | transport vidéo du direct admin et partage du débit avec la killcam |
| [`adr/0026-killcam-binaire.md`](adr/0026-killcam-binaire.md) | transfert binaire de la killcam et contrôle des lectures |
| [`adr/0027-fluidite-ecran-admin.md`](adr/0027-fluidite-ecran-admin.md) | reprise du direct admin et fermeture de la visionneuse |
| [`adr/0028-protection-addons.md`](adr/0028-protection-addons.md) | limiter les fichiers transmis et refuser les armes sans attribution |
| [`adr/0030-ecriture-ressources.md`](adr/0030-ecriture-ressources.md) | Vérifier les écritures des cartes, du véhicule et des photos |
| [`adr/0031-parties-escouades.md`](adr/0031-parties-escouades.md) | escouades intactes, équilibrage des équipes et parties de test |
| [`adr/0032-reprise-journal.md`](adr/0032-reprise-journal.md) | rattachement des parties et reprise du journal |
| [`adr/0033-compte-cfx.md`](adr/0033-compte-cfx.md) | clé de compte Cfx.re, UID public et réconciliation des règlements |

## Règles en une ligne

Une branche, une pull request, une CI verte, puis fusion en squash. Aucun
envoi direct sur `main`. La protection GitHub de `main` est **active** : le
ruleset « Protection de main » s'applique au dépôt public. Une revue de
`@WardenPro` ou `@Zhics` reste bienvenue, mais elle n'est pas exigée. Voir
[`protection-branche.md`](protection-branche.md).
