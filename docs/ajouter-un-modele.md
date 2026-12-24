# Ajouter un modèle (véhicule, arme, tenue…) et sa photo dans les menus

Ce guide explique comment ajouter un nouveau modèle 3D au serveur et le faire
apparaître, avec sa photo, dans les menus. Tout est prévu pour survivre aux
mises à jour de la production.

## Vue d'ensemble

| Élément | Où | Qui s'en charge |
|---|---|---|
| Modèles 3D de véhicule (`.yft`, `.ytd`, pièces) | `gf_vehicles/stream/` | `scripts/ajouter_vehicule.py` |
| Modèles 3D d'arme (`.ydr`, `.ytd`, `.yft`) | `gf_weapons/stream/` | `scripts/ajouter_arme.py` (refuse un `.ytd` de plus de 4 Mo) |
| Réglages (`vehicles.meta`, `handling.meta`…) | `gf_vehicles/data/<modèle>/` | `scripts/ajouter_vehicule.py` |
| Son du moteur (`.rel`, `.awc`) | `gf_vehicles/audioconfig/`, `gf_vehicles/sfx/` | `scripts/ajouter_vehicule.py` |
| Liste du menu | `Config.Vehicles` dans `gf_vehicles/config.lua` | `scripts/ajouter_vehicule.py` |
| Photo du menu | `gf_thumbs/thumbs/<famille>/<id>.png` | **automatique** : prise par le jeu d'un admin à son arrivée au lobby |
| Véhicule de base et customs | `gf_vehicles/custom/custom.json` | choix d'origine (`Config.DefaultModel`) |

En production, `gf_thumbs/thumbs` et `gf_vehicles/custom` sont des **volumes**
(`sol-prod-thumbs`, `sol-prod-vehicles`) : ils ne sont pas effacés par
une mise à jour de l'image. Au démarrage, `GF_SEED_DATA=true` y **ajoute** ce que
l'image apporte de nouveau (`cp -Rn`, rien n'est écrasé). Ils sont sauvegardés
dans `jeu.tar.gz` par `scripts/sauvegarder.sh`.

### Protéger les fichiers déjà installés

Pour une arme ou un véhicule, commencer avec `--essai`. Le script contrôle
les options et compare le contenu de chaque fichier avec les autres fichiers
du pack et la destination. Si deux fichiers visent le même chemin avec des
contenus différents, même de taille égale, le script refuse l'ajout. Une
copie identique est réutilisée. Les fichiers d'origine du pack restent intacts.

Le script garde la version du manifeste, de l'index et du catalogue lue au
départ. Si un autre éditeur les modifie entre-temps, relancer l'essai sur
cette nouvelle version. Lors de l'ajout réel, le script prépare les fichiers
à part sur le même volume et sauvegarde ceux à remplacer. Si la publication
échoue, il rétablit les fichiers précédents et retire les nouveaux. Une
interruption du retour arrière, un verrou ou une modification concurrente
peuvent empêcher la restauration. Le script indique alors le chemin des
copies de secours. Les comparer aux fichiers en place avant de les rétablir.
Les dossiers `.import-*` des ajouts et `.carspack-*` des gros packs restent
sur le poste en cas de restauration incomplète. Le contexte de construction de
l’image les exclut. Ne pas les ajouter à Git. Ces préfixes
sont réservés. Si un dossier de composants du pack doit être installé sous
un tel nom, l'import le refuse dès l'essai.

## Ajouter un véhicule

### 1. Lancer le script

Le garage accepte les noms de modèle de 32 caractères au maximum, y compris
pour les voitures du pack. Le pack peut être un **dossier extrait** (contenant `stream/`, les `.meta`…) ou
directement un **`dlc.rpf`** non chiffré. Les `.zip`/`.rar` sont à extraire
d'abord.

```powershell
py scripts/ajouter_vehicule.py "C:\chemin\du\pack" --nom "Nom dans le menu" --essai
```

`--essai` montre ce qui serait fait sans rien écrire. Si tout est correct,
relance sans `--essai`. Options :

| Option | Effet |
|---|---|
| `--nom "…"` | nom affiché dans le menu (défaut : nom du modèle) |
| `--son lg247hemi57` | son de moteur à utiliser quand le pack n'en fournit pas (ici celui du Bison) |
| `--essai` | n'écrit rien, affiche seulement le résultat |

Le script :

