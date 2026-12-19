# Lobby SOL PVP — architecture et spécification

> Document de conception de la ressource `gf_lobby`. Il décrit l'écran, les
> parcours, le protocole NUI/Lua et les règles serveur. Il sert aussi de contrat
> pour les modules JavaScript et les scripts Lua.

## 1. Objectif

À la connexion, un joueur sans personnage crée son premier personnage, puis
arrive dans un **lobby statique** : il voit son personnage, figé sur une scène,
peut inviter des amis dans son escouade, choisir un mode de jeu et lancer la
partie. Le lobby remplace l'apparition directe dans la map GTA et les commandes
`/attack` / `/redzone` comme interface principale.

Le lobby n'est pas un monde ouvert :

- déplacement, tir, saut, véhicules et menu arme sont neutralisés ;
- la caméra est scriptée et fixe ;
- chaque escouade vit dans son propre routing bucket (les autres joueurs ne
  sont ni visibles ni à portée) ;
- l'interface est une page NUI plein écran, avec curseur.

## 2. Écran

```
┌────────────────────────────────────────────────────────────────────────────┐
│  SOL PVP             LOBBY   ARMES 🔒   PERSONNAGE 🔒      3 EN LIGNE  ●   │
│                                                                            │
│  ┌──────────────┐                                      ┌────────────────┐  │
│  │ PROFIL       │                                      │ ESCOUADE 1/4   │  │
│  │  [avatar]    │                                      │ ● Warden  CHEF │  │
│  │  Warden      │              scène 3D                │ ○ Inviter      │  │
│  │  Lobby       │         personnage + escouade        │ ○ Inviter      │  │
│  │  #12         │                                      │ ○ Inviter      │  │
│  └──────────────┘                                      └────────────────┘  │
│                                                                            │
│                Invite tes amis · choisis un mode · lance                   │
│  ┌──────────────────────────────────────────────────────────────────────┐  │
│  │ MODES DE JEU                            [ATTAQUE] [REDZONE] [·····]  │  │
│  │ ┌─────────┐ ┌─────────┐ ┌─────────┐ ┌─────────┐       ┌───────────┐  │  │
│  │ │ Attaque │ │ Redzone │ │ Gun Game│ │  TDM    │       │  JOUER    │  │  │
│  │ │ 0 joueur│ │ 0 joueur│ │ bientôt │ │ bientôt │       │  →        │  │  │
│  │ └─────────┘ └─────────┘ └─────────┘ └─────────┘       └───────────┘  │  │
│  └──────────────────────────────────────────────────────────────────────┘  │
└────────────────────────────────────────────────────────────────────────────┘
```

### Barre supérieure

La barre reste visible sur toutes les pages. **Accueil** et la touche **Échap**
ramènent au personnage, à l'escouade et aux modes de jeu. Les autres pages
occupent tout l'écran et disposent d'une zone de défilement indépendante.

- **Inventaire** regroupe les armes par coloris et permet de choisir les deux
  emplacements, de filtrer les voitures et de modifier le personnage.
- **Caisses** affiche les probabilités calculées à partir des poids du serveur.
  Les ouvertures simples et multiples présentent les gains et les éventuels
  remboursements sur un seul écran. Le résultat reste disponible jusqu'à
  **Continuer** ou une nouvelle ouverture, même après un changement de page.
- **Boutique** regroupe les packs avec un filtre par type.
- **Pass de combat** présente les pistes gratuite et premium par palier.
- **Leaderboard** classe les joueurs par victoires en attaque de zone.
  Les trois premiers occupent le podium et le rang personnel apparaît en haut.

