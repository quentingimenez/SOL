# Pièges FiveM et méthode d'essai en jeu

Ce document rassemble ce qui a coûté des heures à des agents (et à des
humains) sur ce dépôt, avec l'outil ou la règle qui l'évite. Chaque point a été
observé en jeu ; les chiffres viennent de mesures, pas d'estimations.

À lire avant de toucher au rendu, à la caméra, au ped ou à un natif que tu n'as
jamais appelé.

## 1. La boucle d'essai

Une boucle lente pousse à changer plusieurs choses à la fois, et on ne sait
plus laquelle produit quel effet. Une boucle courte permet **un changement par
essai**.

| Étape | Commande | Durée |
|---|---|---|
| Recharger une ressource | `python scripts/fivem_rcon.py restart gf_lobby` | 1 à 2 s |
| Lire les erreurs du client | `python scripts/journal_client.py --ressource gf_lobby` | immédiat |
| Voir l'écran | `powershell -File scripts\capturer-jeu.ps1` (image dans `%TEMP%\gf-captures`) | 1 s |
| Signature d'un natif | `python scripts/native.py CreateRuntimeTxd` | immédiat |

- `fivem_rcon.py` ne marche qu'avec la surcouche `docker-compose.dev.yml` et
  `TXADMIN=false` (voir [`debug-test.md`](debug-test.md) § 2) : le conteneur
  tire alors un mot de passe rcon aléatoire à chaque démarrage. Un conteneur
  créé avant cette fonctionnalité doit être recréé une fois.
- `restart` d'une ressource la recharge aussi chez les clients connectés (le
  journal client montre un nouveau « Creating script environments for … ») :
  pas besoin de relancer FiveM. Si la NUI garde l'ancien fichier, se
  reconnecter.
- `restart` relit les scripts mais **pas le `fxmanifest.lua`** : un fichier
  ajouté au manifeste (ex. `index.lua` dans `shared_scripts`) n'est pas chargé
  (« attempt to index a nil value (global …) »). Lancer d'abord
  `python scripts/fivem_rcon.py refresh`, puis le `restart`.
- `journal_client.py` sort en code 1 s'il trouve une erreur depuis le dernier
  chargement de la ressource : un agent peut s'en servir comme test.
- `native.py` lit un cache local (`~/.cache/fivem-natives`). Il se remplit une
  fois avec le réseau : `python scripts/native.py --update`. Un agent sans
  réseau demande à l'orchestrateur de le faire.

### Règles

1. **Un changement par essai**, et noter ce qu'on attend avant de regarder.
2. **Critère mesurable** : « les pieds à 80 % de la hauteur d'écran », « aucune
   erreur dans le journal client », pas « ça ressemble à la maquette ».
3. **Mesurer au lieu de deviner** : un `print` temporaire de la valeur en jeu
   (hauteur, coordonnées, retour du natif), puis le retirer.
4. **Trois essais ratés sur la même piste : s'arrêter** et écrire ce qui a été
   essayé, observé et supposé. Ne pas enchaîner un contournement de plus.