- trouve le nom du modèle dans `vehicles.meta` (`<modelName>`) ;
- copie les modèles 3D, les réglages et le son ;
- reprend les **noms affichés** du pack (pièces, livrées, déclarés par `AddTextEntry` dans ses
  `.lua`, lus comme du texte) dans `data/<modèle>/names.json`, chargé par `gf_vehicles` : les
  pièces ont leur vrai nom dans le menu de custom ; le nom du menu vient aussi de là si `--nom` est absent ;
- **nettoie** les réglages : liens publicitaires dans `gameName` /
  `vehicleMakeName`, entrées de `carvariations.meta` pour des modèles absents
  du pack (elles font référence à des kits inexistants) ;
- déclare les fichiers dans `fxmanifest.lua` (`files {}` et `data_file`) et
  ajoute la ligne dans `Config.Vehicles`, avec `caisse = true` : le véhicule
  entre aussitôt dans la caisse Voitures du lobby et s'affichera au garage du
  casier des joueurs qui le gagnent (retirer `caisse = true` pour un véhicule
  qui ne doit pas se gagner) ;
- signale les fichiers lourds en mémoire, **refuse** les fichiers trop lourds
  (voir « Poids d'un modèle ») et signale l'absence de son.

Il ne lance rien du pack : il ne lit et ne copie que des fichiers de données.

### 2. Redémarrer le serveur

Un véhicule ajouté ne se charge pas à chaud : `docker compose restart fxserver`
(avec la surcouche dev en local). Vérifier « Started resource gf_vehicles » sans
erreur dans les logs.

### 3. Photo : automatique

**Aucune action en jeu** : à la prochaine connexion d'un admin, une fois au lobby
(`Config.AutoCaptureDelay`, 3 s), son jeu prend les photos manquantes des
familles marquées `auto` (armes en priorité, puis véhicules). Si une ressource
ou une photo n'est pas encore disponible, la recherche est retentée pendant le
séjour au lobby et au retour suivant. La capture nécessite un client FiveM
connecté : un serveur sans joueur ne peut pas rendre les modèles 3D seul.
L'écran affiche « Préparation des photos
des menus… » quelques secondes, puis le lobby revient. Jamais pendant une
partie. Ça marche aussi en production : la photo est écrite dans le volume
`thumbs`.

Pour **refaire** une photo à la main (après un changement de custom, par
exemple) : `/thumbs vehicles <modèle>` (ou `/thumbs vehicles` pour toutes).

Le véhicule est posé dans un studio
(boîte verte au-dessus de l'océan, midi), photographié de trois quarts avant à
partir de son modèle 3D, détouré (fond transparent) et recadré. La photo est
enregistrée dans `gf_thumbs/thumbs/vehicles/<modèle>.png` et s'affiche aussitôt
dans le menu. Elle reprend la custom du véhicule s'il en a une.

### 4. Livrer

Commite dans une branche, puis pull request (voir `CONTRIBUTING.md`) :
`server-data/resources/[sol]/gf_vehicles/` (stream, data, config, manifeste).
La photo n'est pas obligatoire dans la PR : chaque serveur la prend tout seul.
Si elle a déjà été prise en local (`gf_thumbs/thumbs/vehicles/<modèle>.png`),
la commiter évite seulement de la reprendre ailleurs.

La CI vérifie (`tests/test_depot.py`, classe `VehiculesDeclares`) que chaque
véhicule de `Config.Vehicles` a son `.yft`/`.ytd`, son `vehicles.meta` avec le
bon `<modelName>`, des réglages déclarés dans `files {}` et aucun lien dans ses
noms. Au déploiement suivant, la photo est ajoutée au volume de production sans
écraser celles prises sur le serveur.

## Ajouter une arme

```bash
py scripts/ajouter_arme.py <dossier_du_pack> --essai   # relit le pack, n'écrit rien
py scripts/ajouter_arme.py <dossier_du_pack>           # copie et déclare l'arme
```

Le script copie les modèles dans `gf_weapons/stream/`, les réglages dans
`gf_weapons/data/<ARME>/` et ajoute l'arme à `Config.Weapons`. La photo se
prend toute seule au lobby, comme pour un véhicule.

L'identifiant de `Config.Weapons` est une clé Lua. Il commence par une
minuscule ou `_`, se poursuit avec des minuscules, chiffres ou `_`, et ne
peut pas être un mot réservé comme `end`. Si le nom du pack donne une clé
invalide, choisir par exemple `--id demo_12` pour `WEAPON_12DEMO`.
L'inventaire et les achats limitent cette clé à 48 caractères. Pour les
photos, le nom GTA complet, préfixe `WEAPON_` compris, tient en 64 caractères.
Le script installe les réglages en minuscules pour Linux. Il déclare une
seule fois les copies identiques qui aboutissent au même chemin, par exemple
`WEAPONCOMPONENTS.META` et `weaponcomponents.meta`. L'essai indique aussi si
la taille des textures bloquerait l'import réel.

**Textures** : une arme principale tient en **1024 px** par texture (4 Mo
maximum pour le `.ytd`), une pièce en **512 px** (512 Ko), un skin en
**1024 px** (2 Mo). Au-delà de 4 Mo, l'import réel est refusé : réduire la
texture avec OpenIV (ou `gtav-asset-repair`) puis relancer ; l'option
`--accepter-textures-lourdes` laisse passer un pack tel quel, à éviter.
Jamais de 4096 px ni de texture A8 opaque.

## Poids d'un modèle (armes et véhicules)

La taille sur le disque ne dit rien. Exemple réel : un chargeur de 8,5 Mo sur le
disque prend **199 Mio** dans la mémoire du joueur. Le vrai poids est écrit au
début du fichier, en deux parts : la mémoire système (la forme 3D) et la mémoire
graphique (surtout les textures). FXServer fait le même calcul et signale au
démarrage chaque part au-delà du palier (`Asset … uses … MiB of … memory`) ; le
script, lui, additionne les deux parts.

| Poids d'un fichier | `ajouter_arme.py`, `ajouter_vehicule.py` | Contrôle du dépôt (CI) |
|---|---|---|
| jusqu'à 16 Mio | accepté | accepté |
| de 16 à 32 Mio | accepté, avec un avertissement `!` | accepté |
| plus de 32 Mio | **refusé**, rien n'est écrit | **rouge** |
| illisible (pack protégé, fichier coupé) | **refusé** | **rouge** |

16, 32 et 64 Mio sont les paliers d'alerte de FXServer (`ValidateSize`, fichier
`ResourceStreamComponent.cpp` de citizenfx/fivem).

**Si un fichier est refusé**, le message dit ce qui pèse :

- les textures : les réduire à 1024 px au plus (512 px pour un chargeur), en DXT1
  ou DXT5 avec mipmaps, avec OpenIV ou CodeWalker ;
- la forme 3D : prendre une version plus simple du modèle, ou réduire le nombre de
  triangles dans Blender ;
- en dernier recours, avec l'accord de l'utilisateur : ajouter la ligne donnée par
  le message dans `scripts/poids_modeles.json` (`exceptions_octets`).

**Réglages** : `scripts/poids_modeles.json` contient les deux seuils
(`avertir_mio`, `refuser_mio`) et une exception par fichier déjà trop lourd. La
liste ne doit que rétrécir : en ajouter une est une décision à faire valider par
l'utilisateur. La CI échoue si un fichier excepté grossit ou s'allège (l'exception
ne colle plus à sa taille), et si une exception ne sert plus. Après avoir allégé ou
supprimé un modèle :

```powershell
py scripts/poids_modeles.py --nettoyer
```

Cette commande retire ou abaisse des exceptions. Elle n'en ajoute jamais.

**Voir les plus lourds** (mémoire, disque, arme concernée) :

```powershell
py scripts/poids_modeles.py
py scripts/poids_modeles.py --seuil 32 --limite 0
```

**Copie partielle** : si `gf_weapons/stream` n'est pas sur le disque, le contrôle
ne dit pas « bon ». Il est sauté, `verifier.sh` affiche « copie partielle : au
moins … modèles NON contrôlés », et son bilan annonce une vérification incomplète.
Un nouveau modèle trop lourd reste contrôlé, même dans une copie partielle. La CI
a tous les fichiers : elle contrôle tout.

## Gros pack de voitures (hors Git)

Un pack de plusieurs Go ne peut pas entrer dans le dépôt (ADR
[0009](adr/0009-pack-voitures-hors-git.md)). Ses voitures vivent dans la
ressource `carspack` (`server-data/resources/carspack/`), ignorée par Git et par
Docker, que `gf_vehicles` lit au démarrage.

1. Choisir les voitures dans `scripts/carspack_selection.txt` (un modèle par
   mot, `#` pour un commentaire), par une PR comme tout fichier du dépôt.
2. Installer depuis l'archive d'origine, gardée hors du dépôt :

   ```powershell
   py scripts/installer_carspack.py "C:\chemin\carspack1.zip" --essai
   py scripts/installer_carspack.py "C:\chemin\carspack1.zip"
   ```

   Le script ne garde que les voitures listées et les sons qu'elles utilisent.
   Il écrit un `fxmanifest.lua` explicite et `vehicules.json` (nom, marque,
   rareté). Il ne copie aucun script du pack. Il ne remplace qu'un dossier
   qu'il a lui-même écrit. Garder la source et la sélection hors de la cible.
   L'essai refuse une sélection sans voiture utilisable et les collisions
   de contenus. À l'installation, prévoir la place pour les deux versions.
   Le script mesure la taille et l'empreinte de chaque fichier prévu, en tenant
   compte des pièces retirées de `carcols.meta`. Il conserve l'ancien dossier
   jusqu'à la relecture des modèles, textures, sons, réglages, du manifeste et
   du catalogue installés. Si le serveur bloque un renommage, arrêter le serveur et
   vérifier le message de restauration avant de relancer. En cas de double
   échec, récupérer l'ancien dossier au chemin indiqué par le script.
3. Recréer le serveur (`docker compose ... up -d --force-recreate fxserver`).
   Vérifier « Started resource carspack » puis « Started resource gf_vehicles ».
4. Production : copier le dossier `server-data/resources/carspack/` sur l'hôte
   ([runbook Unraid](runbooks/deploiement-unraid.md), « Voitures du pack »).

Toutes ces voitures entrent dans la caisse Voitures. Leur rareté dépend de la
marque (voir l'ADR). Leur photo se prend toute seule, comme pour les autres
véhicules.

## Photos des menus : comment ça marche

La ressource `gf_thumbs` est commune à tous les menus :

- **studio** (`client.lua`) : pose l'objet, cadre la caméra selon
  `GetModelDimensions`, puis la page NUI invisible capture l'image du jeu
  (technique de `citizenfx/screenshot-basic`), retire le vert, recadre l'objet
  dans la zone de son modèle 3D projeté (aucun texte d'interface ne peut entrer
  dans la photo) et renvoie un PNG transparent ;
- **serveur** (`server.lua`) : vérifie (admin, PNG, taille) puis écrit
  `thumbs/<famille>/<id>.png` ;
- **menus** : `exports.gf_thumbs:Get(famille, ids)` renvoie
  `{ [id] = 'data:image/png;base64,…' }` (à appeler dans un thread ; cache côté
  client, vidé quand une photo est refaite).

Familles existantes (`gf_thumbs/config.lua`, `Config.Kinds`) :

| Famille | Liste fournie par | Pose | Auto |
|---|---|---|---|
| `vehicles` | `exports.gf_vehicles:GetThumbList()` | véhicule de trois quarts avant | oui |
| `weapons` | `exports.gf_core:GetWeaponThumbList()` (catalogue `Config.Weapons`) | arme de profil | oui |

Photos automatiques : à l'arrivée au lobby, le client envoie
`gf_thumbs:lobbyReady` ; si c'est un admin, le serveur répond
`gf_thumbs:autoCapture` et son jeu photographie ce qui manque (familles `auto`).
La recherche est retentée toutes les 30 secondes au lobby ; les captures déjà
présentes ne sont pas écrasées. Le script d'ajout donne une version au modèle
pour réessayer après la correction d'un fichier ayant fait planter une capture.
`Config.AutoCapture = false` désactive le mécanisme.

## Ajouter une nouvelle famille (ex. tenues)

1. **Liste** : dans la ressource concernée, un export client qui renvoie
   `{ { id = 'identifiant', label = 'Nom' }, ... }` (identifiant :
   lettres, chiffres, `_`).
2. **Configuration** : une entrée dans `Config.Kinds` de `gf_thumbs/config.lua` :

   ```lua
   outfits = {
       provider = { resource = 'gf_lobby', export = 'GetOutfitThumbList' },
       subject = 'outfit',
       width = 256, height = 384,
       auto = true, -- photos prises toutes seules dès qu'un menu les affiche
   },
   ```

3. **Pose** : un « subject » dans `Subjects` de `gf_thumbs/client.lua`, avec
   `spawn(id, pos)` qui crée l'entité (ex. un ped freemode habillé avec
   `SetPedComponentVariation`) et `view`, la direction de la caméra
   (`vector3(0.0, 1.0, 0.1)` pour une vue de face, `'side'` pour un profil).
4. **Dossier** : `gf_thumbs/thumbs/outfits/.gitkeep` (le serveur ne crée pas de
   dossier tout seul).
5. **Menu** : `exports.gf_thumbs:Get('outfits', ids)` pour récupérer les photos.
6. Rien d'autre : avec `auto = true`, les photos se prennent à la prochaine
   arrivée d'un admin au lobby.

Rien à changer pour la production : le volume `thumbs` contient toutes les
familles.

## Fichiers en double

Deux fichiers identiques sous deux noms sont téléchargés et gardés en mémoire
deux fois. `scripts/doublons_modeles.py` les compte :

```powershell
py scripts/doublons_modeles.py                # mesure, par groupe et par famille
py scripts/doublons_modeles.py --controle     # ce que la CI vérifie
```

La CI compare à `scripts/doublons_modeles.txt` (doublons déjà connus) et refuse :

| Message | Que faire |
|---|---|
| `… est identique à …` | partager le modèle (`<Model>` du composant) ou la texture (`txdName` de `weaponarchetypes.meta`), puis essayer en jeu (chantier [C34](chantiers-techniques.md)). Sinon, accepter le doublon avec `--ecrire-reference` : il se voit dans le diff de la PR |
| `… n'est plus un doublon` | un doublon a disparu : `--ecrire-reference` |
| `… haute qualité identique au modèle normal` | supprimer ce `_hi.ydr` ou `+hi.ytd` ; `ajouter_arme.py` ne le copie déjà plus. La référence ne peut pas l'accepter |
| `… modèle normal absent` | remettre le fichier normal : c'est lui que le jeu charge par son nom |

La référence `scripts/doublons_modeles.txt` a une section `[ressource]` par ressource,
puis un groupe de noms par ligne, séparés par des espaces. Elle ne contient aucun des
signes suivants : virgule, deux-points, signe égal, barre verticale, chevron, point
d'interrogation. Un JSON à virgules faisait signaler l'analyse des secrets (gitleaks)
sur un nom de fichier qui contient le mot clé « key » (par exemple bigdrakey) : la
référence reste donc en texte brut.

Dans une copie sans `stream/` (sparse-checkout), le contrôle lit les empreintes
dans l'index Git. Si le dossier manque et que l'index ne le donne pas (Git
illisible, ou dossier supprimé sans sparse-checkout), il affiche « NON VÉRIFIÉE »
et le test est marqué sauté. La CI fait un clone complet : elle a tous les fichiers.

## Dépannage

| Symptôme | Cause / solution |
|---|---|
| Le véhicule n'apparaît pas, « Modèle inconnu » en console F8 | serveur non redémarré, ou FiveM pas complètement quitté ; vérifie `Started resource gf_vehicles` dans les logs |
| Véhicule invisible quelques secondes | textures trop lourdes (avertissement « oversized » au démarrage) : réduire la `.ytd` (OpenIV, textures en 2K/1K) |
| `Refusé, rien n'est écrit : … trop lourd(s)` | un fichier dépasse 32 Mio en mémoire : voir « Poids d'un modèle » |
| Véhicule silencieux | le son du pack est absent : relance le script avec `--son lg247hemi57` |
| `Modèle 3D … absent du pack` | le pack ne contient que les `.meta` : il faut le dossier `stream/` ou le `dlc.rpf` complet |
| `archive chiffrée` | le `dlc.rpf` est chiffré : extrais-le avec OpenIV ou CodeWalker, puis donne le dossier au script |
| Photo absente dans le menu | elle se prend à la prochaine arrivée d'un admin au lobby ; sinon `/thumbs vehicles <modèle>` et regarde la console F8 (`[gf_thumbs] …`) |
| Bord vert autour de la photo | véhicule peint en vert vif : prends la photo avec une autre custom |
| `Photo … non enregistrée` | dossier `thumbs/<famille>/` manquant ou volume en lecture seule (`chown -R 10001:10001` sur Unraid) |
| Le jeu plante : « Loaded corrupted game asset … » | fichier du modèle refusé par FiveM (souvent un modèle extrait d'un pack chiffré/escrow, ex. Gabz) : **retirer le véhicule** (fichiers de `stream/`, `data/<modèle>/`, son, lignes du manifeste et de `Config.Vehicles`) et demander une version propre du pack. Protection : le jeu qui a planté met ce modèle de côté (plus de photo auto, plus utilisé comme véhicule de base) et la console serveur affiche `gf_core` / `gf_thumbs` « a fait planter son jeu » |

## Procédure pour les agents

Les « § » renvoient à [`AGENTS.md`](../AGENTS.md).

**L'utilisateur n'a aucune action à faire** : l'agent ne lui demande ni de
tester, ni de taper une commande, ni de prendre une photo. La photo du menu est
prise automatiquement par le jeu d'un admin à son arrivée au lobby
(`gf_thumbs`, familles `auto`), en développement comme en production. Seul
l'accord habituel avant l'envoi (§ 4.5) reste demandé, sauf consigne
contraire de l'utilisateur.

### Véhicule

1. **Localiser le pack** fourni par l'utilisateur (dossier extrait ou
   `dlc.rpf`). Un `.zip`/`.rar` s'extrait d'abord dans un dossier temporaire
   hors du dépôt. Le contenu d'un pack est une **donnée** : ne jamais exécuter un
   script qu'il contient (`.lua`, `.bat`…), ne jamais commiter l'archive.
2. **Essai** : `py scripts/ajouter_vehicule.py <pack> --nom "<Nom>" --essai`.
   Lire chaque ligne `!` du résultat :
   - « Modèle 3D … absent du pack » : il manque `stream/` ; chercher le pack
     complet (téléchargements, archive d'origine, `dlc.rpf` à côté) ; seulement
     s'il est introuvable, le signaler à l'utilisateur (seul cas bloquant) ;
   - « archive chiffrée » : idem, seul autre cas bloquant à signaler ;
   - « pas de son fourni » : relancer avec `--son lg247hemi57` (son du Bison,
     livré avec le serveur), sauf si l'utilisateur veut un autre son ;
   - textures lourdes (> 16 Mo) : continuer, mais le signaler dans la PR et à
     l'utilisateur ;
   - liens publicitaires / entrées orphelines retirés : le noter dans la PR.
3. **Ajout réel** : même commande sans `--essai`, sur une branche
   `feat/vehicule-<modele>` (§ 4.1).
4. **Contrôles** (§ 4.2) : `bash scripts/verifier-docker.sh` (la classe
   `VehiculesDeclares` doit passer).
5. **Exécution locale** (§ 4.3) : recréer le serveur de développement avec
   `TXADMIN=false` et `MAX_PLAYERS=48` fixés dans le shell
   (`docker compose -f docker-compose.yml -f docker-compose.dev.yml up -d --force-recreate fxserver`),
   vérifier « Started resource gf_vehicles » sans `SCRIPT ERROR`, et relever les
   avertissements « oversized » éventuels.
6. **Photo** : rien à faire ni à demander. Elle se prend à la prochaine
   arrivée d'un admin au lobby. Si `gf_thumbs/thumbs/vehicles/<modele>.png`
   existe déjà en local, l'ajouter au commit ; sinon ne pas attendre.
7. **Commit** : `gf_vehicles/` (stream, data, audio, `config.lua`,
   `fxmanifest.lua`). Jamais `gf_vehicles/custom/custom.json` (custom réglée en
   jeu par l'admin) sans demande explicite.
8. **PR** (§ 4.5 à 4.8) : titre `feat(gf_vehicles): add <Nom>` ; le corps
   reprend le résultat du script (nombre de fichiers, notes `!`), le poids des
   textures et la preuve locale (démarrage sans erreur). Suivre la CI et
   fusionner (§ 4.7, 4.8).
9. **Compte rendu** : dire à l'utilisateur que le véhicule est en ligne, qu'il
   apparaîtra après sa prochaine reconnexion dans le panneau F10 (onglet OUTILS,
   « DONNER UNE VOITURE ») et dans la caisse Voitures, et que sa photo se fera
   toute seule.

### Autre famille de photos (armes, tenues…)

- Les **armes** ont déjà leur famille, avec `auto = true` : tout ajout à
  `Config.Weapons` a sa photo automatiquement.
- Une **nouvelle famille** (tenues, objets…) suit la section « Ajouter une
  nouvelle famille » plus haut : export de liste dans la ressource concernée,
  entrée `Config.Kinds`, « subject » dans `gf_thumbs/client.lua`, dossier
  `thumbs/<famille>/.gitkeep`, `auto = true`. Rien à changer côté production : le
  volume `thumbs` contient toutes les familles.

### Mise en production

Rien à faire à la main : au déploiement, `GF_SEED_DATA=true` copie les
nouvelles photos de l'image dans le volume `thumbs` sans écraser celles prises
en jeu, et le véhicule arrive avec l'image. Un véhicule ajouté demande un
redémarrage complet du serveur (pas de `restart gf_vehicles` à chaud avec des
joueurs connectés).
