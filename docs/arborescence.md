# Fichiers du projet

À quoi sert chaque fichier et chaque dossier du dépôt. Le rôle détaillé des
ressources, leurs dépendances et leur ordre de démarrage sont dans
[architecture.md](architecture.md#ressources-fivem).

```
Dockerfile              image du serveur (Debian + FXServer + server-data par défaut)
docker-compose.yml      socle commun : fxserver + MariaDB (ne se lance jamais seul)
docker-compose.dev.yml  surcouche dev : build local et montage de ./server-data
docker-compose.prod.yml surcouche prod : image GHCR, volumes sol-prod-*
docker-compose.staging.yml préproduction autonome : projet sol-staging, ports 30121/40121
docker/entrypoint.sh    démarrage : secrets.cfg, amorçage de maps.json en prod
docker/mariadb.cnf      réglages MariaDB (cache, connexions, encodage)
docker/db/init/         encore monté dans MariaDB (scripts exécutés sur volume vide), schéma géré par gf_db
.env.example            modèle de configuration (.env = ta vraie config, secrète)
start.bat / stop.bat / status.bat / console.bat
.editorconfig           conventions d'indentation et de fins de ligne
.github/workflows/      intégration continue (qualité, image Docker, test de démarrage)
.github/dependabot.yml  mises à jour des actions et des images Docker
.github/                modèle de pull request, CODEOWNERS, règles de branche
scripts/verifier-docker.sh  vérification complète dans l'image (comme la CI)
scripts/verifier.sh     étapes de contrôle exécutées dans l'image
scripts/arbre-suivi.sh  copie les fichiers vus par Git pour le contrôle gitleaks
scripts/fusionner-pr.sh  fusionne une PR verte en squash et suit la CI de main
scripts/sauvegarder.sh  sauvegarde de la base, des volumes du jeu et du bot actif
scripts/archives_sol.py  contrôle du manifeste, des archives et de la rétention
scripts/restaurer.sh    vérifie et extrait une sauvegarde hors production
scripts/recopier-volumes.sh  recopie et contrôle les volumes de la reprise
scripts/verifier-cible-reprise.sh  compare la production à l'essai de restauration
scripts/deployer.sh     déploie un digest, contrôle la santé, rollback
scripts/schema_image.py  lit le registre de migrations d'une image à l'arrêt
scripts/verifier-sante.sh  santé HTTP, gf_db, conteneurs, base, disque, redémarrages
scripts/appliquer-protection.sh  ancien script de protection (voir docs/protection-branche.md)
scripts/proteger-branche.sh  ancien nom du script de protection (conservé)
scripts/native.py       signature d'un natif FiveM/GTA, hors ligne (docs/pieges-fivem.md)
scripts/fivem_rcon.py   commande console en dev, ex. restart gf_lobby (TXADMIN=false)
scripts/journal_client.py  erreurs du journal client FiveM, natifs nommés
scripts/suivre_dependabot.py  PR Dependabot ouvertes et action à mener
scripts/generer_fonte_penchee.py  fonte penchée des titres (docs/front-end/charte-graphique.md)
scripts/capturer-jeu.ps1  capture de la fenêtre du jeu (une à la fois)
tests/                  tests automatiques du dépôt (unittest)
docs/                   architecture, lobby, qualité, exploitation, décisions
docs/runbooks/          incident, restauration, mise à jour, rotation des secrets, déploiement Unraid
docs/adr/               décisions d'architecture (protection, FXServer, méthode, architecture)
docs/methode/           méthode de développement : phases, fiche d'impact, tests, rôles des agents
.githooks/pre-push      refuse un envoi direct sur main
.devcontainer/devcontainer.json  espace Coder : construit depuis docker/verifier/Dockerfile (docs/qualite.md)
CONTRIBUTING.md         branches, commits, pull requests, revue
SECURITY.md             signalement de faille, gestion des secrets
server-data/
  server.cfg            configuration FiveM
  resources/[cfx-default]/   ressources officielles Cfx.re (spawn, events)
  resources/[sol]/
    gf_db       migrations du schéma MariaDB au démarrage (gf_schema_version)
    gf_core     modes, apparition, armes, morts, anti-tir sur coéquipier
    gf_killcam  killcam : la victime revoit la vidéo de l'écran de son tueur ; les admins relisent les clips 10 minutes
    gf_lobby    création de personnage, caméra fixe, escouade, invitations, choix du mode
    gf_attack   mode Attaque de zone
    gf_redzone  mode Redzone
    gf_discord  accès réservé aux membres du serveur Discord (voir docs/discord.md)
    gf_maps     éditeur de maps en jeu (/editor) + sauvegarde data/maps.json
    gf_ui       interface : HUD, kill feed, dégâts, multi-kills, sons, classement
    gf_vehicles véhicules du serveur (stream/, data/<modèle>/*.meta, son) : Bison XL « gstbisxl3 », Trackhawk « keyhawk »
    gf_weapons  armes ajoutées (stream/, data/<ARME>/*.meta), via scripts/ajouter_arme.py
    gf_inventory armes possédées et équipées par joueur
    gf_stats    statistiques persistantes (MariaDB via oxmysql)
    gf_pass     pass de combat : XP de kills et de parties, 30 paliers saisonniers, piste premium (ADR 0014)
    gf_journal  journal brut des matchs (table gf_match_events : morts, tueurs, résultats)
    gf_audit    audit passif de la vie, des soins et des déplacements (anomalies journalisées, sans sanction)
    gf_thumbs   photos des menus prises en jeu (armes, véhicules)
    gf_menu     menu pause NUI (Échap) : profil, règlement, Discord, quitter
    gf_admin    panneau d'administration (F10 ou menu Échap > ADMIN) : joueurs, parties, outils
    gf_screen   écran en direct des joueurs pour les admins (VP8, jusqu'à 30 images/s)
    gf_loadscreen écran de chargement : logo SOL animé, barre jusqu'à la connexion, musique (ESPACE pour couper)
    gf_testbridge passerelle de test NUI (développement uniquement, jamais démarrée en production)
```