Les icônes **Amis** et **Paramètres** restent accessibles à droite des soldes.
Sur l'accueil, la barre affiche aussi l'état du serveur et, selon la largeur
disponible, le badge de [version](architecture.md#version-du-build-affichée-par-le-lobby).

### Profil et gains de trèfles

La fiche est fermée par défaut. L’icône de profil, un pseudo de l’escouade,
une ligne du classement ou une carte du podium ouvrent la fiche à gauche.
La croix ou Échap la ferme en conservant la page active. Le profil présente
le pseudo, la photo disponible ou l’initiale, le K/D, les éliminations, les
morts, les parties, les victoires, la date d’inscription et les deux armes du
casier. Le classement présente aussi les victoires en attaque de zone.

Le multiplicateur et sa progression restent au-dessus des modes de jeu.
Aucune grille ni ligne de balayage ne recouvre la scène.

### Colonne droite — escouade

- titre + compteur `1/10` ;
- quatre lignes à la fois, puis défilement pour les autres membres. La scène montre les trois premiers et soi-même ou le quatrième membre.
- badge `CHEF`, badge `VOUS`, bouton d'exclusion (couronne, chef uniquement) ;
- pied de carte : bouton **Inviter** et **Quitter l'escouade** (si > 1).

### Zone basse — modes

- Attaque de zone et Redzone sont visibles. Les modes en préparation restent masqués.
- chaque carte affiche le nom du mode, le format, le nombre de joueurs et la disponibilité.
- le mode sélectionné est souligné par la couleur d'accent ;
- le chef choisit le mode ; les autres membres voient la sélection mais les
  cartes sont verrouillées avec l'indication « Le chef choisit le mode » ;
- bouton **JOUER** à droite : lance le mode. Pour **Attaque de zone**, le chef
  inscrit **son escouade** dans la file (tous les membres doivent être dans le
  lobby et avoir un personnage) ; le bouton devient **QUITTER LA FILE** pour le
  chef inscrit et **EN FILE** désactivé avec l'indice « Le chef gère la file »
  pour les autres membres. Le compteur « En file · N/20 joueurs » est visible
  par **tous** les joueurs du lobby ; pour un joueur non inscrit, l'indice est
  « File : N/20 joueurs ». L'inscription survit au lancement d'une partie :
  au retour au lobby, l'escouade est recomptée et peut relancer. Pour Redzone,
  il lance l'escouade, qui quitte la file en entrant. Le bouton
  est désactivé si le mode est indisponible ou pendant un lancement ;
- la carte Redzone affiche les places (« 100/100 joueurs ») et le badge
  **PLEINE** quand il n'y en a plus. C'est un affichage : le bouton reste
  cliquable, le serveur accepte ou refuse.

### Modales et notifications

- **Inviter** : panneau centré, recherche par nom, liste des joueurs présents
  dans le lobby (hors escouade), bouton `Inviter` par ligne, états vide/chargement ;
- **Invitation reçue** : carte sous la barre supérieure, nom de l'inviteur et du
  chef, boutons `Rejoindre` / `Refuser`, compte à rebours de 30 s ;
- **Toasts** : haut-droite, types info/succès/erreur, empilables, auto-effacés ;
- **Transition** : voile sombre + libellé du mode pendant le lancement ;
- **Création de personnage** : voir §7.

### Paramètres

L'icône **Paramètres** ouvre une page du lobby (`hub.js`). Elle
compte quatre rubriques. Le panneau n'envoie rien au serveur, et les réglages
restent sur le poste du joueur. Seule la killcam coupée est connue du serveur,
par `gf_killcam:preference` (voir l'[ADR 0020](adr/0020-preferences-affichage-sur-le-poste.md)).

- **SON** : volume de la musique du lobby, et bouton COUPER / REMETTRE. C'est le
  même réglage que la barre de volume de la marque du logo (`window.LobbyMusique`,
  défini dans `musique.js`), gardé dans le stockage local de la page. Le
  pourcentage affiché est la position du curseur, sur la même course
  progressive que la barre du logo, et non le volume audio. Le muet ne
  survit pas à un rechargement. Sans fichier musical (`html/audio/lobby.mp3`, hors
  Git), la rubrique affiche « Aucune musique n’est installée sur ce serveur » et
  n'a pas de curseur.
- **AFFICHAGE** : trois interrupteurs, le marqueur de touche, le fil des
  éliminations et la killcam. Ce sont les préférences `hitmarker`, `killfeed` et
  `killcam` de `gf_ui`, gardées sur le poste (voir
  [l'ADR 0020](adr/0020-preferences-affichage-sur-le-poste.md)). Couper le
  marqueur masque le marqueur de touche et les dégâts affichés au centre de
  l'écran ; couper le fil masque les éliminations. Le son de touche et la médaille
  restent. Couper la killcam retire la vidéo de ses propres morts (voir
  [`killcam.md`](killcam.md)).
- **COMMANDES** : liste en lecture seule des touches du serveur, Arme 1, Arme 2,
  Classement, Bandage, Kevlar et Menu pause. Bandage et Kevlar ne servent qu'en
  Attaque de zone. Chaque ligne affiche la touche réellement réglée : `hub.lua`
  la lit dans le jeu avec `GetControlInstructionalButton`, et `touches.lua` la
  nomme. Une touche que le module ne sait pas nommer s'affiche « PERSONNALISÉE » ;
  sans réponse du jeu, la touche par défaut. Pour changer une touche : Échap >
  Paramètres > Raccourcis clavier > FiveM.
- **VISEUR** : bouton qui ouvre l'éditeur de viseur de `gf_menu` (onglet
  CROSSHAIR) au-dessus du lobby. La fermeture rend la main au lobby (voir
  [`menu-pause.md`](menu-pause.md)). Le bouton est inactif si `gf_menu` n'est pas
  démarré (champ `viseur` de la réponse de `settingsGet`).

Il n'y a pas de réglage de sensibilité : un script FiveM ne peut pas modifier
celle de GTA.

## 3. Parcours

### 3.1 Première connexion

1. `gf_core` connecte le joueur, le place en mode `lobby` (bucket 0), déclenche
   `gf:modeJoined(src, 'lobby')`.
2. `gf_lobby` lit la ligne du joueur en base (§ 9, clé : identifiant
   `license:…`). Tant que la réponse n'est pas là, le joueur n'entre pas dans
   le lobby : le créateur ne s'ouvre donc jamais à tort.
3. Aucun personnage : le serveur envoie l'état avec `me.character = nil`.
4. Le client bascule la caméra en gros plan, applique un aperçu par défaut,
   ouvre la NUI sur l'écran de création.
5. Le joueur choisit nom et genre, puis compose son visage (deux parents,
   ressemblance, teint), sa coupe, sa tenue, ses accessoires et ses tatouages,
   avec une remise à zéro et un mode aléatoire. Chaque changement envoie
   `previewCharacter`.
6. `createCharacter` : validation serveur, écriture de sa ligne en base, envoi d'un état avec
   le personnage.
7. Le client applique le personnage, recadre la caméra sur l'escouade et affiche
   le lobby. Le joueur est chef de son escouade solo.

### 3.2 Connexion suivante

Le personnage existe : le lobby s'affiche directement, sans écran de création.

### 3.3 Invitation / escouade

1. Le joueur ouvre **Inviter**, la NUI demande `requestPlayers`.
2. Le serveur renvoie uniquement les joueurs du lobby hors de son escouade.
3. `invite` : le serveur crée une invitation de 30 s, prévient la cible et
   confirme à l'expéditeur (`inviteResult`).
4. La cible accepte (`respondInvite`) : le serveur l'ajoute si l'escouade a de
   la place, met à jour le routing bucket et renvoie l'état aux membres.
5. Chaque client replace son propre personnage dans la formation (2 à 4
   personnes), recadre la caméra en douceur et met à jour la NUI.

### 3.4 Lancement

1. Le chef choisit un mode (`selectMode`), diffusé à l'escouade.
2. **Attaque de zone** : `play {mode='attack'}` inscrit l'escouade du chef dans
   la file. Seul le chef peut inscrire son escouade ; les mêmes contrôles de mode
   et de cooldown s'appliquent. Si l'escouade est déjà inscrite, le serveur ne
   fait que notifier « Ton escouade est déjà dans la file (N/MIN joueurs). »
   sans la retirer. Sinon, tous les membres doivent être dans le lobby et avoir
   un personnage ; l'inscription est alors enregistrée avec la notification
   « Escouade inscrite dans la file : N/MIN joueurs. ». Le serveur envoie
   `queue = { mode = 'attack', size = N, min = 20, max = 30,
   joined = true|false, parties = <nombre d'escouades prêtes> }` : tout de suite
   à l'escouade, puis à tout le lobby (§6.4). `size` est le total des joueurs des escouades prêtes ; une escouade est
   prête si elle existe, a au moins un membre, n'est pas en cours de lancement
   et que tous ses membres sont éligibles (dans le lobby + personnage). La file
   est **par escouade**, persistante et visible par tous : il n'y a plus
   d'inscription automatique des joueurs du lobby ni de propriétaire.
   - Le chef retire son escouade avec
     `selectMode {mode='attack', cancel=true}` : ce callback transmet la table
     telle quelle au serveur, contrairement à `play` qui ne garde que `mode`.
     Messages : « Seul le chef peut retirer l'escouade de la file. », « Ton
     escouade n'est pas dans la file. » ou « Escouade retirée de la file. ».
     L'escouade voit le retrait tout de suite, la NUI n'est jamais fermée
     pendant l'attente.
   - L'inscription ne disparaît **que** par annulation du chef, lancement d'un
     autre mode (l'escouade quitte la file en entrant en Redzone ; refusée faute
     de place, elle y reste) ou disparition de
     l'escouade. Elle survit au lancement d'une partie : au retour au lobby,
     l'escouade est recomptée automatiquement et peut relancer.
   - Un thread serveur vérifie le seuil toutes les 500 ms. Le drapeau
     `launchPending` garantit un seul lancement à la fois. Si un match d'Attaque
     est déjà démarré et que `exports.gf_attack:CanJoin()` est faux, la file
     attend sa fin. Sinon, `ready` + `pick` retiennent des escouades **entières**
     dans l'ordre FIFO : `pick` saute une escouade qui dépasserait `max` et
     continue, sans jamais en couper une, et renvoie `nil` si le total est
     inférieur à `min` (20, configurable). Chaque escouade retenue est marquée
     `launching = true`, reçoit `gf_lobby:launching`, puis un `SetTimeout(700)`
     appelle `exports.gf_core:SetMode` pour chaque membre encore éligible, en
     sautant ceux déjà dans le mode. `launching = false` est remis sur toutes
     les escouades retenues, `launchPending = false`, et la file est diffusée.
     Un membre resté au lobby (lancement raté) reçoit l'état de son escouade.
     En cas d'échec partiel ou total, le chef concerné reçoit « Impossible de
     lancer la partie. » ou « Partie lancée pour X/Y joueurs. ». Le nombre de
     joueurs et d'escouades lancés est journalisé. `PlayersToStart = attackMin`
     et `MaxPlayers = attackMax` restent alignés.
     Au lancement de la file, `gf_lobby` transmet les escouades à `gf_attack`
     via l'export `RegisterSquads`. `gf_attack` place une escouade entière dans
     le même camp : l'équilibrage ne déplace que des escouades entières et
     accepte un écart d'effectif plutôt que de couper une escouade.
   - L'export `gf_lobby:ForceLaunchQueue(maxPlayers)` permet un lancement forcé
     sans seuil : il retient les escouades prêtes **entières** dans l'ordre FIFO,
     dans la limite des places, puis les lance par le même chemin que le thread
     (`launching`, `RegisterSquads`, `SetMode` après 700 ms) ; l'inscription à la
     file survit au lancement. Il renvoie le nombre de joueurs lancés, `0` si
     aucune escouade n'est prête ou si la limite est absente ou inférieure à 1,
     et `-1` si un lancement est déjà en cours ou si le mode attack est
     indisponible. `/startround` (admin, `gf_attack`) appelle d'abord
     l'export avec les places restantes : un admin inscrit avec son escouade
     part avec elle. Au coup d'envoi (`SetTimeout(2500)`, après l'arrivée des
     joueurs), l'admin entre seul s'il n'est pas déjà dans le mode, puis la
     manche démarre.
   - `/attack` ramène le joueur au lobby : l'inscription à la file se fait
     depuis la NUI.
   - **Vote de la carte** : tout joueur éligible dont l'escouade est inscrite
     dans la file peut voter pour la carte du prochain match. Cliquer sa carte
     enregistre le vote ; re-cliquer la même carte ou envoyer `id=false` retire
     le vote (toggle). Le décompte tient **un vote par joueur** et ne considère
     que les votes des joueurs présents dans la file : un vote d'un joueur
     sorti de la file n'est pas compté. En cas d'égalité, la carte gagnante est
     tirée au hasard ; s'il n'y a aucun vote, la rotation actuelle s'applique.
     Au lancement, `gf_lobby` transmet la carte retenue à `gf_attack` par
     l'export `SetNextMap`, puis remet tous les votes à zéro pour le match
     suivant.
3. **Redzone** : `minPlayers = 1`, lancement pour l'escouade via `play`.
   100 joueurs au plus (`gf_redzone`, `Config.MaxPlayers`,
   [ADR 0016](adr/0016-redzone-100-places.md)). Après les 700 ms de
   `launching`, `exports.gf_core:CheckModePlaces` dit si toute l'escouade tient :
   - oui : elle quitte la file Attaque et chaque membre entre ;
   - non : **personne n'entre**, l'escouade garde sa place dans la file Attaque,
     JOUER redevient utilisable et chaque membre lit « Redzone pleine
     (100/100). » ou « Redzone : pas assez de places pour ton escouade (97/100,
     il en faut 4). ».
4. Dans les deux cas, `party.launching = true` est posé côté serveur et diffusé.
   Un échec de `SetMode` restaure `launching = false` — y compris sur toutes les
   escouades retenues quand il s'agit d'Attaque —, rediffuse l'état et affiche
   un toast ; aucun `close` explicite n'est envoyé avant le spawn.
5. `gf_core` change le bucket, le spawn et ferme la NUI (`modeChanged`).
6. Le lobby CEF reste chargé mais masqué ; il réapparaîtra au retour.

### 3.5 Retour au lobby

`/lobby`, `/attack`, `/redzone`, fin de partie ou redémarrage de ressource :
`gf_core` resynchronise le joueur. `gf_lobby` réutilise l'escouade existante
(elle est conservée pendant le match, `partyId` inclus), réattribue le bucket,
renvoie l'état et rouvre la NUI. L'inscription à la file Attaque est
automatiquement recomptée : l'escouade est de nouveau prête et peut relancer
sans que le chef ait à s'inscrire à nouveau. Une escouade solo n'est recréée que
si le joueur n'appartenait à aucune escouade.

## 4. Architecture technique

Nouvelle ressource autonome :

```
server-data/resources/[sol]/gf_lobby/
├── fxmanifest.lua
├── config.lua                 # partagé client/serveur (scène, escouade, modes)
├── appearance.lua             # client : génération/applica. apparence déterministe
├── scene.lua                  # module pur : refaire ou non la scène (GFLobbyScene)
├── weather.lua                # météo et heure fixes, pluie masquée dans la scène (GFLobbyWeather)
├── client.lua                 # caméra, focus, placement, protocole NUI
├── maintien.lua               # personnage tenu sur la scène (page fermée, ped dégelé)
├── file_client.lua            # petit message de file, sans refaire la scène
├── queue.lua                  # module pur de la file par escouade (LobbyQueue)
├── diffusion.lua              # module pur : quand diffuser (LobbyDiffusion)
├── etat.lua                   # joueurs, escouades, état complet
├── character_store.lua        # module pur : règles des personnages en base
├── characters.lua             # serveur : relie ce module à oxmysql et aux joueurs
├── fichier.lua                # file, votes, diffusion du petit message
├── escouade.lua               # escouades et invitations
├── lancement.lua              # seuil et lancement
├── server.lua                 # événements NUI, autorité
├── hub.lua                    # onglets du haut : casier, classement, amis, paramètres
├── touches.lua                # module pur : liste des touches du panneau Paramètres
├── data/
│   ├── .gitkeep
│   └── characters.json        # ancien fichier : lu pour l'import, jamais écrit
└── html/
    ├── index.html
    ├── css/base.css
    ├── css/modes.css
    ├── css/squad.css
    ├── css/creator.css
    ├── css/customization.css
    ├── css/parametres.css     # styles du panneau Paramètres
    ├── js/nui.js              # transport fetch vers les callbacks Lua
    ├── js/file.js             # module pur : fusion du petit message de file
    ├── js/app.js              # état global, shell, toasts, routage
    ├── js/profile.js          # fiche publique et classe équipée
    ├── js/places.js           # places d'un mode (« 100/100 joueurs », carte pleine)
    ├── js/modes.js            # barre de modes + bouton Jouer
    ├── js/votes.js            # vote de la carte de la file (toggle, décompte NUI)
    ├── js/squad.js            # panneau escouade + invitations
    ├── js/creator.js          # éditeur de personnage (visage, tenue, tatouages)
    ├── js/customization.js    # navigation principale et retour à l'accueil
    ├── js/parametres.js       # panneau Paramètres : SON, AFFICHAGE, COMMANDES, VISEUR
    └── data/tattoos.json      # catalogue vanilla compact (généré par script)
```

`queue.lua`, `scene.lua`, `diffusion.lua` et `character_store.lua` sont des modules purs,
testés hors jeu par `tests/lua/lobby_queue_test.lua`, `tests/lua/lobby_scene_test.lua`,
`tests/lua/lobby_diffusion_test.lua` et `tests/lua/character_store_test.lua`.

Ordre de démarrage : `oxmysql`, `gf_db`, `gf_ui`, `gf_core`, `gf_lobby`,
`gf_maps`, `gf_attack`, `gf_redzone`. `gf_lobby` dépend de `oxmysql`, `gf_db`
et `gf_core` (manifeste + `server.cfg`). Pour les Paramètres, il appelle aussi
`gf_ui` (préférences) et `gf_menu` (ouverture du viseur), tous deux en option
(`GetResourceState`) : arrêtés, le panneau répond sans préférence et le bouton
du viseur est inactif.

La NUI est une page unique, sans dépendance externe ni police distante. Toutes
les données serveur sont insérées avec `textContent` ou `Lobby.el`, jamais par
`innerHTML`. Les SVG sont des constantes locales.

## 5. Protocole NUI

Transport : `fetch('https://gf_lobby/<callback>', {method:'POST', body: JSON})`.

### 5.1 UI → Lua (callbacks client)

| Callback | Charge utile | Effet |
|---|---|---|
| `ready` | — | page prête ; le client renvoie l'état en attente |
| `heartbeat` | — | chien de garde NUI (toutes les 2 s) |
| `requestState` | — | redemande l'état au serveur |
| `previewCharacter` | `{gender, seed, skin, appearance}` | aperçu local, sans sauvegarde ; `appearance` absent ou nil demande les défauts calculés |
| `createCharacter` | `{name, gender, seed, skin, appearance}` | création définitive |
| `editCharacter` | — | ouvre l'éditeur sur le personnage existant (onglet Personnage) |
| `saveAppearance` | `{skin, appearance}` | enregistre l'apparence (visage, tenue, tatouages), sans toucher au nom ni au genre |
| `cancelEdit` | — | quitte l'édition et revient au lobby |
| `previewAngle` | `{angle}` | fait pivoter le ped de -180° à 180° pour voir le profil ou le dos |
| `requestPlayers` | — | liste des joueurs invitables |
| `invite` | `{id}` | invitation |
| `respondInvite` | `{partyId, accept}` | accepter/refuser |
| `leaveParty` | — | quitter l'escouade |
| `kickMember` | `{id}` | exclure (chef) |
| `selectMode` | `{mode}` | choisir le mode (chef) |
| `selectMode` | `{mode, cancel=true}` | retirer l'escouade de la file Attaque (chef) |
| `play` | `{mode}` | inscrire l'escouade à la file Attaque (chef) / lancer Redzone |
| `voteMap` | `{id}` | voter pour la carte `id` ; `id=false` ou un clic sur la carte déjà votée retire le vote |
| `settingsGet` | — | renvoie `{ok, prefs, touches, viseur}` : préférences d'affichage (`gf_ui`), touches réglées dans le jeu, et `viseur` (vrai si `gf_menu` est démarré) |
| `settingsSet` | `{key, value}` | règle une préférence d'affichage : `key` vaut `hitmarker`, `killfeed` ou `killcam`, `value` un booléen. `gf_ui` revalide ; une valeur refusée ne change rien, et la réponse reste `{ok, prefs}` avec ce que le jeu a gardé |
| `settingsCrosshair` | — | ouvre l'onglet CROSSHAIR de `gf_menu` au-dessus du lobby ; répond `{ok, ouvert}` |

Tous les callbacks répondent `{ok:true}` (ou `{ok:false, error}`) pour clore le
`fetch`. Le serveur ne fait jamais confiance aux données du client.

### 5.2 Lua → UI (`SendNUIMessage`)

Enveloppe unique : `{type = "...", data = {...}}`.

#### `state`

```lua
{
  serverName = "SOL PVP",
  online = 3,
  modeCooldownMs = 1000,  -- délai minimal entre deux sélections/lancements
  limits = { partyMax = 10, nameMin = 3, nameMax = 20, skins = 5,
             maxTattoos = 24, maxTattoosPerZone = 4 },
  me = {
    id = 12,
    name = "Warden",              -- pseudo FiveM
    character = { name = "Vex", gender = "male", seed = 123456, skin = 2,
                  appearance = { head = {...}, hair = {...}, components = {...},
                                 props = {...}, overlays = {...},
                                 tattoos = { {collection=..., overlay=..., zone=...} } } } | nil,
    isLeader = true,
    inLobby = true,
  },
  party = {
    id = 4,
    leaderId = 12,
    leaderName = "Vex",
    maxSize = 10,
    size = 2,
    selectedMode = "attack",
    launching = false,
    members = {
      { id = 12, name = "Warden", displayName = "Vex", slot = 1,
        isLeader = true, isSelf = true, inLobby = true,
        character = { name = "Vex", gender = "male", seed = 123456, skin = 2 } },
      { id = 18, name = "Nova", displayName = "Nova", slot = 2,
        isLeader = false, isSelf = false, inLobby = true,
        character = { name = "Nova", gender = "female", seed = 999, skin = 1 } },
    },
  },
  queue = {              -- toujours présent quand attack est disponible,
    mode = "attack",     -- même si l'escouade n'est pas inscrite
    size = 22,           -- joueurs dans les escouades prêtes
    min = 20, max = 30,
    joined = true,       -- l'escouade du joueur est-elle dans la file ?
    parties = 3,         -- nombre d'escouades prêtes
    maps = {             -- cartes votables, avec leur décompte
      { id = "a", name = "Alpha", votes = 2 },
      { id = "b", name = "Bravo", votes = 1 },
    },
    myVote = "a",        -- id voté par le joueur, ou nil
  },
  modes = {
    { id = "attack", label = "Attaque de zone", short = "ATTAQUE",
      description = "2 équipes, dernière équipe en vie.", icon = "target",
      players = 0, minPlayers = 1, available = true, placeholder = false },
    { id = "redzone", label = "Redzone", short = "REDZONE",
      description = "Chacun pour soi dans la zone.", icon = "zone",
      players = 0, maxPlayers = 100, -- maxPlayers absent : pas de plafond
      minPlayers = 1, available = true, placeholder = false },
    { id = "gungame", label = "Gun Game", short = "GUN GAME",
      description = "Chaque élimination change d'arme.", icon = "weapon",
      players = 0, available = false, placeholder = true },
  },
}
```

`slot` est l'ordre dans la formation 3D, recalculé à chaque changement
d'escouade. L'escouade est conservée pendant un match : `leaveLobby` met
`inLobby = false`, met à jour la file et ferme la NUI, sans dissoudre l'escouade
ni effacer `player.partyId` ; `joinLobby` réutilise l'escouade existante. Seuls
`playerDropped`, `leaveParty` et `kickMember` retirent le joueur, et une escouade
vidée est retirée de la file. Tous les membres présents partagent le même lobby,
donc `slot` est toujours présent.

#### `queue`

Petit message de file. La page l'ajoute à l'état qu'elle a déjà (`js/file.js`)
et ne redessine que les compteurs, le bouton JOUER / QUITTER LA FILE et les
votes. Le personnage, l'escouade et la scène ne bougent pas.

```lua
{
  online = 128,                              -- joueurs connectés
  modes = { attack = 30, redzone = false },  -- joueurs par mode ; false : mode arrêté
  queue = { ... },                           -- même forme que state.queue ; false : pas de file
}
```

#### `creatorCatalog`

Envoyé à l'ouverture du créateur et après un changement de genre. La NUI ne
devine aucun maximum : elle reçoit les variations réellement installées sur le
serveur.

```lua
{
  components = { ["3"] = { count = 12, textures = {2, 1, 4, ...} }, ... },
  props = { ["0"] = { count = 8, textures = {...} }, ... },
  overlays = { ["1"] = 12, ... },   -- nombre de valeurs par overlay
  hairColors = 64, makeupColors = 64, features = 20,
}
```

#### `creator`

```lua
{ mode = "create" | "edit",
  character = { name, gender, seed, skin, appearance } }
```

#### `createResult` et `appearanceResult`

```lua
{ ok = true } | { ok = false, error = "message" }
```

`appearanceResult` est aussi renvoyé par le serveur après
`gf_lobby:updateAppearance` ; la NUI ferme l'éditeur et revient au lobby.

#### `invite`

```lua
{ partyId = 4, from = {id=18, name="Nova"},
  leader = {id=12, name="Vex"}, expiresIn = 30000 }
```

#### `inviteResult`

```lua
{ ok = true, message = "Invitation envoyée à Nova." }
```

#### `players`

```lua
{ players = { {id=18, name="Nova", partySize=1}, ... } }
```

#### `notice`

```lua
{ message = "L'escouade est complète.", level = "error" } -- info|success|error
```

#### `launching`

```lua
{ mode = "attack", label = "Attaque de zone" }
```

#### `close`

```lua
{}
```

### 5.3 Lua → serveur

| Événement | Données | Contrôles serveur |
|---|---|---|
| `gf_lobby:createCharacter` | nom, genre, seed, skin | lobby, pas déjà créé, nom, limites, cadence |
| `gf_lobby:requestPlayers` | — | lobby, cadence |
| `gf_lobby:invite` | id cible | lobby, membre, cible invitables, place, cadence |
| `gf_lobby:respondInvite` | partyId, accept | invitation existante et non expirée |
| `gf_lobby:leaveParty` | — | membre, lobby |
| `gf_lobby:kickMember` | id cible | chef, cible du groupe |
| `gf_lobby:selectMode` | mode, `cancel?` | chef ; si `cancel`, retire l'escouade du chef de la file |
| `gf_lobby:play` | mode | chef, mode disponible ; Attaque : inscrit l'escouade (lobby + personnage pour tous les membres) ; Redzone : tous les membres dans le lobby, une place pour chacun |
| `gf_lobby:voteMap` | id de carte (`false` pour retirer) | joueur en lobby dont l'escouade est inscrite dans la file ; id de carte connu ; anti-spam 500 ms |
| `gf_lobby:requestState` | — | réinscription si le joueur est en lobby |

### 5.4 Serveur → client

| Événement | Charge utile |
|---|---|
| `gf_lobby:state` | état complet (§5.2) : arrivée, demande, changement de SON escouade ou de SON personnage |
| `gf_lobby:queue` | petit message de file (§5.2, §6.4) : tout le lobby, regroupé |
| `gf_lobby:invite` | invitation (§5.2) |
| `gf_lobby:inviteResult` | résultat d'invitation |
| `gf_lobby:players` | liste des joueurs invitables |
| `gf_lobby:notice` | message + niveau |
| `gf_lobby:launching` | mode + libellé |
| `gf_lobby:close` | fermeture du lobby |

### 5.5 Hooks `gf_core` utilisés

- serveur : `gf:modeJoined`, `gf:modeLeft`, `playerDropped`,
  `exports.gf_core:SetMode`, `GetMode`, `CountPlayersInMode` (nombre de joueurs,
  puis nombre de places), `CheckModePlaces`, `Peut` ;
- client : `gf_core:modeChanged`, `gf_core:spawned`,
  `LocalPlayer.state.gf_mode`.

`gf_lobby` masque le HUD `gf_ui` pendant le lobby (`TriggerEvent('gf_ui:hud', nil)`)
et le restaure en sortant.

## 6. Escouade, buckets et synchronisation

### 6.1 Autorité serveur

Le serveur tient :

```lua
Players[src] = { character, partyId, inLobby, lastInvite, lastMode }
Parties[id]  = { id, leader, members = {src...}, selectedMode, launching }
Invites[src] = { partyId, from, expiresAt }
Queue        = LobbyQueue.new()   -- module queue.lua, file par escouade
Votes[src]   = id                 -- vote d'un joueur pour la carte du prochain match
```

Règles :

- toute action est validée à partir de `src`, jamais d'un identifiant de groupe
  fourni par le client ;
- 10 membres maximum ;
- seul le chef choisit le mode, exclut et lance ;
- n'importe quel membre peut inviter ;
- quitter le lobby pour un match conserve l'escouade (`player.partyId` inclus) ;
  déconnexion, `leaveParty` et `kickMember` retirent le joueur ; une escouade
  vidée quitte la file ;
- si le chef part, le premier membre restant devient chef ;
- une invitation expirée est purgée ; accepter une invitation remplace
  l'escouade solo éventuelle ;
- anti-spam : 2 s entre deux invitations, 1 s entre deux changements de mode ;
- la file Attaque est **par escouade** et persistante : le chef inscrit son
  escouade, le compteur est visible par tout le lobby, et l'inscription survit à
  un match. Le seuil est vérifié par un thread serveur toutes les 500 ms, avec
  un drapeau `launchPending` pour un seul lancement à la fois et
  `exports.gf_attack:CanJoin()` comme garde. `pick` retient des escouades entières
  dans l'ordre FIFO, sans jamais en couper une. Le vote de la carte est
  enregistré serveur dans `Votes[src] = id` ; les choix de cartes sont mis en
  cache 3 s côté serveur pour limiter les allers-retours avec `gf_maps`, et le
  décompte ne retient que les votes des joueurs encore inscrits dans la file.

### 6.2 Routing buckets

| Contexte | Bucket |
|---|---|
| Lobby (escouade `id`) | `1000 + id` |
| Custom d'une voiture (joueur `src`) | `1 000 000 + src` |
| Attaque de zone | 1 |
| Redzone | 2 |

Le bucket est appliqué par le serveur à l'entrée dans le lobby, à chaque
changement d'escouade et lors d'une réinscription. Le client ne le définit
jamais. Chaque escouade est donc isolée : la scène 3D ne montre que ses membres,
et les invitations sont le seul moyen de la rejoindre.

Le menu CUSTOM d'une voiture (`gf_inventory`) sort le joueur du monde de son
escouade. À la fermeture, `exports.gf_lobby:RestoreLobbyWorld(src)` l'y remet,
d'après son escouade du moment ; l'export rend `false` et ne change rien si le
joueur n'est pas au lobby.

### 6.3 Placement et apparence

- Chaque client place **son** personnage à partir de `party.members[].slot`.
  Les autres joueurs ne sont jamais téléportés par un client tiers.
- Formation : ligne centrée, espacement `Config.Stage.spacing`, le chef en
  premier.
- À la réception d'un état, le client décide d'abord s'il faut refaire la mise
  en place de son personnage (`GFLobbyScene.placeReason`, `scene.lua`). **Rien
  n'est refait** (ni le personnage, ni la caméra, ni le fond) quand tout ce qui
  suit est vrai :
  - même personnage (ped), même escouade, même place, même nombre de membres et
    même apparence que la dernière mise en place ;
  - le ped est visible, gelé, au bon modèle, à sa place (à 5 cm près) et bien
    tourné (à 0,5° près), et la caméra du lobby existe.

  Sinon, ou si autre chose a placé le ped depuis (créateur de personnage, spawn
  de `gf_core`), ou au retour d'un match, il refait tout :
  1. vérifie le modèle du ped local (`mp_m_freemode_01` / `mp_f_freemode_01`) ;
  2. applique l'apparence de son personnage si elle a changé ;
  3. se téléporte sur son emplacement, fait `SetEntityHeading` et gèle le ped ;
  4. recale la caméra du lobby et relance le fond de scène.

  Replacer le ped coupe son animation : un changement de file, de vote ou de
  nombre de joueurs en ligne ne doit donc pas y toucher.
- À chaque état, dans tous les cas, il relance le fondu d'entrée (filet contre
  l'écran noir, sans effet si l'écran est déjà clair) et :
  1. applique l'apparence stockée aux peds des autres membres (même seed et même
     apparence enregistrée = même rendu sur tous les clients), seulement si
     l'apparence a changé ou si le ped ou son modèle est nouveau
     (`GFLobbyScene.remoteChanged`). Le ped d'un membre vient de son identifiant
     serveur (`GetPlayerFromServerId`), sans parcourir les personnages du jeu. Un
     essai toutes les 3 s rattrape les peds arrivés après l'état.
