# Accès, débogage et tests

Ce document rassemble les **points d'accès** au serveur local et le **déroulé
de débogage/test** pour les développeurs et les agents. Il complète
[`installation.md`](installation.md), [`jouer.md`](jouer.md) (commandes en
jeu), [`depannage.md`](depannage.md) et
[`qualite.md`](qualite.md) (contrôles et CI) ; il ne remplace pas les
procédures de production.

> Toutes les commandes Compose de ce document utilisent **les deux fichiers** :
> `docker-compose.yml` (socle) et `docker-compose.dev.yml` (développement).
> Le socle seul ne définit ni image ni build et ne peut pas démarrer. En
> production, remplace la surcouche par `docker-compose.prod.yml`.
>
> Dans les commandes abrégées ci-dessous, `...` remplace ces deux options `-f`.

## 1. Accès rapides

| Accès | Adresse ou commande | Où c'est configuré | Remarque |
|---|---|---|---|
| Jeu (FiveM) | `connect 127.0.0.1:30120` dans la console **F8** | `server-data/server.cfg` (`endpoint_add_*`) | TCP **et** UDP ; `localhost` peut viser l'IPv6 et échouer |
| État HTTP | `http://127.0.0.1:30120/info.json`, `/dynamic.json`, `/players.json` | — | ne publie pas la sortie brute : elle contient la configuration et des identifiants |
| Panneau txAdmin | `http://127.0.0.1:40120` | `TXADMIN=true` (défaut) | publié uniquement sur la boucle locale ; voir [installation.md](installation.md#panneau-web-txadmin) |
| Journaux du serveur | `docker compose -f docker-compose.yml -f docker-compose.dev.yml logs -f fxserver` | — | `--since 10m`, `--tail 200` pour cibler |
| Console du serveur | `console.bat` ou `docker attach sol-fxserver` | `stdin_open`/`tty` du service | `Ctrl+P` puis `Ctrl+Q` pour se détacher sans arrêter |
| MariaDB | `docker compose ... exec mariadb mariadb -u sol -p sol` | `.env` (`MARIADB_*`) | aucun port exposé sur l'hôte ; tables du jeu créées par les migrations de `gf_db` |
| Fichiers montés | `server-data/` | `docker-compose.dev.yml` | les modifications Lua/NUI sont prises en compte sans reconstruire l'image |
| Personnages | table `gf_characters` de MariaDB | `gf_lobby/config_serveur.lua` (`Config.CharacterStore`) | Un admin saisit `resetchar [uid]` dans F8 pour recommencer. L’ancien `gf_lobby/data/characters.json` (ignoré par Git) sert uniquement à l’import. |
| Maps | `server-data/resources/[sol]/gf_maps/data/maps.json` | `gf_maps/server.lua` | suivi par Git ; sauvegarde-le après une création volontaire |
| Console de jeu | **F8** (client) | client FiveM | `connect`, `quit`, `reconnect` ; commandes sans barre oblique (`lobbyui`, `attack`, `redzone`, `lobby`) ; la touche **T** n'ouvre plus rien (chat retiré) |
| Éditeur de maps | `editor` (fondateur, console F8) | `gf_maps` | voir [jouer.md](jouer.md#créer-des-maps-en-jeu-editor) |
| Tests locaux | `bash scripts/verifier-docker.sh` | `scripts/`, `tests/`, `docker/verifier/` | même commande qu'en CI, dans l'image ; Docker Desktop doit tourner, sauf dans l'[espace Coder](qualite.md#espace-coder) |

Les scripts `start.bat`, `stop.bat`, `status.bat` et `console.bat` enveloppent
ces commandes sur Windows. `status.bat` affiche l'état des conteneurs et les
dernières lignes de journal ; c'est le premier réflexe avant de chercher.

## 2. Démarrer une session de test

### Prérequis : `TXADMIN` et `MAX_PLAYERS`, à vérifier à chaque lancement

Deux variables d'environnement font échouer un test local, souvent sans
message clair. **Avant chaque** `docker compose up` de test (humain ou agent),
les fixer explicitement :

| Variable | Valeur pour un test local | Si elle est fausse |
|---|---|---|
| `TXADMIN` | `false` | `true`, ou absente (le défaut est `true`) : txAdmin redémarre en boucle sur `EACCES` (voir plus bas) et le serveur de jeu ne démarre jamais |
| `MAX_PLAYERS` | `48` | au-delà de 48 avec la clé gratuite, FiveM refuse les connexions (« more slots than allowed by the current subscription ») |

Le `.env` du poste peut contenir d'autres valeurs (réglages de production,
ancienne copie de `.env.example`) : ne pas s'y fier, et ne pas le modifier pour
un test. Dans Compose, **les variables du shell priment sur `.env`** : il suffit
de les fixer dans la session courante, puis de **recréer** le conteneur.

```powershell
# Windows PowerShell
$env:TXADMIN='false'
$env:MAX_PLAYERS='48'
docker compose -f docker-compose.yml -f docker-compose.dev.yml up -d --force-recreate fxserver
```

```bash
# bash / WSL
TXADMIN=false MAX_PLAYERS=48 \
  docker compose -f docker-compose.yml -f docker-compose.dev.yml up -d --force-recreate fxserver
```

- `docker compose restart fxserver` **ne relit pas** les variables : le
  conteneur garde celles de sa création. Après un changement de variable,
  toujours `up -d --force-recreate fxserver`.
- `start.bat` lit `.env` tel quel : pour un test, préférer les commandes
  ci-dessus.
- Les variables `$env:` ne valent que pour la fenêtre PowerShell courante :
  dans une nouvelle fenêtre (ou un nouvel appel d'outil d'agent), les refixer.

**Vérifier** que le conteneur en cours les a bien prises, avant de lancer le
jeu :

```powershell
docker logs sol-fxserver 2>&1 | Select-String 'txAdmin          :|joueurs max'
```

Résultat attendu :

```text
secrets.cfg généré (joueurs max : 48)
txAdmin          : désactivé (TXADMIN=false)
```

Ce réglage vaut pour les **tests locaux** uniquement : en production, txAdmin
reste utile ([installation.md](installation.md#panneau-web-txadmin)) et `MAX_PLAYERS` suit l'abonnement Cfx.re.

### Démarrage normal

```powershell
# Windows
start.bat
```

```bash
# équivalent manuel, bash / WSL
docker compose -f docker-compose.yml -f docker-compose.dev.yml up -d --build
docker compose -f docker-compose.yml -f docker-compose.dev.yml logs -f fxserver
```

Attends les lignes `Server license key authentication succeeded` puis
`Started resource gf_*`. Le conteneur passe `healthy` quand
`http://127.0.0.1:30120/dynamic.json` répond.

### Démarrage direct, sans txAdmin (test rapide)

Le panneau txAdmin est utile pour la production, mais il ajoute un mode
« moniteur » et peut gêner un test local. C'est le mode attendu pour les tests
locaux : commandes et vérification dans les **prérequis** ci-dessus.

`MAX_PLAYERS=48` correspond à la limite de la clé gratuite ; au-delà,
l'entrypoint affiche un avertissement et la clé peut refuser des joueurs.
`TXADMIN=false` lance `run.sh +exec server.cfg` : le serveur de jeu est
directement dans la console, mais **le panneau 40120 n'est pas disponible**.

### Panne connue de txAdmin en développement (`EACCES`)

Avec `TXADMIN=true` et la surcouche dev telle qu'elle est aujourd'hui, txAdmin
peut échouer au démarrage avec :

```text
FATAL ERROR: E2004 ... EACCES: permission denied, mkdir '/opt/fivem/txData/default'
FATAL ERROR: E5110 ... ENOENT ... /opt/fivem/txData/default/config.json
```

Cause : la surcouche dev force `user: "0:0"` tandis que le socle retire toutes
les capacités (`cap_drop: ALL`). Le volume `sol_txdata` appartient à
l'utilisateur `fivem` (UID 10001) en mode 755 : un processus root **sans**
`CAP_DAC_OVERRIDE` ne peut pas y écrire. Ce n'est pas un bug du jeu.

Contournement pour tester le jeu : `TXADMIN=false` (ci-dessus), ou préparer un
volume inscriptible. Un correctif propre (faire tourner la dev avec
l'utilisateur `fivem`, ou ajouter `cap_add: [DAC_OVERRIDE]` dans la seule
surcouche dev) mérite une **PR dédiée** : ne le bricole pas dans une PR de
gameplay, et ne touche pas aux volumes de production.

### Vérifier que le serveur est prêt

```bash
docker compose -f docker-compose.yml -f docker-compose.dev.yml ps
curl -fsS http://127.0.0.1:30120/info.json
curl -fsS http://127.0.0.1:30120/dynamic.json
```

`info.json` doit répondre en 200 et annoncer le bon `sv_maxclients`.
`dynamic.json` est aussi la sonde de santé du conteneur. Si les deux
échouent, regarde `logs fxserver` avant de toucher au client.

## 3. Devenir administrateur pour tester

Saisis les commandes dans la console F8 sans barre oblique. En jeu, le rôle
fondateur permet de lancer `startround`, `editor` et `setteam`. Le rôle admin
suffit pour `resetchar [uid]`. Consulte [la liste des commandes](jouer.md#commandes-en-jeu).

1. Connecte-toi une fois au serveur.
2. Ouvre F8, puis saisis `whoami`. Lis la valeur personnelle `fivem:…`.
3. Renseigne `.env` avec les identifiants des fondateurs séparés par des virgules.
   ```dotenv
   ADMIN_IDENTIFIERS=fivem:1234567
   ```
4. Recrée le conteneur pour régénérer `server-data/secrets.cfg` :
   ```bash
   docker compose -f docker-compose.yml -f docker-compose.dev.yml up -d --force-recreate fxserver
   ```

L'entrypoint écrit `add_principal identifier.<identifiant> group.admin` dans
`secrets.cfg`. Préfère `license:` ou `fivem:` à `ip:` : l'adresse vue par le
serveur est celle de la passerelle Docker (souvent `172.19.0.1`), pas celle de
ton PC, et elle peut changer.

Pour une session ponctuelle, tu peux passer la variable sans modifier `.env` :

```powershell
$env:ADMIN_IDENTIFIERS='license:xxxx'
docker compose -f docker-compose.yml -f docker-compose.dev.yml up -d --force-recreate fxserver
```

```bash
ADMIN_IDENTIFIERS='license:xxxx' \
  docker compose -f docker-compose.yml -f docker-compose.dev.yml up -d --force-recreate fxserver
```

`ADMIN_IDENTIFIERS` est une **donnée sensible** : ne la mets pas dans un
rapport, une capture ou un message public. Utilise les placeholders `xxxx` dans
la documentation et les exemples.

## 4. Scénarios de test

### Lobby et personnage

1. Première connexion : l'écran de création doit apparaître (nom, genre,
   parents, tenue, tatouages) puis le lobby avec le personnage visible.
2. Vérifie la caméra fixe, l'escouade (1/10), la barre de modes et le bouton
   **JOUER**. Les modes **Gun Game** et **TDM** doivent afficher « bientôt ».
3. Pour recommencer la création : un admin lance `resetchar [uid]` dans la
   console F8.
4. Si l'interface a disparu : `lobbyui` dans la console F8.
5. Détails du protocole et des règles : [`lobby.md`](lobby.md).

### Redzone (testable en solo)

1. `redzone` dans la console F8, ou sélectionne **Redzone** dans le lobby puis
   **JOUER**.
2. Approche-toi du **marqueur bleu** et appuie sur **E**. Le personnage doit
   monter dans le véhicule équipé ou, à défaut, le véhicule de base. Le prompt E doit disparaître.
3. Roule jusqu'au cercle rouge de la minimap, puis **F** pour sortir (la
   voiture disparaît).
4. Tire uniquement **dans** la zone ; hors zone, le tir est bloqué et le joueur
   subit des dégâts.
5. Meurs : réapparition à pied après 3 s. Vérifie KILLS / MORTS / K/D et le
   classement avec **TAB**.
6. Avec le rôle fondateur, tape `endgame` dans F8 pour terminer la partie
   et afficher le podium. `nextmap` passe à la carte suivante.

Valeurs par défaut : `GameDuration=600` (10 min), `RespawnDelay=3`, véhicule
de base `gbbisonhf`, le Bison HF en noir intégral (`Config.DefaultModel` dans `gf_vehicles/config.lua`
et `Config.DefaultCustom` dans `gf_vehicles/config_serveur.lua`). Un ancien choix enregistré
dans `gf_vehicles/custom/custom.json` l'emporte ; la commande `/customveh` est
retirée.

### Attaque de zone (seul ou à plusieurs)

1. Avec le rôle fondateur, choisis Attaque au lobby puis tape `startround` dans
   F8. Accepte la proposition et vote. Cet essai ne modifie pas la progression.
   En solo, la manche se termine au chrono : pour la laisser défiler, sors de
   la zone (le chrono se met en pause tant qu'un attaquant vivant est dedans ;
   la pause n'a pas de limite, sauf si `Config.MaxPauseEnabled` est activé).
2. Déroulé : **10 s** de choix des armes (2 armes), **15 s** de placement,
   **180 s** de combat. Les camps s'inversent entre les manches ; la première
   équipe à **2 manches** gagne.
3. Commandes utiles dans la console F8 : `endmatch` (arrêt, scores à zéro),
   `nextzone` (zone suivante hors match), `setteam [uid] [A|B]`,
   `setmode [uid] [lobby|attack|redzone]`.
4. Un match normal démarre à **20 joueurs** et en prend **30** au plus
   (`gf_lobby/config_serveur.lua`, `gf_attack/config_serveur.lua`). `startround` dans la console
   F8 est le contournement prévu pour tester seul.

### Cartes et éditeur

1. Avec le rôle fondateur, saisis `editor` dans F8 et choisis **Redzone** ou **Attaque de zone**, puis
   « Nouvelle… » ou « Modifier ».
2. Place les éléments (cercle, apparitions, points véhicule pour la Redzone ;
   délimitation, départs attaquants/défenseurs pour l'Attaque), nomme et
   enregistre.
3. `maps` dans la console F8 liste les maps et permet de les cocher/décocher.
   Une map cochée est jouée à la prochaine partie ; une map décochée reste
   sauvegardée.
4. Le résultat est écrit dans `server-data/resources/[sol]/gf_maps/data/maps.json`.
   C'est un fichier **suivi par Git** : relis le diff avant de le committer, et
   évite de l'éditer à la main pendant que le serveur tourne.

### Persistance et remise à zéro

- Les personnages sont dans la table `gf_characters` de MariaDB (volume
  `dbdata`) ; l'ancien `gf_lobby/data/characters.json` est importé une fois et
  reste intact.
- Les maps sont dans `gf_maps/data/maps.json` (suivi par Git).
- `docker compose ... down` conserve les volumes nommés.
- `docker compose ... down -v` **supprime** la base MariaDB et le volume
  txAdmin (et, en production, le volume des maps) : ne l'utilise pas sans
  sauvegarde. En développement, `server-data/` est un bind mount et n'est pas
  supprimé par `-v`.

### Contrôles avant de proposer une modification

```bash
bash scripts/verifier-docker.sh
```

La commande construit l'image de vérification
[`docker/verifier/Dockerfile`](../docker/verifier/Dockerfile), puis y lance
`scripts/verifier.sh` et les tests Python : c'est la même chose qu'en CI.
Docker Desktop doit être démarré, sauf dans l'espace Coder du projet, construit
depuis cette image : la même commande y vérifie sans Docker
([`qualite.md`](qualite.md#espace-coder)). Lancé hors de l'image, `scripts/verifier.sh`
échoue si un outil manque (« outil absent : … ») ; c'est voulu. Pour une
modification de documentation seule, déclare « sans exécution : documentation »,
vérifie les liens et lance quand même la commande. Voir
[`qualite.md`](qualite.md) pour le détail des contrôles et
[`CONTRIBUTING.md`](../CONTRIBUTING.md) pour la boucle de PR.

## 5. Débogage

### Journaux et santé

```bash
# suivre le serveur
docker compose -f docker-compose.yml -f docker-compose.dev.yml logs -f fxserver

# les 200 dernières lignes, ou depuis 10 minutes
docker compose -f docker-compose.yml -f docker-compose.dev.yml logs --tail 200 fxserver
docker compose -f docker-compose.yml -f docker-compose.dev.yml logs --since 10m fxserver

# la base
docker compose -f docker-compose.yml -f docker-compose.dev.yml logs mariadb
```

Les ressources préfixent leurs messages : `[gf_core]`, `[gf_lobby]`,
`[gf_attack]`, `[gf_redzone]`, `[gf_maps]`, `[gf_ui]`. Cherche `Started resource
gf_` pour confirmer le démarrage, puis les lignes `^1` (erreurs) et `SCRIPT
ERROR` pour les erreurs Lua.

`docker compose ... ps` indique `healthy`/`unhealthy`. En mode moniteur
(`TXADMIN=true`), `fxserver` reste `unhealthy` tant que l'assistant txAdmin n'a
pas été terminé : c'est attendu, pas une panne du jeu.

### Console et rechargement

- En mode direct (`TXADMIN=false`), `console.bat` attache la console du serveur
  de jeu : `restart gf_attack`, `ensure gf_redzone`, `stop`, `quit`.
- En mode moniteur (`TXADMIN=true`), `console.bat` parle au **mode moniteur**,
  pas au serveur de jeu : utilise la console de txAdmin pour les commandes de
  jeu (voir [installation.md](installation.md#panneau-web-txadmin)).
- Sans console : `python scripts/fivem_rcon.py restart gf_<nom>` envoie la
  commande par rcon (surcouche dev et `TXADMIN=false` seulement ; détail et
  autres outils d'essai dans [`pieges-fivem.md`](pieges-fivem.md) § 1).
- Scénario console rejouable (niveau T4 de la
  [stratégie de test](methode/strategie-de-test.md)) : `python
  scripts/scenario.py scripts/scenarios/redemarrage-attack.json` envoie les
  commandes rcon du scénario et attend les lignes de journal prévues ; code 0
  si tout passe, 1 à la première étape en échec. Un scénario se décrit en
  JSON (`rcon`, `attendre`, `absent`, `pause`) ; le texte attendu se recopie
  du code, jamais de mémoire. Chaque commande attend une nouvelle ligne.
  Le retour des lignes masquées par une lecture plus courte ou la fin d'une
  ligne horodatée déjà consommée ne vaut pas confirmation. Une nouvelle ligne
  distincte au même instant reste recevable. Pour `--journal-cmd`, conserver
  les horodatages UTC et fournir un journal aussi complet que possible.
- Erreurs de script dans le journal du serveur de développement :
  `docker compose -f docker-compose.yml -f docker-compose.dev.yml logs --no-color fxserver > fx.log`
  (hors du dépôt), puis `bash scripts/verifier-journal-serveur.sh fx.log`.
- Après une modification Lua ou NUI sous `server-data/`, `restart gf_<nom>`
  suffit le plus souvent. Si l'interface NUI garde l'ancien fichier,
  reconnecte-toi ou redémarre `gf_lobby`.
- Après une modification de `Dockerfile`, `docker/entrypoint.sh`,
  `docker-compose*.yml` ou `server.cfg`, il faut recréer :
  ```bash
  docker compose -f docker-compose.yml -f docker-compose.dev.yml up -d --build
  ```
- `Ctrl+P` puis `Ctrl+Q` détache la console **sans** arrêter le serveur. Ne
  ferme pas la fenêtre brutalement si tu veux garder les logs.

### Espace disque

Chaque construction (`verifier-docker.sh`, `compose ... --build`) laisse des
images `<none>` et des couches de cache : des dizaines de Go en quelques jours.

- `bash scripts/verifier-docker.sh` nettoie seul en fin de course : images
  orphelines supprimées, cache de construction ramené sous 4 Go
  (`GF_CACHE_MAX=8GB` pour garder plus, `GF_GARDER_CACHE=1` pour sauter).
- Après une reconstruction du serveur, ou en fin de session :
  `bash scripts/nettoyer-docker.sh` (même nettoyage borné), ou
  `bash scripts/nettoyer-docker.sh --tout` (tout le cache, et les images
  qu'aucun conteneur n'utilise). Conteneurs et volumes (base, txAdmin) ne
  sont jamais touchés.
- Sous Windows, le disque virtuel de Docker Desktop
  (`%LOCALAPPDATA%\Docker\wsl\disk\docker_data.vhdx`) ne rétrécit pas tout
  seul : l'espace libéré sert aux constructions suivantes mais ne revient à
  Windows qu'après compactage, dans un PowerShell **administrateur**, Docker
  Desktop quitté :

  ```powershell
  wsl --shutdown
  "select vdisk file=`"$env:LOCALAPPDATA\Docker\wsl\disk\docker_data.vhdx`"`nattach vdisk readonly`ncompact vdisk`ndetach vdisk" | Out-File -Encoding ascii "$env:TEMP\compacter.txt"
  diskpart /s "$env:TEMP\compacter.txt"
  ```

### Erreurs fréquentes

| Symptôme | Piste |
|---|---|
| `LICENSE_KEY est vide` / licence invalide | `.env` : clé absente, révoquée ou avec un `\r` ; réenregistre en UTF-8 sans retour chariot |
| `MAX_PLAYERS` refusé / « too many slots » | la clé gratuite est limitée à 48 places ; baisse `MAX_PLAYERS` |
| `service fxserver has neither an image nor a build context` | il manque la surcouche dev (ou prod) : garde les deux fichiers Compose |
| `fxserver` reste `unhealthy` | normal en mode moniteur avant la configuration txAdmin ; sinon regarde `logs fxserver` |
| Port 30120 déjà utilisé | un autre serveur FiveM tourne sur la machine |
| Le mode ne démarre pas | L’Attaque réunit 20 à 30 joueurs et la Domination 12 à 20 joueurs. Les escouades doivent pouvoir entrer entières. Pour un test sans progression, un fondateur peut saisir `startround` dans F8. |
| L'interface du lobby ne s'affiche pas | `lobbyui` dans la console F8 ; vérifie que `gf_lobby` est démarrée (elle attend `oxmysql` et `gf_db`) |
| « personnage provisoire » à l'arrivée au lobby | la base ne répond pas : cherche `[gf_db] ERREUR` et `base indisponible` dans le journal du serveur ; le vrai personnage revient seul |
| Le personnage est invisible | attends la fin du fondu ; vérifie l'ordre `gf_core` puis `gf_lobby` |
| `E2004 ... EACCES ... txData` | panne dev de txAdmin décrite en section 2 ; `TXADMIN=false` pour tester le jeu |
| `denied` / `manifest unknown` au `pull` | image GHCR privée : `docker login ghcr.io` avec un token `read:packages` |

[`depannage.md`](depannage.md) contient la table de dépannage complète.

### Faux positifs connus

- Le prompt **« Appuie sur E pour prendre ton véhicule »** reste affiché tant
  que le joueur est **à pied** : c'est normal. Il doit disparaître une fois
  dans la Sultan. La minimap montre la flèche « joueur » dans ce cas.
- Le **marqueur bleu** du point véhicule est un `DrawMarker` 3D : il paraît
  énorme quand on est tout près. C'est esthétique, pas un bug de gameplay.
- Le libellé **« Fin de la partie dans »** est une étiquette au-dessus du
  chrono ; le temps réel est le chiffre du HUD, pas un second texte.
- En Redzone, une partie peut démarrer **seule** : c'est prévu pour les tests.
- Les **touches synthétiques** (voir section 6) ne sont pas prises en compte
  par FiveM : ce n'est pas un bug du serveur.

## 6. Débogage assisté par un agent (Windows)

Cette section décrit une technique locale utile aux agents et aux développeurs
qui doivent **observer** le client sans jouer à la main. Elle ne fait pas
partie du serveur et n'ajoute aucune dépendance au projet.

- **Capturer la fenêtre du jeu**, même en arrière-plan : `PrintWindow(hwnd,
  hdc, 2)` avec le drapeau `PW_RENDERFULLCONTENT`. `CopyFromScreen` ne capture
  que le premier plan : si la GUI de l'agent est devant, on obtient le bureau,
  pas le jeu.
- **Cliquer les boutons NUI** : `SetCursorPos` puis `mouse_event` avec
  `LEFTDOWN`/`LEFTUP`. Le bouton **JOUER** du lobby répond à un clic
  synthétique ; les coordonnées sont en pixels écran, à recalculer si la
  résolution ou l'échelle change.
- **Le clavier n'est pas injectable en pratique** : FiveM ignore
  `keybd_event` ; dans nos essais, **E**, **T**, **W**, etc. ne font rien. Un
  agent peut donc observer, capturer et cliquer les menus, mais **pas conduire
  ni tirer** :
  pour un test de gameplay, c'est un humain qui joue, l'agent lit les logs et
  les captures.
- **Lire les logs** : `docker compose ... logs -f fxserver` et la console
  donnent l'état serveur ; les captures donnent le HUD, le chrono, les scores.
- **Confidentialité** : ne publie jamais une capture du bureau (GUI de l'agent,
  notifications, comptes, e-mail). Recadre sur la fenêtre du jeu et vérifie
  qu'aucune donnée personnelle n'est visible. Les captures de jeu seules
  suffisent pour un rapport.

### Passerelle de test NUI (T5 automatique)

Depuis la PR #130, le T5 « client unique » ne se fait plus à la main. La
ressource `gf_testbridge` expose la commande console `gf_bridge` ; elle est
**développement uniquement** : l'entrypoint ne l'active que si
`GF_DEV_TESTBRIDGE=true` (surcouche dev), elle n'est **jamais** `ensure` dans
`server.cfg`, et elle s'arrête d'elle-même si le convar `gf_dev_testbridge`
ne vaut pas `"true"`.

Le pilote lance tout le cycle :

```powershell
python scripts/verifier_nui.py
```

- Il démarre la passerelle (`stop` puis `ensure gf_testbridge` par rcon) et
  attend `[gf_testbridge] prêt (développement)`.
- Il lance le client FiveM s'il ne tourne pas déjà
  (`FiveM.exe +connect 127.0.0.1:30120`), attend
  `[gf_testbridge] client prêt`, puis, pour chaque page (`gf_admin`,
  `gf_maps`, `gf_menu`, `gf_screen`), il exécute `gf_bridge open <page> <requete>`.
  Le rapport doit confirmer `etat=ouvert`, au moins un calque et la page
  demandée au sommet. Le pilote capture le rendu, exécute
  `gf_bridge close <page> <requete>` avec un nouvel identifiant, puis attend
  `etat=ferme calques=0 sommet=aucun` avant la seconde capture. Pour `gf_screen`,
  il ouvre la visionneuse locale avec **Quitter** et sans flux vidéo.
  La [vérification du flux à deux](tests.md#direct-admin-à-deux-joueurs)
  complète ce contrôle de calque et de rendu.
- La similarité entre la capture ouverte et la capture fermée doit être
  **inférieure** au seuil (0,98 par défaut) : une page qui ne change pas le
  rendu est un échec. Les captures vont dans
  `%TEMP%\gf-nui\<horodatage>\` ; le dossier est refusé s'il est dans le dépôt.
- Il lit le journal client (`scripts/journal_client.py`) et les nouvelles
  lignes du serveur : toute erreur `SCRIPT ERROR` est un échec.
- Chaque ouverture et fermeture reçoit un UUID de 32 chiffres hexadécimaux
  minuscules. Le client le renvoie et le serveur le journalise dans le champ
  `requete`. Le pilote exige un rapport complet de cette demande dans le
  délai imparti. Un refus ou un échec de la course reste bloquant même s'il
  suit une confirmation. Pour un essai manuel, `gf_bridge open gf_menu`,
  `gf_bridge status gf_menu` et `gf_bridge close gf_menu` fonctionnent toujours
  sans identifiant.
- Comme dans `scripts/scenario.py`, les attentes consomment dans l'ordre les
  lignes horodatées du serveur. Les diagnostics de Docker Compose sont
  séparés. Une lecture vide, tronquée ou un changement d'en-tête ne rendent
  pas les anciennes réponses réutilisables. Les contrôles d'absence portent
  sur toutes les lignes observées depuis le début de la course, y compris
  avant une rotation.
- Dès que le pilote a demandé le démarrage de la passerelle, il envoie
  `stop gf_testbridge` en sortie, même après un incident ou si le journal
  était vide au départ. Un arrêt refusé fait échouer le contrôle.
- Il referme le client en fin de course **s'il l'a lancé** (`--garder-client`
  pour le laisser ouvert, `--sans-client` pour exiger un client déjà connecté,
  `--pages` pour restreindre la liste, `--seuil` pour le rendu).
- Codes de sortie : `0` tout passe, `1` contrôle en échec, `2` prérequis
  manquant (passerelle désactivée, client absent, timeout, sortie dans le
  dépôt).

Au poste de développement, prévoir un admin pour les commandes protégées. Avec le
client connecté, `gf_bridge whoami` imprime dans la console
`[gf_testbridge] identifiants : license:…` ; pose le principal par rcon avec
`add_principal identifier.license:… group.admin`, ou renseigne
`ADMIN_IDENTIFIERS` dans `.env` puis recrée le serveur. Ne modifie jamais le
contrôle admin du jeu pour faire passer le test.

Ce que la passerelle ne couvre pas — une page qui n'apparaît qu'en match, un
clic précis dans la page, une action à deux joueurs — reste **T6** : écris le
scénario et demande-le à l'utilisateur avant la porte G3. Ne demande jamais un
test que `verifier_nui.py` sait faire.

## 7. Sécurité et données sensibles

- Ne commite **jamais** `.env`, `server-data/secrets.cfg`,
  `server-data/cache/` ni la clé `CFX_LICENSE_KEY`. `.env` et `secrets.cfg`
  contiennent la licence, les mots de passe MariaDB et les identifiants admin.
- `secrets.cfg` est généré par l'entrypoint (mode 600) ; ne le copie pas dans
  un ticket, une PR ou une capture.
- `players.json`, les logs de connexion et les captures peuvent contenir des
  **identifiants license/fivem** : masque-les avant de partager.
- txAdmin n'écoute que sur `127.0.0.1:40120` : pour un accès distant, tunnel SSH
  ou reverse proxy TLS, mot de passe fort et double authentification.
- MariaDB n'expose aucun port sur l'hôte : ne publie pas 3306 pour « aller plus
  vite ».
- `docker compose ... down -v` efface les volumes ; sauvegarde avant, et ne
  touche jamais aux volumes `sol-prod-*` depuis un poste de dev.

## 8. Checklist de test avant une PR

Les niveaux de test exigés selon le type de changement sont dans la
[stratégie de test](methode/strategie-de-test.md) ; cette liste est le
minimum commun pour toute PR qui touche le serveur.

- [ ] `bash scripts/verifier-docker.sh` passe (mêmes étapes qu'en CI, tests
      compris).
- [ ] Le serveur démarre et chaque ressource `ensure gf_*` de `server.cfg`
      est lancée, sans `SCRIPT ERROR` dans le journal.
- [ ] `http://127.0.0.1:30120/info.json` répond en 200.
- [ ] Le lobby s'affiche, le personnage est visible, **JOUER** lance le mode.
- [ ] Le scénario touché est reproduit : Redzone, Attaque `startround` (console F8),
      éditeur de maps, commande admin…
- [ ] Aucun secret dans le diff : `git diff --cached` ne contient ni `.env`, ni
      `secrets.cfg`, ni clé de licence.
- [ ] La PR décrit **ce qui a été exécuté** et **comment le refaire** (section
      « Tests et preuve » du modèle de PR).