5. **Un seul agent par serveur et par client de test.** Deux agents sur le même
   conteneur ou le même FiveM se cassent mutuellement leurs essais (lancement
   d'un mode pendant que l'autre capture, changement de branche sous les pieds
   de l'autre).
6. **`restart` d'une dépendance arrête celles qui en dépendent, sans les
   relancer.** Mesuré le 28 novembre 2026 : après `restart gf_ui` et
   `restart gf_weapons`, `restart gf_thumbs` et `restart gf_inventory`
   répondent « Can't restart a stopped resource ». gf_ui (calques NUI) et
   gf_core sont des dépendances de beaucoup de ressources : pour les essayer,
   recréer le conteneur (`up -d --force-recreate fxserver`) plutôt que les
   redémarrer à chaud, puis vérifier que chaque ressource `ensure gf_` a
   démarré. `python scripts/contrats.py --doc` liste qui dépend de quoi.

## 2. Natifs

- **docs.fivem.net/natives n'est pas lisible par un outil de lecture web** :
  c'est une application JavaScript, chaque URL renvoie la même page. Utiliser
  `scripts/native.py`.
- **Un natif n'est pas « cassé » avant le test minimal** : une ressource de
  test qui appelle ce seul natif et affiche ce qu'il renvoie. Si le test
  minimal marche, l'erreur est dans l'appel.
- **`script error in native 00000000786d8bc3: invalid handle`** : le nombre
  est le hash du natif. `journal_client.py` le traduit
  (`CREATE_RUNTIME_TEXTURE_FROM_IMAGE`) et affiche sa signature ;
  `native.py 00000000786d8bc3` aussi.
- **`IS_ENTITY_DEAD` est un natif client** (`python scripts/native.py IsEntityDead`
  le liste `[ENTITY, client]`) : côté serveur, ne pas compter dessus. La mort se
  lit par `GetEntityHealth(ped) <= 0`, et cette vie est celle que le client
  réplique, avec plusieurs secondes de retard (voir
  [`chantiers-techniques.md`](chantiers-techniques.md) C3).
- **`pcall` cache la vraie erreur** : afficher le message d'erreur du `pcall`,
  pas un texte générique (« image introuvable » a masqué un `invalid handle`).
- **Un natif qui retourne BOOL rend le nombre `1` pour vrai et `false` pour
  faux en Lua FiveM** : ne jamais comparer son résultat à `true` (une ressource
  qui exigeait `admin == true` refusait le panneau F10 et masquait l'entrée
  ADMIN du menu Échap).
  Tester sa valeur de vérité ou le normaliser en booléen — par exemple
  `core:Peut` (ex-`core:IsAdmin`) renvoie désormais un vrai booléen (`allowed == true or
  allowed == 1`) depuis cette correction, y compris via l'export.
- **`sender` des événements de jeu serveur est une chaîne** :
  `weaponDamageEvent`, `explosionEvent`, `ptFxEvent`… reçoivent l'identifiant
  du joueur en `"3"` et non en `3` (`std::to_string(client->GetNetId())` dans
  `ServerGameState.cpp`), même si la documentation indique `number`. Le
  convertir avec `tonumber` avant d'indexer une table par joueur : sinon la
  recherche rend `nil` sans erreur (tous les tirs entre joueurs étaient
  annulés pour « modes différents »).
- **`sv_filterRequestControl` au-dessus de 0 bloque tout dans un monde sans
  population** : lu dans `ServerGameState.cpp` (build 38435), pas vu en jeu.
  `SetRoutingBucketPopulationEnabled(bucket, false)` fait passer les joueurs de
  ce monde pour « strict », et le filtre refuse alors chaque prise de contrôle
  (par exemple la voiture vide d'un autre). Tous nos modes sont dans ce cas.
- **Le 2ᵉ argument de `ClonePed` est `isNetwork`, pas l'angle** :
  `ClonePed(ped, isNetwork, bScriptHostPed, copyHeadBlendFlag)`. Un angle non
  nul à cette place crée un clone en réseau, que les autres joueurs reçoivent.
- **`overrideDefaultDamage` ne prouve pas une triche.** D'après la doc de
  `ServerGameState.cpp` (cfx), `weaponDamage` n'est valide que si ce drapeau est
  levé ; sinon le jeu déduit les dégâts des métadonnées de l'arme, et
  `CWeaponDamageEvent::Parse` met `weaponDamage` à `0`. Les tirs honnêtes relevés
  en production annoncent 31 à 50 : ils portent donc ce drapeau. `willKill` est,
  selon la même doc, l'avis du client du tireur : un tir mortel honnête le porte
  aussi (`tests/lua/core_tirs_test.lua`). Aucun des deux ne fonde un refus. Le
  journal `gf_match_events` garde `degats` et `willKill`.
- **Un joueur ne voit plus les autres au-delà de 424 m, par défaut.** Le rayon
  de synchronisation OneSync sans réglage vaut 424 m (`GetDistanceCullingRadius`,
  `ServerGameState.h`), et le dépôt ne règle aucun rayon (`server.cfg`,
  `resources/`). `Config.ShotValidation.maxDistance` (700 m) laisse une marge
  au-dessus : c'est une déduction du code, non mesurée en jeu. Si la portée
  OneSync change, revoir aussi `Config.MaxKillDistance`.
- **`weaponDamageEvent` peut viser plusieurs joueurs** (`hitGlobalIds`).
  D'après la documentation FiveM de l'événement (code FXServer non relu, à
  confirmer en jeu) : `hitGlobalId` est la première entité touchée,
  `hitGlobalIds` la liste de toutes. Vérifier seulement `hitGlobalId` laisse
  passer les autres. La liste vient du client du tireur : une valeur
  qui n'est pas un entier fait refuser tout l'événement, elle n'est jamais
  ignorée.

## 3. Textures et fond de scène

- **`CreateRuntimeTextureFromImage(txd, nom, fichier)` attend le handle** que
  renvoie `CreateRuntimeTxd(nomDuDictionnaire)`, pas le nom du dictionnaire.
  Même règle pour `CreateRuntimeTextureFromDuiHandle`. Les natifs de dessin
  (`DRAW_TEXTURED_POLY`, `DrawSprite`…) prennent ensuite les **noms**.
  `tests/test_depot.py` refuse un nom passé à la place du handle.
- **L'image doit être déclarée dans `files {}`** du `fxmanifest.lua`, sinon le
  client ne la reçoit pas. `tests/test_depot.py` le vérifie pour toute image
  citée par un fichier client.
- **La NUI est dessinée par-dessus le jeu** : un fond CSS opaque cache le ped.
  Un fond « derrière le personnage » se dessine dans le monde 3D
  (`gf_lobby/backdrop.lua` + `DRAW_TEXTURED_POLY`, voir [`lobby.md`](lobby.md)
  § 8), la NUI garde un fond transparent.
- **`DRAW_TEXTURED_POLY` ne dessine qu'une face** : celle vers laquelle pointe
  `(b - a) × (c - a)`. Dans le mauvais ordre de sommets, rien ne s'affiche et
  aucune erreur n'apparaît.

- **`THREE.CfxTexture` ne voit pas les pages NUI** (GTA V Legacy, build 3889,
  mesuré le 2 décembre 2026) : un carré opaque affiché par une page est absent
  de l'image capturée. Pour montrer le HUD dans une vidéo, le redessiner.
- **Rendu dans le canvas WebGL ou dans une cible : sens opposés**. Le shader
  retourné (`1.0 - uv.y`) sert à `readRenderTargetPixels` ; un canvas WebGL lu
  directement (`drawImage`, `VideoFrame`) veut `uv.y`, sinon l'image est à
  l'envers.
- **La texture peut devenir noire pendant quelques images.** Sur le
  build 3889, `gf_screen` garde le dernier rendu pendant trois captures
  au plus. Cinq points prélevés sur la texture alimentent un témoin de 1 px
  sur le GPU. La quatrième image noire passe, pour respecter les fondus.
  Avec Three.js r101 embarqué, passer la cible de ce témoin en troisième
  argument de `render(scene, camera, cible)`. Un simple `setRenderTarget`
  avant `render(scene, camera)` a laissé le témoin vide pendant les essais.
- **Un gros événement latent peut éjecter le joueur** : 1,7 Mo envoyés au
  serveur à 2 Mio/s donnent `latent event packet overflow` et la déconnexion ;
  une quantité proche à 250 Ko/s passe (limite détaillée au § 12).

- **Une fonction native du navigateur rangée dans un objet ne s'appelle pas
  comme une méthode** : `deps.requestAnimationFrame(f)` lève « Illegal
  invocation » dans la NUI, alors que les tests Node passent. Écrire
  `(0, deps.requestAnimationFrame)(f)`.
- **Les octets WebM passent par le pont NUI brut.** Sur le client Windows
  testé, un POST binaire et sa réponse via `RegisterRawNuiCallback` ont
  conservé les 262 147 octets de la sonde, y compris les octets nuls et
  non UTF-8. Vérifier `req.resource`, `req.method` et `req.path`, qui inclut
  ici la requête `?ticket=…`. Répondre même en cas de refus. Tester à nouveau
  le trajet dans FiveM après une mise à jour de la plateforme.
- **Relire le manifeste lors d'un ajout de script.** Avec `gf_killcam`, un
  simple `restart` sur la copie de test a laissé la page sans configuration.
  La capture déclenchée par la sonde a utilisé 854 × 480. Après `refresh`
  puis `restart gf_killcam`, le client a chargé `enregistrement.lua` et
  reçu la configuration 1280 × 720.
- **Un `SendNUIMessage` envoyé avant le chargement de la page est perdu**
  (journal : « has no UI frame »). La page annonce qu'elle est prête, et le Lua
  renvoie alors ce qui compte.
- **`font-style: italic` sans fonte italique coupe la dernière lettre.** Le
  navigateur penche les lettres droites (14°) sans élargir la boîte du texte :
  en 28 px, le « E » d'« ESCOUADE » dépasse de 5,1 px, et `overflow: hidden` les
  masque (mesuré en jeu, Chromium 144). La fonte penchée du dépôt porte cette
  place ([charte](front-end/charte-graphique.md#embarquement-des-polices)).

## 4. Ped et caméra

- **La racine du ped est 1,03 m au-dessus des semelles** (mesuré avec
  `GetEntityHeightAboveGround` sur `mp_m_freemode_01`). Le bas de
  `GetModelDimensions` (-1,30) est 0,27 m **sous** les semelles : s'en servir
  pour poser les pieds les fait flotter.
- **`gf_core` dégèle le ped à la fin de chaque spawn**, puis émet
  `gf_core:spawned`. Une scène dans le vide doit regeler le ped **dans le
  gestionnaire de l'événement**, pas après un `SetTimeout` : sinon il tombe un
  court instant.
- **Quitter la vue spectateur remet la visibilité mémorisée à son entrée.**
  `NetworkSetInSpectatorMode(false, ped)` rend au ped l'état qu'il avait au
  `NetworkSetInSpectatorMode(true, …)`. En attaque, le mort est d'abord masqué
  par `gf_core` (`setSpectator`), puis regarde un allié. À la manche suivante,
  `gf_core` le rend visible et `gf_attack` sort ensuite de la vue spectateur :
  le joueur redevenait invisible pour les autres pendant toute la manche.
  Après la sortie, toujours rappeler `SetEntityVisible(ped, true, false)` et
  `SetEntityCollision(ped, true, true)`
  (`tests/lua/attack_spectateur_test.lua`).
- **Un dégât annulé par le serveur s'affiche quand même chez le tireur.**
  `CancelEvent()` sur `weaponDamageEvent` protège la victime, mais le jeu du
  tireur a déjà joué la touche sur sa copie : il voit un corps tomber, la
  victime reste vivante pour tous les autres (désynchronisation). Toute règle
  de refus (zone, véhicule) doit donc aussi être appliquée **avant** le tir,
  sur le jeu du tireur : `SetEntityCanBeDamaged(pedDistant, false)` là où le
  serveur refuserait, avec une marge plus stricte que la sienne
  (`gf_redzone/regles.lua`, `tests/lua/redzone_regles_test.lua`).
  Dans un tir mêlé (une victime permise, une interdite), le serveur rend le
  dégât aux seules victimes permises (`gf_core:degat`) : voir
  `docs/evenements-serveur.md`.
- **`SetEntityNoCollisionEntity(ped, vehicule)` rend le véhicule transparent
  aux balles de ce ped**, occupants compris (symptôme constaté en redzone :
  un joueur en véhicule ne prenait aucun dégât). L'anti-écrasement ne coupe
  donc les collisions qu'avec un véhicule proche et en mouvement
  (`gf_core/ecrasement.lua`) ; à l'arrêt ou au loin, il reste solide.
- **Couper la collision d'un ped sans le geler le fait traverser le sol.**
  `SetEntityCollision(ped, false, false)` laisse la gravité agir : le corps
  tombe sous la carte, et la caméra du joueur le suit (symptôme en redzone :
  la victime voyait sous le sol entre sa mort et la killcam). Toujours
  `FreezeEntityPosition(ped, true)` **avant** de couper la collision ; le
  spawn de `gf_core` dégèle ensuite (`gf_redzone/client.lua`,
  `tests/lua/redzone_mort_test.lua`).
- **Au lobby, dégeler le ped le fait tomber** : la scène est dans le vide, à
  1000 m d'altitude, et seul `FreezeEntityPosition(ped, true)` le porte
  (symptôme, vu en jeu : le personnage disparaissait de la scène en fermant
  l'éditeur de maps, et la boussole du radar s'affichait par-dessus le lobby).
  Une page qui gèle le ped à l'ouverture ne doit ni le dégeler ni rallumer le
  radar à la fermeture quand `gf_mode` vaut `lobby` (`gf_maps/client.lua`,
  `releasePlayer`, `tests/lua/maps_editeur_ped_test.lua`). En filet,
  `gf_lobby` replace tout ped dégelé (`gf_lobby/maintien.lua`,
  `tests/lua/lobby_scene_test.lua`). Changer de genre dans l'éditeur de
  personnage (`SetPlayerModel`) ne fait pas tomber le ped : vérifié en jeu.
- **Une scène dans le vide reçoit la pluie, et seules les gouttes devant le ped
  se voient.** Le fond dessiné (`DRAW_TEXTURED_POLY`) cache celles qui tombent
  derrière lui : deux captures du fond à 10 s d'écart sont identiques en plein
  orage, alors que le joueur voit des gouttes passer devant le personnage.
  `SetRainLevel(0.0)` les coupe (`GetRainLevel` passe de 0,76 à 0,00, mesuré
  le 4 décembre 2026) et `SetRainLevel(-1.0)` rend la pluie de la météo (0,75
  de retour en partie) : `gf_lobby/weather.lua`.
- **Une seule ressource pilote l'heure** — gf_core maintient midi avec
  NetworkOverrideClockTime. Ne pas libérer l'horloge à la sortie du lobby
  ou à la fin des photos. Le retour à midi peut prendre plusieurs secondes.
  gf_lobby gère la météo et ses deux lumières de studio, gf_thumbs libère
  uniquement la météo persistante qu'il a demandée.
- **Calculer la géométrie dans un module pur** (sans natif), testé hors du jeu
  par `tests/lua/*.lua`, comme `gf_lobby/backdrop.lua` et
  `tests/lua/lobby_backdrop.lua`. Le jeu ne sert plus qu'à confirmer, et
  `scripts/verifier.sh` lance ces tests à chaque contrôle.

## 5. Client FiveM sous Windows

- **Lancer le client par l'explorateur** :
  `Start-Process explorer.exe 'fivem://connect/127.0.0.1:30120'`. Un
  lancement direct de `FiveM.exe` depuis un autre programme peut être refusé.
- **Après ajout d'un fichier au manifeste**, lancer `refresh` avant
  `restart gf_screen`. Au premier essai, le client avait repris le script
  modifié sans télécharger le nouveau fichier `base64.lua`.
- **Le répertoire de travail seul ne garantit pas le lancement.** Sur
  Windows aussi, FiveM a refusé un lancement direct depuis PowerShell.
  Le [pilote NUI](../scripts/verifier_nui.py) confie désormais à
  [l’Explorateur Windows](../scripts/lancer-client-nui.ps1) un raccourci
  temporaire avec le dossier du binaire comme répertoire de travail et
  `+connect 127.0.0.1:30120` en argument. Il laisse le temps à l’Explorateur
  de lire le fichier avant de le retirer, y compris en cas d’erreur.
  `GF_FIVEM_EXE` permet de choisir un binaire installé ailleurs. Si le
  client est déjà ouvert, le pilote le laisse ouvert.
- **Refermer le client qu'on a lancé soi-même** (AGENTS.md § 5) : un agent qui
  a ouvert FiveM sans que l'utilisateur le demande le ferme en fin de tâche
  (`Get-Process -Name 'FiveM*' | Stop-Process -Force`).
- **Chargement bloqué (« Loading game », 64 %)** : fermer FiveM et relancer ;
  aucune modification du serveur n'est en cause.
- **Pas de captures en rafale** : plusieurs `PrintWindow` par seconde font
  clignoter le jeu en noir chez le joueur. `capturer-jeu.ps1` refuse une
  capture moins de 5 s après la précédente.
- **Aucun fichier de travail dans le dépôt** (AGENTS.md § 5) : captures,
  journaux copiés et notes vont hors de l'arbre. `capturer-jeu.ps1` écrit par
  défaut dans `%TEMP%\gf-captures` et refuse une sortie dans le dépôt.
- **Le clavier n'est pas injectable** (voir [`debug-test.md`](debug-test.md)
  § 6) : un agent peut cliquer la NUI, pas conduire ni tirer.

## 6. Modèles d'armes faits dans Blender (Sollumz)

- **Le verre GTA (`glass_spec.sps`) voile ce qui est derrière lui** : reflets
  et effet de bord blanchissent les couleurs sombres vues à travers, même avec
  une texture à 10 % d'opacité. Un décor placé sous du verre (silencieux
  « boule à neige » du Winter Drum Rouge) passe en `emissive.sps`
  (`emissiveMultiplier` ≈ 2,5) pour garder ses couleurs, et le verre reçoit une
  carte de reflets faible.
- **L'aperçu Eevee d'un matériau Sollumz en verre est opaque** : il faut forcer
  la transparence du matériau dans le script de rendu pour juger le résultat ;
  le jeu, lui, lit l'alpha de la texture.
- **Une texture intégrée doit être un fichier DDS** : Sollumz refuse un PNG
  à l'export. Un DDS non compressé A8R8G8B8 avec ses mipmaps convient.
- **Un composant `CWeaponComponentSuppressorInfo` tire depuis son os
  `Gun_SuMuzzle`** : le placer au bout du modèle, devant le trou de sortie.

## 7. Exports entre ressources

- **Une fonction ne traverse pas un export.** Une table d'appel passée à
  `exports.gf_core:RegisterMode(...)` conserve ses chaînes, ses nombres et ses
  tables, mais ses fonctions arrivent de l'autre côté avec un autre type :
  `type(def.canJoin) ~= 'function'`, et le registre refuse le contrat
  (`RegisterMode refusé : attack par gf_attack (canJoin invalide)`, vu au
  démarrage après C23). Le contrat nomme donc l'export à appeler
  (`canJoinExport = 'CanJoin'` ou `allowDamageExport = 'AllowDamage'`).
- **Un export Lua appelé par son nom attend un receveur.** L'écriture
  `ressource:AllowDamage(tireur, victime)` le fournit automatiquement.
  Avec un nom dynamique, écrire `local ressource = exports[def.resource]`
  puis `ressource[def.allowDamageExport](ressource, tireur, victime)`.
  Le relais Cfx retire le premier argument. Le défaut passe inaperçu
  pour un export sans paramètre comme `CanJoin()`. Sur le serveur de test,
  l'appel sans receveur pour les joueurs 21 et 32 ne transmettait que 32.
  Le registre refusait alors un adversaire en Domination. En Redzone,
  la lecture d'une victime absente pouvait déclencher le traitement d'erreur
  du mode. Le harnais `tests/lua/lib/monde.lua` reproduit le comportement
  du relais dans `tests/lua/performance_modes_test.lua`.
- **Un rappel (`cb`, `suite`) reçu de FiveM n'est pas `type(cb) == 'function'`.**
  Passé à l'export d'une autre ressource, ou donné à un callback NUI, il arrive
  comme une référence de fonction : une table avec `__call` (`funcref_mt` dans
  `scheduler.lua` de citizen). L'appeler marche ; tester son type rend faux, et
  la réponse ne part jamais, sans aucune erreur. C'est arrivé à `gf_menu`,
  `gf_admin`, `gf_screen` et `gf_lobby` (NUI), puis à `gf_stats:GetPlayerStats`
  et `gf_stats:OffrirTrefles` (exports). Même défaut dans `DepenserTrefles` :
  le refus de paiement se perdait et le pass premium restait acquis sans payer.
  Tester avec `estAppelable`
  (`gf_stats/server.lua`), et appeler le rappel dans les tests avec une table
  `__call` en plus d'une fonction Lua (`tests/lua/lobby_hub_callbacks_test.lua`,
  `tests/lua/stats_exports_test.lua`).

## 8. Base de données (oxmysql)

- **Une requête oxmysql qui échoue n'appelle pas son rappel.** En mode rappel,
  `logError` (`dist/build.js`) écrit l'erreur avec `console.error` sans appeler
  le rappel : un code qui libère un verrou ou prévient le joueur seulement dans
  le rappel reste bloqué. Seul le mode promesse reçoit l'erreur en second
  argument, et les formes `.await` (`lib/MySQL.lua`) en font une erreur Lua : à
  entourer de `pcall`. **`exports.oxmysql:execute` ne rend pas un nombre.**
  Alias de `query`, il rend pour un INSERT, un UPDATE ou un DELETE la table
  d'en-tête `{ affectedRows = n, ... }` : `tonumber` la ramène à `nil`, et
  `(tonumber(r) or 0) < 1` prend chaque succès pour un échec. `update` rend le
  nombre `affectedRows`. Les erreurs d'exécution de `query`, `execute`,
  `single`, `scalar`, `update` et `insert` contiennent aussi les paramètres SQL.
  Parade : `requete` (`gf_stats/boutique.lua`) répond `(nil, 'panne')` après
  `DELAI_GARDE_SQL` (10 s) sans rappel et ignore un rappel tardif ; les comptes
  de lignes passent par `update`. Bouchons fidèles :
  `tests/lua/boutique_server_test.lua` (table d'en-tête, mode silence).
  Trouvé par une relecture indépendante de la boutique v1 : remboursement réussi
  annoncé comme échoué, verrou d'achat bloqué jusqu'à la déconnexion.

## 9. Poids des modèles 3D

- **Un petit fichier peut peser très lourd dans le jeu.** Le chargeur
  `w_pi_rmg40incognito_mag6.ytd` (retiré par #204) pesait 8,5 Mo sur le disque et **199 Mio**
  en mémoire. Le poids est écrit dans l'en-tête RSC7 (16 octets), pas dans la
  taille du fichier : `scripts/poids_modeles.py` le lit, et FXServer l'alerte au
  démarrage (`Asset … uses … MiB of … memory`).
- **Les paliers sont 16, 32 et 64 Mio, pour chaque partie séparément** : mémoire
  système et mémoire graphique (`ResourceStreamComponent.cpp` de citizenfx/fivem,
  `ValidateSize`). Le script additionne les deux.
- **La mémoire graphique, c'est surtout les textures.** Sur les 768 `.ytd` des
  armes, la mémoire système pèse 6 Mio au total ; le reste est dans les pixels.
- **Le calcul est exact** : une fois décompressé, un modèle fait exactement la
  somme des deux parts (867 fichiers vérifiés, dont tous ceux qui ont le bit 4 des
  pages, décompressés avec zlib).

## 10. Textures et haute qualité des armes

Ce qui suit est vérifié dans les fichiers du dépôt, dans les photos prises en jeu
par `gf_thumbs` et dans le code public de FiveM (`citizenfx/fivem`, commit
`8cbec36a`). Les inférences sont marquées. Le moteur de GTA lui-même n'est pas public.

- **La texture d'un modèle est celle de `txdName`**, dans
  `weaponarchetypes.meta`, pas celle du fichier du même nom. `w_ar_akpaj.ydr`
  prend `akpaj.ytd` : la photo de l'arme est bien texturée, et il n'y a pas de
  `w_ar_akpaj.ytd`.
- **Le nom du fichier est le nom du modèle** : FiveM l'enregistre sans son
  extension (`LoadStreamingFile.cpp`, `FindSlot(nameWithoutExt)`).
- **`_hi.ydr` et `+hi.ytd` ne sont cités dans aucun `.meta`** (`git grep` sur
  tout le dépôt). Le jeu les charge donc par leur nom : inférence, le moteur n'est
  pas public. Sans eux, une arme utilise son modèle normal : avant #204 et la
  correction C34, 233 armes du dépôt n'avaient aucun de ces fichiers, et 232 ont une photo prise
  en jeu (`WEAPON_SUNCHASEREASTER` n'en a pas).
- **Un `_hi.yft` de véhicule identique au modèle normal n'est pas inutile.** Sa
  présence force le niveau de détail le plus haut ; sans lui, la fonction rend le
  niveau moyen (`CrashFixes.DecalCallbacks.cpp`, commentaire lignes 36 à 44).
  Beaucoup de créateurs copient le fichier exprès. FiveM corrige le plantage sans
  ce fichier pour les véhicules seulement.
- **Non prouvé** : avec un `_hi.ydr` différent et un `+hi.ytd` identique (ou
  l'inverse), on ne sait pas où le modèle haute qualité prend ses textures.
  Les 14 `+hi.ytd` de ce cas ont été retirés par #201 ; les 4 paires inverses
  qui restent après #204 sont laissées en place jusqu'à l'essai en jeu
  (chantier [C34](chantiers-techniques.md)).

## 11. server.cfg

- **Un point-virgule dans un commentaire termine ce commentaire** : FXServer
  exécute la suite de la ligne comme une commande. Vu au démarrage avec
  « … donc les mods ; décision » : `No such command décision.` Sans danger ici,
  mais un commentaire qui contient « ; quit » arrêterait le serveur. Gardé par
  `test_server_cfg_n_execute_aucun_commentaire`.

## 11. oxmysql

- **Base qui tombe en cours de jeu : la fonction de retour n'est jamais
  appelée.** `getConnection` échoue hors du `try` d'oxmysql (lu dans
  `oxmysql/dist/build.js`) ; un `.await` attend alors sans fin. Toute requête
  dont dépend un joueur a donc sa propre limite de temps (modèle :
  `Store:ask` dans `gf_lobby/character_store.lua`).
- **Une erreur SQL ne rappelle pas non plus**, sauf avec
  `mysql_option 'return_callback_errors'` dans le manifeste : l'erreur arrive
  alors en second argument.
- **Le texte d'une erreur contient les paramètres**, donc des identifiants de
  joueurs : n'en journaliser que la dernière ligne.
- **Une requête abandonnée peut s'exécuter plus tard.** Une écriture annoncée
  « non enregistrée » après sa limite peut passer quand même : elle porte donc un
  numéro de révision, et une version plus ancienne n'écrase jamais une plus
  récente (`gf_lobby/character_store.lua`, ADR 0017).

## 12. Réseau

- **Une moyenne élevée peut masquer des gels.** Avec FiveM à 60 i/s sur
  le serveur de développement Windows, un direct en Haute affichait 29,5 i/s
  et sept pauses de 200 ms ou plus en 31 s. Un lot avec une image clé a mis
  859 ms de la capture à la réception. Des lots suivants l'ont dépassé.
  Le [réassemblage de FiveM](https://github.com/citizenfx/fivem/blob/master/code/components/citizen-resources-core/src/EventReassemblyComponent.cpp)
  prévoit des attentes de 250 ms avant de réessayer des fragments.
  Sur un premier échantillon de 9 466 lots en local, les 91 retards de montée
  de plus de 300 ms se situaient tous hors de la plage de 1 280 à 1 535
  octets de données utiles modulo 2 047. Un essai limité aux grands lots
  a encore donné 903 ms sur une clé de 13 310 octets. Ces observations
  ont guidé le réglage de la fin de chaque envoi fragmenté.
  Mesurer séparément la capture, la réception serveur, la réception NUI
  et les instants de dessin. Ne consigner que les tailles, les séquences
  et les temps. Voir [le direct admin](adr/0027-fluidite-ecran-admin.md).
- **Un client envoie au plus 150 fragments par seconde, rafale 175.** Un
  événement latent client vers serveur est découpé en fragments de 2047 octets ;
  chacun consomme un jeton du limiteur `latentEventFlood` du joueur. Les
  retransmissions comptent aussi. Au-delà, FXServer éjecte le joueur avec
  `latent event packet overflow`. Seul le sens client vers serveur est concerné.
  Le seuil vient de `ReassembledEventPacketHandler.cpp` (citizenfx/fivem) : il n'a
  pas été mesuré en jeu ; l'éjection, elle, a été vue en production après la PR #205.
- **Le débit demandé compte moins que la latence qu'il produit.**
  `EventReassemblyComponent.cpp` convertit le débit en fragments par seconde
  (`bps / 2047`), puis prend la pause entre deux fragments en millisecondes
  entières. 786 432 o/s donnent 384 fragments par seconde demandés, une pause de
  2 ms, donc **500 fragments par seconde réels** : au-dessus de 150, éjection. Le
  même calcul à 256 000 o/s (environ 125 fragments par seconde) restait sous la
  limite, d'où l'absence d'éjection avec la PR #200.
- **Les convars de la limite sont lues une seule fois.**
  `rateLimiter_latentEventFlood_rate` et `_burst` sont lues à la création du
  limiteur, c'est-à-dire au premier fragment latent reçu par le serveur
  (`KeyedRateLimiter.h`). Elles se posent donc dans `server-data/server.cfg`, avant
  toute connexion. Un changement en cours de partie ne touche pas les limiteurs
  déjà créés : il faut redémarrer le serveur.
- **`GetConvar` rend toujours une chaîne.** `GetConvar('rateLimiter_latentEventFlood_rate', '150')`
  rend `'600'`, pas `600`. Sans `tonumber`, le calcul ne voit pas de nombre et
  retombe en silence sur la valeur sûre (`GFKillcamDebit.sur`, dans
  `gf_killcam/debit.lua`) : le clip part trop lentement, sans aucune erreur.
- **Le réglage 600 n'est pas encore mesuré en jeu.** Son effet vient du code de
  FXServer et d'un modèle pur testé (`tests/lua/killcam_debit_test.lua`). Un essai
  à deux joueurs reste à faire : voir [`killcam.md`](killcam.md), « Débit d'envoi ».

## Remplacer la terrasse pendant une connexion

Lors des essais locaux, le remontage de la ressource a laissé l’ancienne
terrasse visible sur un client connecté. Pour un remplacement à chaud,
versionner ensemble le nom du drawable, sa texture, son archétype et les
références Lua. Après une modification du manifeste, lancer `refresh`, puis
`restart gf_admin` et `ensure gf_screen`. Contrôler le nom chargé dans le
journal client et vérifier le rendu en entrant de nouveau sur la terrasse.

## Arrêt d'une ressource avec des requêtes SQL en vol

Une coroutine lancée par `onResourceStop` peut disparaître dès sa première
attente. Sur FXServer de développement, après un arrêt de `gf_journal`
avec 401 événements en attente, la copie locale contenait les 401 lignes
et la table SQL n'en contenait encore aucune. La copie vérifiée doit donc
précéder les appels asynchrones. Le lecteur de reprise retrouve les clés
de transaction pour éviter les doublons ([ADR 0032](adr/0032-reprise-journal.md)).

Un paquet RCON envoyé ne garantit pas l'arrêt. Contrôler la réponse de chaque
commande de cycle et lire la copie avant le redémarrage. Pour tester une
perte de réponse SQL, vérifier les identifiants de lot et l'ordre des lignes,
en plus du total.

## Remplacer un fichier de ressource

Essai du 22 décembre 2026 dans une ressource jetable de FXServer sous
Docker. `SaveResourceFile` a retourné le nombre 1 pour un fichier de zéro
octet. `LoadResourceFile` a rendu une chaîne vide pour ce fichier et
`nil` pour un fichier absent. En Lua, zéro et la chaîne vide sont tous
deux des valeurs vraies.

Sur le même volume, deux fichiers JSON différents ont été écrits dans
un même dossier. L'appel `os.rename` entre leurs chemins `@ressource/…`
a signalé le code 13 alors que la destination contenait bien les données
du temporaire et que celui-ci avait disparu. Vérifier les octets obtenus
avant d'annoncer le résultat. Ce constat est local à l'artefact testé.
Pour distinguer l'absence d'un fichier d'une lecture impossible, utiliser
`io.readdir` sur le répertoire de la ressource et fermer le descripteur.
Voir le [bac à sable FiveM](https://docs.fivem.net/docs/developers/sandbox/)
et [la décision de stockage](adr/0030-ecriture-ressources.md).

## Une miniature noire peut être un PNG valide

Le 22 décembre 2026, deux séries du studio avec les mêmes 201 armes ont
produit deux puis trois images noires, sur des armes différentes. La
structure PNG et les contrôles d'intégrité étaient valides. Après
décodage, tous les pixels d'opacité au moins égale à 64 avaient leurs trois
composantes de couleur à zéro. Ce défaut a été observé aussi bien avec
les modèles d'origine qu'avec les modèles de distribution.

Avant l'encodage du canevas final, `gf_thumbs/html/capture.js` renvoie une
erreur pour ce cas et pour une image vide. Le client refait la prise dans
la limite des trois tentatives du studio. Le numéro de requête de chaque
image et celui de son fond empêchent une ancienne réponse de remplacer
la suivante. Une arme sombre avec des nuances reste admissible.

Un message « modèle introuvable » peut aussi suivre l'expiration du délai
de chargement. Vérifier les lignes `ResourceCacheDevice` du journal du client
avant de modifier le modèle. Pendant ces essais, le premier chargement de
la PMK14 a échoué sur deux téléchargements. La reprise isolée du même
modèle sur le même serveur a réussi.