- Le client réapplique le placement après `gf_core:spawned` (le spawn de
  `gf_core` peut se terminer après l'arrivée de l'état). `gf_core` termine son
  spawn en dégelant le ped puis émet `gf_core:spawned` par `TriggerEvent`, dans
  la même frame : le client replace et regèle le ped dès la réception, puis
  réapplique l'état complet 200 ms plus tard. Sans ce regel immédiat, le ped
  tombait pendant ces 200 ms, la scène n'ayant pas de sol (0,2 m mesuré, avec
  l'animation de chute).
- **Seul le gel porte le personnage** : tout ce qui le dégèle au lobby le fait
  tomber. Deux protections, dans `maintien.lua` (`tenir`) :
  1. quand la dernière page ouverte par-dessus le lobby se ferme
     (`gf_ui:layersChanged` à 0 : éditeur de maps, panneau admin, custom de
     voiture, casier), la scène est vérifiée dans la même frame, sans attendre le
     prochain état ;
  2. un filet par frame replace un personnage dégelé par autre chose (action
     d'administration, autre ressource), en gardant la rotation choisie dans
     l'éditeur de personnage. Il ne touche jamais un ped gelé : une page ouverte
     peut l'avoir emprunté (custom de voiture sur le toit de la Maze Bank, vue
     d'un admin).

  Une ressource qui gèle le ped pour sa page ne le dégèle donc pas en se fermant
  si le joueur est au lobby (`gf_maps/client.lua`, `releasePlayer`).

### 6.4 Qui reçoit quoi, et quand

Avant, chaque changement renvoyait l'état complet à tout le lobby : un lancement
de 30 joueurs avec 300 personnes au lobby fabriquait 8 805 états et bloquait le
serveur plusieurs secondes. Depuis, il y a deux messages.

- **État complet** (`gf_lobby:state`) : seulement au joueur concerné et à son
  escouade (arrivée, départ d'un membre, choix du mode, personnage, photo).
  `broadcastParty` attend le tick suivant : plusieurs changements dans la même
  escouade font un seul envoi par membre. `sendState` part tout de suite.
- **Petit message** (`gf_lobby:queue`) : à tout le lobby, au plus une fois par
  `Config.QueueBroadcastMs` (500 ms). Le premier changement après un calme part
  au tick suivant. Le contenu est lu au moment de l'envoi : le dernier état
  arrive toujours.
- Le calcul commun (file, votes, joueurs par mode, nombre en ligne) est fait une
  fois, puis réutilisé. Seuls `joined` et `myVote` changent d'un joueur à
  l'autre : il y a au plus deux messages différents, plus un par carte votée.
- Rejoindre ou quitter la file et voter : le joueur (et son escouade pour la
  file) reçoit le petit message tout de suite, sans attendre la diffusion.
- Le client qui reçoit un petit message sans avoir d'état redemande l'état
  complet (au plus 8 essais, toutes les 2 s).

Règle pour la suite : une nouvelle donnée visible par tout le lobby va dans le
petit message, jamais dans un état complet envoyé à tous.

## 7. Création et édition de personnage

L'éditeur remplace le formulaire minimal. Il s'ouvre à la première connexion
(`#creator-root`, mode `create`) et depuis l'onglet **Personnage** du lobby
(mode `edit`) :

- **Visage** : genre (`male` / `female`), puis héritage façon GTA Online —
  46 visages de base, choisis dans deux listes déroulantes (Parent A et Parent
  B) où chaque visage porte un prénom, avec ressemblance, teint de peau, couleur
  des yeux et 20 traits du visage. Chaque parent porte aussi une
  teinte de peau (indice modulo 5) : le choix des parents change donc à la fois
  les traits et la carnation, et les curseurs règlent le mélange ;
- **Détails** : barbe, sourcils, âge, maquillage et rouge à lèvres, avec
  opacité et couleur quand la couche le permet. Les autres couches
  (imperfections, teint, taches de rousseur…) sont retirées et remises à
  « Aucun » ;
- **Cheveux** : coupe, texture, couleur et reflets, bornés par le catalogue du
  serveur ;
- **Tenue** : composants 3, 4, 6, 8 et 11 (torse, jambes, chaussures,
  sous-vêtement, haut), plus masque, sac, gilet, décalques et accessoires
  (composants 1, 5, 7, 9, 10) ;
- **Accessoires** : chapeau, lunettes, boucles d'oreilles, montre et bracelet
  (props 0, 1, 2, 6, 7) ;
- **Tatouages** : catalogue vanilla filtré par genre et par zone (tête, torse,
  bras gauche/droit, jambes gauche/droite), 24 au total et 4 par zone.

Il n'y a plus de nom à saisir : le personnage prend le pseudo FiveM du joueur
(`Etat.nomPersonnage`), et le lobby affiche partout le pseudo Steam ou Discord
quand il est connu (`displayNameOf`). Les compteurs − / + bouclent (de la
première valeur on passe à la dernière, et inversement) et un clic sur le
nombre permet de le saisir au clavier (`html/js/nombres.js`).

Toutes les valeurs sont bornées deux fois : par le schéma partagé côté serveur,
puis par les variations réellement présentes sur le ped côté client. La NUI
reçoit les comptes de drawables/textures et ne propose donc rien d'invisible.

### 7.1 Schéma et format

`appearance_schema.lua` est chargé en `shared_script` (client et serveur) :

```lua
GFLobbyAppearanceSchema.normalize(raw, gender, seed, skin) -> appearance
GFLobbyAppearanceSchema.compute(seed, female, skin) -> appearance  -- défauts v1
GFLobbyAppearanceSchema.build(character) -> appearance | nil
GFLobbyAppearanceSchema.key(appearance) -> string  -- empreinte de cache
```

Une apparence contient `head`, `features`, `hair`, `eyeColor`, `overlays`,
`components`, `props` et `tattoos` (voir §9). Les clés numériques sont acceptées
en nombre ou en chaîne (`"3"`), car `json.decode` et la NUI renvoient des
chaînes.

Un personnage v1 sans `appearance` garde son rendu : le schéma régénère les
valeurs depuis `(seed, gender, skin)` et la forme complète est réécrite à la
sauvegarde suivante. Le nom et la seed ne changent jamais en édition ; le genre,
lui, peut changer ([ADR 0007](adr/0007-genre-modifiable.md)) : le visage et la
tenue repartent alors des valeurs par défaut du nouveau corps.

### 7.2 Application

`appearance.lua` expose :

```lua
GFLobbyAppearance.apply(ped, character) -> boolean
```

L'application :

- attend que le modèle freemode soit chargé (le client s'en charge) ;
- nettoie les décorations, les props et les dégâts de sang ;
- applique la tête (`SetPedHeadBlendData`), les 20 traits
  (`SetPedFaceFeature`), les cheveux et leurs couleurs, les overlays
  (`SetPedHeadOverlay` / `SetPedHeadOverlayColor`) ;
- applique les composants et les props dans les bornes réelles
  (`GetNumberOfPedDrawableVariations`, `GetNumberOfPedTextureVariations`,
  `GetNumberOfPedProp*`) ;
- pose les tatouages avec `AddPedDecorationFromHashes` après les vêtements.

Les données restent cosmétiques : le serveur valide les types, les bornes et les
limites ; il ne peut pas valider un drawable (pas de ped côté serveur). Un index
invalide est ignoré côté client.

### 7.3 Assets add-on

Le dossier `assets/` fourni avec les métadonnées `bpw_assets` ne contient **pas**
de dossier `stream/` : les vêtements, peds et body paints custom n'ont ni modèle
ni texture, donc ils ne peuvent pas être affichés en jeu. L'éditeur utilise donc
les variations vanilla/DLC déjà installées sur le serveur. Pour ajouter une
collection streamée plus tard :

1. déposer les `.ytd` / `.ydd` / `.ydr` dans un dossier `stream/` de la ressource ;
2. déclarer la collection de tatouages avec un fichier `PED_OVERLAY_FILE` ;
3. ajouter ses entrées au format de `html/data/tattoos.json` (ou régénérer avec
   `scripts/generer_tattoos.py`) ;
4. redémarrer la ressource et vérifier que les comptes de variations augmentent.

## 8. Caméra et scène

Une seule scène, `Config.Stage`, pour le lobby et pour l'écran de création. Elle
est dans le vide, à 1000 m d'altitude : rien de la map n'est entre la caméra et
l'image de fond. Chaque escouade a son routing bucket : ses membres ne voient
pas les autres joueurs placés sur la même scène.

```lua
Config.Stage = {
  x = 0.0, y = 0.0, z = 1000.0, heading = 0.0,
  spacing = 1.45,
  camera = {
    baseDistance = 4.4, distancePerMember = 0.95, height = 1.52, fov = 42.0,
    creatorDistance = 4.2, creatorOffset = 0.0, creatorFov = 40.0,
    creatorHeight = 1.45, creatorLookOffset = 0.0,
  },
}
```

- Repère : `forward` et `right` dérivés du heading ; les personnages font face
  à la caméra. `origin = (x, y, z)`.
- Aucun sol ne porte le ped : seul `FreezeEntityPosition` le maintient. Le lobby
  ne le dégèle donc jamais, ni en sortie (`leaveLobbyUi`), ni à la suspension de
  l'interface (`suspendUi`), ni à l'arrêt de la ressource. Chaque mode place le
  joueur par `gf_core:Spawn`, qui fixe lui-même le gel à la fin du spawn.
- Hauteurs : `SetEntityCoordsNoOffset` pose la racine du ped (au bassin) à `z`.
  Les hauteurs de caméra se comptent depuis les pieds : `origin.z = z - 1.03`.
  1,03 m a été mesuré en jeu (`GetEntityHeightAboveGround`, ped
  `mp_m_freemode_01` debout sur le tarmac de l'aéroport). Le bas de
  `GetModelDimensions` (-1,30 m) descend 0,27 m sous les semelles : s'en servir
  remonte le ped dans le cadre.
- `slot i` sur `n` : décalage latéral
  `(i - (n + 1) / 2) * spacing`.
- Caméra groupe :
  `origin + forward * (baseDistance + (n - 1) * distancePerMember) + (0, 0, height)`,
  regard vers `origin + (0, 0, hauteur de regard)`.
- Caméra création :
  `origin + forward * creatorDistance + right * creatorOffset + (0, 0, creatorHeight)`,
  regard vers `origin - right * creatorLookOffset + (0, 0, hauteur de regard)`,
  FOV `creatorFov`.
- Hauteur de regard : elle n'est pas réglable. `GFLobbyBackdrop.lookHeight`
  la calcule pour que les pieds tombent à l'écran sur la ligne de sol de l'image
  de fond (rangée 1116 sur 1440, `BACKDROP_FLOOR_V`), quel que soit le nombre de
  membres. Avec la marge de 10 % du fond, cette ligne est à 80,25 % de la hauteur
  de l'écran (`GFLobbyBackdrop.floorScreenY`). Décaler seulement la caméra ne déplace pas le ped à
  l'écran : il reste au centre tant que le regard le vise.
- Page de création : le badge « APERÇU 3D », les boutons d'angle et leur aide
  sont centrés sur le milieu de l'écran, sous le ped (`.creator-layout-editor`
  de `creator.css` : deux colonnes de même largeur autour de la scène). Mesuré à
  0 px d'écart de 1732 à 3440 px de large. En dessous, le panneau occupe le
  milieu de l'écran et pousse ce bloc à droite (chantier C40). Un
  `creatorLookOffset` non nul déplacerait le ped sans déplacer ce bloc.

### Profil Cfx.re

À l'arrivée d'un joueur, `cfx_serveur.lua` lit son identifiant `fivem:` (son
compte Cfx.re, qui est aussi son compte du forum) et demande sa carte publique
au forum : `https://forum.cfx.re/user-cards.json?user_ids=…`, une requête pour
les arrivées des 1,5 s suivantes, cache de 6 h, nouvel essai 5 min après un
échec. `cfx.lua` (module pur, `tests/lua/lobby_cfx_test.lua`) n'en garde que
des valeurs vérifiées : photo (`avatar_template` du forum, taille 120), pseudo,
date d'inscription et titre.

- Discord passe **en premier** quand la convar secrète `gf_discord_bot_token`
  contient un jeton de bot et que le joueur a lié Discord (`discord:`, API
  `users/{id}`) : Discord est requis pour jouer
  ([ADR 0008](adr/0008-bot-discord.md), `gf_discord`). Sans photo Discord, la
  carte du forum Cfx.re est demandée, puis le profil Steam public (`steam:`,
  `steamcommunity.com/profiles/…/?xml=1`, sans clé). Le choix de la première
  source est `Cfx.premiereSource` (`tests/lua/discord_acces_test.lua`). Le
  profil affiche la source : « Discord », « Cfx.re » ou « Steam ».
- La photo remplace l'initiale dans le profil du lobby, l'escouade, la liste
  d'invitation (`html/js/avatar.js`) et la carte de profil du menu Échap
  (`gf_lobby:GetCfxProfile`, lu par `gf_menu`). La fiche affiche le pseudo et les statistiques publiques.
- Seules les photos du forum Cfx.re, de Steam (`avatars.*steamstatic.com`) et
  de Discord (`cdn.discordapp.com`) sont affichées ; une photo qui ne charge
  pas, ou aucun profil trouvé, laissent l'initiale.

### Fond de scène

Une image CSS ne convient pas : la NUI est dessinée par-dessus le rendu du jeu
et cacherait le personnage. Le fond est donc dessiné dans le monde 3D, derrière
le ped :

- `img/backdrop.jpg` (2560 × 1440, vue de Vinewood depuis un toit, déclarée dans `files`) est chargée une fois
  en texture runtime : `CreateRuntimeTxd('gf_lobby_backdrop')`, puis
  `CreateRuntimeTextureFromImage(txd, 'image', 'img/backdrop.jpg')`. Le premier
  argument est le handle renvoyé par `CreateRuntimeTxd` ; lui passer le nom du
  dictionnaire provoque l'erreur `invalid handle`. Un test du dépôt
  (`test_textures_runtime_recoivent_un_handle_de_txd`) refuse une chaîne à cette
  place.
- Chaque frame tant que la scène est présentée, `DRAW_TEXTURED_POLY` dessine
  deux triangles formant un plan perpendiculaire à l'axe de la caméra, 1 m
  derrière l'origine (`BACKDROP_DEPTH`, mesuré le long de l'axe), qui couvre le
  champ de la caméra agrandi de 10 % (`BACKDROP_MARGIN`). Vu de la caméra,
  l'image se comporte comme un fond d'écran fixe, le ped devant. La géométrie
  est dans `backdrop.lua`, module pur testé par `tests/lua/lobby_backdrop.lua`.
- La native ne dessine que la face vers laquelle pointe `(b - a) × (c - a)` :
  l'ordre (haut-gauche, bas-droite, haut-droite) puis (haut-gauche, bas-gauche,
  bas-droite) tourne les deux triangles vers la caméra.
- Le fond s'arrête quand la scène est quittée (`leaveLobbyUi`, `suspendUi`).
- **Météo, heure et pluie** : la scène est à ciel ouvert, 1000 m au-dessus de
  la carte, devant un fond qui ne change jamais. Sans rien faire, la pluie
  tombe entre la caméra et les personnages, un orage ou la nuit les
  assombrissent et les éclairs les font clignoter. Tant que la scène est
  présentée (lobby et création, même si l'image de fond manque), `weather.lua`
  force pour ce client la météo et l'heure de `Config.Stage.light`
  (`SetOverrideWeather`, `NetworkOverrideClockTime`) et coupe la pluie
  (`SetRainLevel(0.0)`). Quand la scène est quittée ou que `gf_lobby`
  s'arrête, tout est rendu (`ClearOverrideWeather`,
  `NetworkClearClockTimeOverride`, `SetRainLevel(-1.0)`) : la météo et
  l'horloge du jeu n'ont jamais changé, le match qui suit les retrouve. Un
  plafond dessiné par script n'arrêterait pas la pluie.
- `gf_thumbs` efface météo et heure forcées à la fin de ses photos, alors que
  l'admin est encore au lobby : une fois par seconde, `weather.lua` les repose
  si plus rien ne force l'horloge. Tant que `gf_thumbs` tient la sienne, il
  n'y touche pas.
- Interpolation : chaque frame, position/regard/FOV glissent vers la cible
  (`SetCamCoord`, `PointCamAtCoord`, `SetCamFov`), pour éviter les coupures lors
  d'une arrivée dans l'escouade.
- Entrée : `RenderScriptCams(true)`, `SetNuiFocus(true, true)`, `DisplayHud(false)`,
  `DisplayRadar(false)`, gel et invincibilité du ped.
- Sortie : rendu caméra désactivé, caméra détruite, focus NUI relâché, HUD et
  radar restaurés ; le ped reste gelé (voir plus haut). Nettoyage aussi sur
  `onResourceStop`.

### Chien de garde

Si la NUI ne répond pas (page absente, erreur JS), le client ne doit pas laisser
le joueur prisonnier :

- pas de `ready` sous 15 s, ou plus de `heartbeat` depuis 15 s → le client
  relâche le focus, détruit la caméra, rend le contrôle et affiche une
  notification `gf_ui` (et non plus un message dans le chat) : « Interface lobby
  suspendue (raison). Ouvre la console (F8) et tape `lobbyui` pour la rouvrir. » ;
- commande `lobbyui` dans la console (F8), sans barre oblique : réouvre
  l'interface si le joueur est encore en mode lobby ;
- les commandes `attack`, `redzone` et `lobby` de `gf_core` restent un secours,
  à taper dans la console (F8) sans barre oblique.

## 9. Persistance

Un personnage = une ligne de la table `gf_characters` (migration `0013`,
[ADR 0017](adr/0017-personnages-en-base.md)) :

| Colonne | Contenu |
|---|---|
| `identifier` | clé : premier identifiant `license:`, sinon `fivem:`, `discord:`, `steam:`, en minuscules, 64 caractères au plus |
| `character_data` | le personnage en JSON (16 384 octets au plus), ou `NULL` après `/resetchar` |
| `revision` | 0 = venu de l'ancien fichier, 1 et plus = écrit en jeu ; une ligne n'est jamais remplacée par une révision plus petite ou égale |

Règles (`character_store.lua`) :

- la ligne est lue quand le joueur arrive ; ni état ni personnage ne sont
  envoyés à sa NUI avant la réponse (sinon le créateur s'ouvrirait à tort) ;
- rien n'est écrit pour un joueur dont la ligne n'a pas été lue ;
- création, retouche et `/resetchar` n'écrivent que sa ligne, sans bloquer le
  serveur. **Le personnage n'apparaît et la réponse n'arrive qu'après la
  confirmation de la base.** Une seule écriture à la fois par joueur : une
  demande arrivant pendant une autre reçoit « Patiente » ;
- sans réponse en 5 s ou en erreur, la demande est annoncée « non enregistrée »
  et n'est pas rejouée. La base peut tout de même l'avoir reçue : une version plus
  ancienne n'écrase jamais une plus récente ;
- joueur sans identifiant stable : personnage de session, jamais enregistré.

**Base en panne** (pas de réponse en 5 s, erreur, ou `gf_db` pas prêt) :

- le joueur entre avec un personnage **provisoire** (`Config.Character.temporary`)
  et un message ; création et retouche sont refusées ;
- rien n'est enregistré, donc rien n'est écrasé ;
- la lecture est retentée toutes les 5 s : le vrai personnage revient seul.
- `/resetchar` sur un joueur dont la ligne n'a pas encore été lue est refusé
  (message à l'admin) : il ne peut pas effacer une ligne qu'il ne voit pas.

**Ligne illisible** : personnage provisoire, une ligne de journal, la donnée
n'est pas touchée. Un admin peut faire `/resetchar [id]` : c'est la seule façon de
la remplacer.

**Import de l'ancien fichier** (`data/characters.json`) :

- fait une fois, au premier démarrage : le fichier est lu, écrit en base par
  lots de 100, et chaque lot est relu pour vérification ;
- une coupure au milieu fait tout reprendre ; une ligne écrite en jeu n'est
  jamais touchée ;
- pendant l'import, un joueur pas encore importé est lu dans le fichier ;
- une fois fini, `gf_character_imports` le note et le fichier n'est plus lu.
  Journal : « import des personnages terminé : … » ;
- le fichier n'est jamais modifié ni supprimé : c'est le secours ;
- fichier absent : rien à faire, rien n'est noté.
- fichier **illisible** (JSON cassé, par exemple tronqué) : erreur au journal,
  rien n'est noté, et les joueurs **sans ligne** entrent avec un personnage
  provisoire sans pouvoir créer le leur (un personnage se trouve peut-être dans
  le fichier). Les joueurs qui ont une ligne en base jouent normalement. Réparer
  ou restaurer le fichier, puis redémarrer `gf_lobby`.
- fichier lisible sans aucun personnage valable : rien n'est noté, aucun
  joueur n'est bloqué (ces entrées étaient déjà inutilisables).

Le JSON d'un personnage, ici dans l'ancien fichier :

```json
{
  "version": 1,
  "characters": {
    "license:xxxx": {
      "name": "Vex", "gender": "male", "seed": 123456,
      "skin": 2, "createdAt": 1760000000,
      "appearance": {
        "head": { "shapeFirst": 3, "shapeSecond": 7, "shapeMix": 0.4,
                  "skinFirst": 0, "skinSecond": 1, "skinMix": 0, "thirdMix": 0 },
        "features": { "1": 0.12, "2": -0.4 },
        "hair": { "drawable": 2, "texture": 0, "color": 4, "highlight": 0 },
        "eyeColor": 1,
        "overlays": { "2": { "index": 5, "color": 4, "highlight": 0,
                              "opacity": 1, "colorType": 1 } },
        "components": { "3": { "drawable": 4, "texture": 0 },
                        "11": { "drawable": 7, "texture": 1 } },
        "props": { "0": { "drawable": -1, "texture": 0 } },
        "tattoos": [
          { "collection": "mpbusiness_overlays",
            "overlay": "MP_Buis_M_Neck_000", "zone": "ZONE_HEAD" }
        ]
      }
    }
  }
}
```

`appearance` est facultatif : un personnage v1 sans ce champ est régénéré depuis
`(seed, gender, skin)` au chargement. Les clés des tables indexées peuvent être
des nombres ou des chaînes ; le schéma accepte les deux. `thirdMix` est toujours
zéro et conservé pour la forme GTA.

- `data/characters.json` est ignoré par Git ;
- commande admin `/resetchar [id]` pour retester la création d'un joueur.

## 10. Contrat JavaScript

`js/nui.js` expose `window.NUI.post(name, data)` : POST JSON vers le callback
FiveM, retourne une promesse, ne lève jamais.

`js/app.js` expose `window.Lobby` **avant** le chargement des modules :

```js
Lobby.state                 // dernier état (ou null)
Lobby.send(name, data)      // -> NUI.post, promesse
Lobby.on(type, handler)     // écoute un message Lua ; plusieurs handlers possibles
Lobby.el(tag, className, text) // élément DOM, textContent
Lobby.icon(name, className) // SVG constant, noms: target, zone, weapon, team,
                            // lock, users, crown, plus, check, play, close,
                            // search, repeat, arrow, male, female, shield,
                            // spark, alert, logout
Lobby.toast(message, level) // level: info|success|error
Lobby.showTransition(title, subtitle)
Lobby.hideTransition()
Lobby.setScreen('creator'|'lobby') // force l'écran et bloque le routage automatique
Lobby.releaseScreen()       // rend le routage à l'état serveur
```

- `state` est mis à jour **avant** la diffusion du message `state` aux modules.
  Le message `queue` complète ce même `state`, puis prévient les modules inscrits
  avec `Lobby.on('queue', ...)` (`modes.js`, `votes.js`).
- `setScreen` pose un `screenOverride` : les états suivants ne changent plus
  l'écran tant que `releaseScreen` n'a pas rendu la main au routage automatique
  (`creator` si `me.character` est nul, `lobby` sinon).
- `app.js` applique `body.screen-creator` ou `body.screen-lobby`, affiche/masque
  `#lobby-chrome` et `#creator-root`, remplit le profil et l'état serveur.
- Chaque module s'enregistre avec `Lobby.on(...)` et ne touche qu'à ses
  conteneurs : `#modes-bar`, `#squad-panel` + `#invite-root`, `#creator-root` +
  `#main-nav`.
- `app.js` envoie `ready` une seule fois après `DOMContentLoaded`, puis un
  `heartbeat` toutes les 2 s. En cas de `close`, il vide l'état, masque l'app et
  arrête les battements.
- `#boot` couvre le chargement initial ; un bouton `Réessayer` envoie
  `requestState` après 8 s sans état.
- `#transition-overlay` est contrôlé par `showTransition` / `hideTransition` ;
  un délai de sécurité le referme après 10 s.

Aucune donnée serveur ne passe par `innerHTML`. Les gestionnaires d'événements
sont ajoutés par `addEventListener`, pas par attribut HTML.

## 11. Contrat Lua client

- `GFLobbyAppearanceSchema` (shared) : `normalize`, `compute`, `build`, `key` ;
  le serveur et le client valident avec le même fichier.
- `GFLobbyAppearance.apply(ped, character)` : voir §7.2 ; applique aussi les
  tatouages.
- `normalizeCharacter` côté client enrichit `{gender, seed, skin, appearance}` ;
  l'empreinte `appearanceKey` inclut toute l'apparence pour que les autres
  clients réappliquent un changement de tenue.
- Le client ne fait jamais confiance à `state.character` pour autre chose que
  l'affichage ; le serveur reste l'autorité.
- Tous les callbacks NUI sont protégés : validation de type, `pcall`, réponse
  systématique, journalisation des erreurs.
- `gf_core:modeChanged` non-lobby → fermeture. `gf_lobby:close` → fermeture.
- `gf_lobby:state` → présentation + mise à jour NUI. Si `character` est nil, la
  NUI affiche la création ; sinon le lobby.
- `gf_lobby:queue` (`file_client.lua`) → complète l'état gardé et l'envoie à la
  page. Jamais de ped, d'apparence ni de caméra.
- `onResourceStop` → nettoyage complet.
- Les callbacks `settingsGet`, `settingsSet` et `settingsCrosshair` n'envoient
  rien au serveur : leurs données viennent de `gf_ui` (préférences), de
  `hub.lua` (touches lues dans le jeu) et `touches.lua` (leur nom), et de
  `gf_menu` (présence, viseur). Seul le changement de la killcam atteint le
  serveur, par `gf_killcam` (`gf_killcam:preference`).
- `/lobbyui` → réouverture manuelle (secours).

## 12. Tests et exploitation

Statique (CI) :

- `luac -p` sur `config.lua`, `appearance_schema.lua`, `appearance.lua`,
  `scene.lua`, `client.lua`, `maintien.lua`, `file_client.lua`, `queue.lua`, `diffusion.lua`, `server.lua` ;
- `tests/lua/lobby_scene_test.lua` : décisions de `scene.lua`, puis vrais scripts
  client dans un faux FiveM (état sans changement, place, escouade, nouveau ped,
  spawn de `gf_core`, retour de match, redémarrage, créateur, ped invisible,
  apparence des autres membres, personnage dégelé par une page qui se ferme ou
  par une autre ressource, pluie masquée et lumière fixe puis rendues) ;
- `tests/lua/maps_editeur_ped_test.lua` : fermer l'éditeur de maps laisse le
  personnage du lobby gelé et visible ;
- `tests/lua/lobby_queue_test.lua` : module pur `queue.lua` testé hors jeu
  (new/join/leave/has/ready/count/pick, ordre FIFO, escouades jamais coupées) ;
  `LobbyQueue.tally` est testé pour le décompte des votes (un vote par joueur,
  votes comptés seulement pour les joueurs de la file, égalité départagée au
  hasard, aucun vote → rotation actuelle) ;
- `tests/lua/lobby_diffusion_test.lua` : nombre d'états et de petits messages au
  lancement, en fin de match et lors d'une déconnexion massive, regroupement,
  réponses immédiates, escouades ;
- `tests/lua/lobby_file_client_test.lua` et `tests/js/lobby_file.test.js` : le
  petit message met à jour le client et la page sans refaire la scène ;
- `tests/lua/character_store_test.lua` : règles des personnages en base (clé,
  taille, révision, import, pannes, suites d'événements au hasard) ;
  `tests/lua/lobby_characters_test.lua` : les vrais fichiers serveur avec une
  fausse base qui tombe en panne ; `tests/test_personnages.py` : ordre de
  démarrage, manifeste, migration et volumes ;
- `tests/lua/lobby_parametres_test.lua` : liste des touches (`touches.lua`) et
  callbacks `settingsGet`, `settingsSet` et `settingsCrosshair` (`hub.lua`) ;
  `node --test tests/js/lobby_parametres.test.js` : panneau `parametres.js` ;
- `node --check` sur les scripts JS de la NUI ;
- tests `tests/test_depot.py` : `gf_lobby` dans la liste des ressources, chaque
  fichier du manifeste existe, ressource citée dans `server.cfg` et `README`,
  `data/characters.json` non suivi ;
- `tests/test_tattoos.py` : JSON valide, collections et zones connues, doublons
  et genres vérifiés ;
- workflow Docker : 13 ressources trouvées, `gf_lobby` démarrée.

Manuel en jeu :

1. premier personnage (homme puis femme), aperçu, validation ;
2. reconnection : le personnage revient, pas de création ; puis la même chose
   avec MariaDB arrêtée : personnage provisoire et message, retour du vrai
   personnage quand la base est relancée ;
3. onglet Personnage : modification du visage, de la tenue, d'un tatouage,
   enregistrement, retour au lobby, puis reconnection ;
4. invitation, acceptation, refus, expiration, escouade pleine ;
5. changement de chef, exclusion, départ, retour au lobby ;
6. sélection de mode (chef/membre), lancement, fermeture de la NUI ;
7. file par escouade : inscription par un chef solo (notification
   « Escouade inscrite dans la file : 1/20 joueurs. »), ajout d'un second membre
   (compteur à 2/20), visibilité du compteur par un autre joueur du lobby,
   bouton « EN FILE » pour le membre non chef, `QUITTER LA FILE` par le chef puis
   nouvelle inscription, persistance après un match (retour au lobby :
   l'escouade est recomptée et peut relancer), et seuil atteint avec deux
   escouades : aucune escouade n'est coupée au lancement, l'attente se poursuit
   avec la suivante ;
8. vote de la carte : un joueur inscrit vote pour une carte (compteur +1),
   re-clique la même carte pour retirer son vote, envoie `id=false` pour
   retirer, vérifie qu'un joueur hors file ne peut pas voter, teste l'égalité
   (tirage au hasard), l'absence de vote (rotation actuelle), la transmission
   à `gf_attack` au lancement et la remise à zéro des votes après le match ;
9. caméra/formation à 1, 2, 3 et 4 joueurs ;
10. `/lobbyui`, redémarrage de `gf_lobby`, passage Attaque → lobby ;
11. deux escouades : aucun joueur visible d'un groupe à l'autre dans le lobby ;
    les deux escouades peuvent être inscrites dans la file et sont lancées
    entières, dans l'ordre FIFO, sans jamais être coupées.
12. Paramètres : SON (couper, remettre, régler le volume ; le curseur du logo
    suit) ; AFFICHAGE (chaque interrupteur masque ou rend l'élément en combat :
    marqueur de touche, fil des éliminations ; une mort avec la killcam coupée
    n'affiche pas d'écran d'attente) ; COMMANDES (la touche affichée suit un
    réglage fait dans FiveM) ; VISEUR (le bouton ouvre CROSSHAIR au-dessus du
    lobby, et la fermeture rend la main au lobby) ; puis reconnexion : les
    interrupteurs gardent leur valeur.

## 13. Limites et extensions

- Escouade **conservée pendant un match** : quitter le lobby ne la dissout pas
  et ne change pas `partyId` ; elle est retirée seulement à la déconnexion, au
  départ explicite (`leaveParty`, `kickMember`) ou si elle se vide. Attaque de
  zone utilise une file **par escouade** persistante (20–30 joueurs) : le chef
  inscrit son escouade, le compteur est visible par tous et l'inscription survit
  au match. Côté `gf_attack`, les escouades sont réparties en deux camps :
  chaque escouade est placée entièrement dans le même camp et l'équilibrage ne
  déplace que des escouades entières, en acceptant un écart d'effectif plutôt
  que de couper une escouade.
- Pas de liste d'amis Cfx.re ni de présence hors ligne : invitations des joueurs
  présents dans le lobby uniquement. Extension : `txAdmin`/base de données,
  amis persistants.
- `ARMES` reste un placeholder. Points d'extension : panneau de finitions,
  accessoires d'arme et callbacks serveur dédiés.
- L'onglet **Personnage** est fonctionnel ; seul le nom reste figé après la
  création. Le genre se change en édition (ADR 0007) : le ped est remplacé et le
  visage, la tenue et les tatouages repartent des valeurs par défaut du nouveau
  corps. Le visage, les cheveux, la tenue, les accessoires et les tatouages se
  modifient librement.
- Les tatouages sont ceux du catalogue vanilla (`html/data/tattoos.json`,
  775 entrées, 24 collections) ; les body paints custom de `assets/` n'ont pas
  de textures streamées et ne sont donc pas proposés. Voir §7.3 pour l'ajout
  d'une collection streamée.
- Les drawables proposés dépendent des DLC montés sur le serveur : la NUI reçoit
  les comptes réels et ne propose pas d'index absent.
- Escouade non prise en compte par les règles d'équipe de `gf_attack` / `gf_redzone`.
- La scène est un point fixe dans le vide. Extension : plusieurs images de
  fond, choisies par le chef.
- COMMANDES est en lecture seule : une touche se change dans Échap > Paramètres >
  Raccourcis clavier > FiveM. Pas de réglage de sensibilité : un script FiveM ne
  peut pas modifier celle de GTA.
