# ADR 0009 — Gros pack de voitures hors du dépôt Git

- **Statut** : accepté
- **Date** : 2026-12-01
- **Décideurs** : Warden696

## Mise à jour pour SOL 64

La sélection validée passe à 60 voitures additionnelles (1,07 Go) et quatre
véhicules intégrés. Les photos sont versionnées et le ZIP complet est publié
dans GitHub Releases. Le montage reste séparé de l’image Docker.
Voir le [guide Unraid](../runbooks/deploiement-unraid.md#voitures-du-pack).
Les volumes et le refus de réduction cités ci-dessous décrivent la décision initiale.

## Contexte

L'utilisateur fournit un pack de 229 voitures (archive de 5,2 Go, utilisation
autorisée) et en garde 168, soit 3,3 Go de modèles, de réglages et de sons. Ces
voitures doivent être données par un admin, gagnées dans la caisse Voitures et
rangées au garage du casier.

Jusqu'ici chaque véhicule entrait dans le dépôt (`gf_vehicles/stream/`, environ
110 Mo). Le dépôt public pèse déjà 2,9 Go. GitHub refuse un push de plus de
2 Go et déconseille un dépôt de plus de 5 Go. L'image Docker de production
embarque `server-data` : elle grossirait de 3,3 Go à chaque construction.

## Options

1. **Dans le dépôt**, comme les véhicules actuels : push refusé, dépôt et image
   trop lourds.
2. **Git LFS** : le quota gratuit (1 Go de stockage et de bande passante par
   mois) est dépassé dès le premier push. Il faudrait un pack de données payant,
   et la CI téléchargerait tout à chaque run.
3. **Hors Git** : une ressource `carspack` écrite par un script depuis l'archive
   du pack, ignorée par Git et par Docker, montée en production comme les
   autres données (`gf_maps/data`, `gf_thumbs/thumbs`).
4. **Réduire la sélection** à environ 1 Go : refusé par l'utilisateur.

## Décision

Option 3.

- `scripts/installer_carspack.py <pack.zip>` écrit
  `server-data/resources/carspack/` :
  - les voitures de `scripts/carspack_selection.txt` (versionné) ;
  - uniquement les sons qu'elles utilisent ;
  - un `fxmanifest.lua` explicite ;
  - `vehicules.json` (modèle, nom, marque, caisse, rareté, version).
- Le dossier est ignoré par `.gitignore` et `.dockerignore`.
  `server.cfg` fait `ensure carspack` avant `gf_vehicles`. Sans le dossier,
  FXServer le signale et continue : le dépôt seul démarre toujours (smoke de
  la CI, nouvelle installation).
- `gf_vehicles/config.lua` ajoute la liste de `vehicules.json` à
  `Config.Vehicles`. Un modèle du dépôt garde sa ligne. Le serveur republie la
  liste (`GlobalState.gf_vehicle_pack`) pour le client qui n'aurait pas encore
  les fichiers de `carspack`.
- Production : `docker-compose.prod.yml` monte `${CARSPACK_DIR:-./carspack}` en
  lecture seule ; sur Unraid, un chemin de conteneur équivalent
  (`docs/runbooks/deploiement-unraid.md`, « Voitures du pack »).
- Toutes les voitures, sauf le Bison HF (véhicule de base des modes), sont
  gagnables dans la caisse. Rareté selon la marque : légendaire (Bugatti,
  Koenigsegg, Pagani, Rolls Royce), épique (Ferrari, Lamborghini, McLaren,
  Bentley, Aston Martin), commun (Toyota, Nissan, Honda, Mazda, VW, Mini,
  Mitsubishi, Renault, Ford, Jeep, Camaro, Chevrolet, Tesla, autres), rare
  pour le reste.

## Conséquences

- Le dépôt et l'image restent légers ; la CI ne voit jamais le pack.
- Le pack se déploie à la main, une fois, puis à chaque changement de
  sélection. Son absence en production n'empêche pas le démarrage, mais les
  voitures disparaissent des menus et de la caisse.
- L'archive d'origine doit être conservée hors du dépôt : c'est la source de
  vérité, avec `scripts/carspack_selection.txt`.
- Chaque joueur télécharge environ 3,3 Go à sa première connexion.
  FXServer signale des modèles de plus de 16 Mo en mémoire : à surveiller sur
  les petites configurations. Chantier noté dans `docs/chantiers-techniques.md`.
