# Killcam (`gf_killcam`)

La killcam fait revoir à la victime les dernières secondes **de l'écran de son
tueur** : une vraie vidéo, avec le HUD redessiné et l'heure du serveur
incrustés dans l'image. Elle remplace le rejeu par positions, supprimé
(ADR [0012](adr/0012-killcam-video-pov.md), étapes 1 à 4 livrées, puis qualité
720p et visionnage décidés le 2026-12-03). Les essais à deux joueurs restent à
faire ([chantier C25](chantiers-techniques.md#c25--killcam-refaite-proprement),
étape 5). Le [transport binaire](adr/0026-killcam-binaire.md) complète cet enregistrement.
Le direct F10 utilise une autre ressource, `gf_screen`.

En bref :

- chaque joueur des modes listés dans `Config.Modes` garde en continu, en
  mémoire, les 30 dernières secondes de son écran (un anneau), encodées en VP8,
  1280×720, 30 images/s, 2 Mbit/s ;
- au kill, le tueur n'encode rien : il lit dans son anneau les 8 dernières
  secondes et les envoie au serveur, par morceaux de 128 Kio, à un
  débit que le serveur calcule d'après la limite d'envoi de FXServer ;
- le serveur annonce le clip à la victime dès le kill (écran d'attente), relaie
  chaque morceau dès qu'il le reçoit et garde le clip jusqu'à 10 minutes
  en mémoire pour le fondateur.
- la victime regarde le clip jusqu'à 30 secondes au plus ; sa réapparition
  attend la fin de ce visionnage, sauf réapparition forcée par `gf_redzone`
  (la lecture se ferme alors). Son corps est gelé par `gf_redzone` au moment où
  il devient invisible ;
- la victime peut couper sa killcam dans les Paramètres du lobby : elle ne
  reçoit alors ni clip ni écran d'attente, et sa réapparition n'attend rien
  (section 3, sous-section sur la préférence killcam).
- **pas de repli** : sans vidéo, il n'y a pas de killcam, et la victime
  réapparaît normalement.

Voir aussi [`architecture.md`](architecture.md) (place de la ressource dans le
dépôt) et [`evenements-serveur.md`](evenements-serveur.md) (surface réseau et
validation des arguments).

## 1. Capture continue chez le tueur

La page NUI de `gf_killcam` (`ui_page 'html/index.html'`) est chargée chez
**chaque** joueur. La capture démarre à l'entrée dans un mode de `Config.Modes`
(joueur vivant, `Config.Video.Enabled` actif) et s'arrête à la mort ou au
changement de mode. Deux règles en découlent :

- l'**anneau** ne se vide pas à l'arrêt : il reste lisible jusqu'au prochain
  démarrage, qui le vide. Un tueur qui meurt dans l'échange d'un kill peut donc
  encore envoyer son clip ;
- la préparation du clip ne lance **aucun `flush()`** de l'encodeur : au moment
  du kill, le jeu du tueur ne fait pas d'encodage supplémentaire. Il lit les
  images déjà encodées. Seul l'arrêt de la capture (mort du joueur lui-même,
  changement de mode) vide l'encodeur avec `flush()`, pour que les dernières
  images, celles du kill, entrent dans l'anneau.

Chaque image suit ce chemin, sans relire les pixels du jeu :

1. `cadence.js` décide si une image est due : échéances fixes au rythme de
   `Config.Video.Fps` (30 i/s), sans dérive, quel que soit le nombre d'images/s
   du jeu ;
2. `capture.js` rend l'image du jeu (`THREE.CfxTexture`) dans un canvas WebGL
   1280×720 jamais affiché, puis la copie dans un canvas 2D ;
3. `incrustation.js` ajoute le HUD (`hud_etat.js`, `hud_dessin.js`) et l'heure
   (`timecode.js`) ; les textes passent par `nettoyage.js` ;
4. `VideoEncoder` (WebCodecs) encode en VP8 à 2 Mbit/s, une image clé par
   seconde. Au-delà de 8 images en attente, l'image est sautée : on perd une
   image de vidéo plutôt que de ralentir le jeu.

`ring.js` tient l'anneau de `Config.Video.RingMs` (30 s). Le Lua envoie ces
réglages à la page par le message `init`, au chargement et à chaque
`killcamReady`. Sans WebCodecs, il n'y a pas de vidéo, donc pas de killcam.

Le clip demandé dure `Config.ReplaySeconds` (8 s, borné à 3..12 par le
serveur). Il se termine à la **dernière image de l'anneau** au moment où la
page reçoit la demande, donc juste après le kill. `webm.js` l'assemble en un
WebM d'un seul segment, sans index `Cues`. Il calcule la taille avant de
réserver un seul tableau pour le fichier, puis y copie les images. Il
conserve la clé précédant le début demandé, ce qui peut allonger le clip
d'environ une seconde. Les demandes de clés suivent le temps écoulé même
si des images ont dû être sautées. L'anneau libère les images périmées
sans décaler toutes les autres à chaque prise.

### HUD dans l'image

FiveM ne capture pas les pages NUI : le HUD est donc **redessiné**, à l'image
de celui du jeu (`gf_ui/html`) : mêmes formes, tailles, couleurs, polices,
icônes et photos d'armes.

- `gf_ui` envoie chaque message à sa page, puis le relaie par l'événement
  local `gf_ui:hudMessage`. L'export `gf_ui:GetHudState` donne l'état courant
  au démarrage de la capture.
- `hud_etat.js` garde ce qui est visible à un instant donné (durées
  comprises) ; `hud_dessin.js` et `hud_panneaux.js` le dessinent avec les
  primitives de `hud_formes.js`. Le calque n'est redessiné que s'il change, ou
  quand une police ou une photo arrive.
- Les tailles sont celles de `gf_ui/html/style.css` sur un écran 1920×1080,
  mises à l'échelle par `h / 1080`. **Un changement de `gf_ui/html` se reporte
  ici** : rien ne le fait tout seul. Les tests vérifient que les icônes sont
  celles de `gf_ui`.
- `photos.js` charge les photos d'armes par `fetch` puis `createImageBitmap`,
  jamais par une balise `img`, qui rendrait le canvas illisible. Si une photo
  n'arrive pas, la silhouette du jeu la remplace.
- Les animations du jeu (apparition, dégâts qui montent) ne sont pas copiées.
- Sont dessinés : score et chrono, vie, kevlar, objets, armes et munitions,
  kill feed, touches et dégâts, médailles, annonces, notifications,
  classement ouvert. La minicarte, les textes du jeu et le crosshair
  personnalisé sont dessinés par le jeu : ils sont déjà dans l'image.
- Ne sont pas dessinés : le menu Échap, le casier, l'écran de choix des armes,
  l'écran de fin de match.

### Heure dans l'image

En haut à gauche : heure du serveur en UTC, temps depuis le début de la
capture, numéro d'image, nom et UID public du joueur. Tant que le client
n'a pas reçu de réponse valide du serveur, seul le nom apparaît. Le compte
Cfx et le numéro de connexion ne sont jamais incrustés. Le client demande
l'heure et l'UID par `gf_killcam:heure` au démarrage, puis toutes les
`Config.Video.ClockMs`. Le serveur renvoie la référence numérique de la
demande. Le client ignore les réponses des demandes précédentes et corrige
l'heure de la moitié de l'aller-retour. Toutes les vidéos partagent donc la
même horloge, à une seconde près par rapport à l'heure réelle.

## 2. Demande, envoi par morceaux et relais

Sur `gf:playerKilled`, si `Config.Enabled` et `Config.Video.Enabled` sont
actifs, si le mode est dans `Config.Modes`, et si le tueur est connecté et
n'est pas la victime, le serveur :

1. crée un **ticket** (identifiant de 48 caractères au plus) et demande le clip
   au tueur par `gf_killcam:clipRequest` ;
2. annonce le clip à la victime, si elle est connectée et n'a pas coupé sa
   killcam, par `gf_killcam:pending` (ticket et nom du tueur) : elle voit
   aussitôt l'écran d'attente (section 3) ;
3. réserve à la victime `Config.Video.WaitMs` (12 s) pour recevoir le clip
   entier, depuis le kill : sa réapparition est repoussée d'autant
   (`RemainingMs`). Une victime qui a coupé sa killcam n'a pas cette réserve.

La page remet le WebM une seule fois à `capture.lua` par un POST binaire
`killcamUpload?ticket=…`. Les échecs de capture utilisent encore le petit
message JSON `killcamClip`. Le pont vérifie le nom de la ressource NUI, la
méthode et le ticket. Le client découpe le fichier en morceaux de 128 Kio
(`Config.Video.PartBytes`) et les envoie un par un.

```lua
TriggerLatentServerEvent('gf_killcam:clipPart', débit, ticket, index, total, morceau)
```

Une file par tireur réserve la durée de chaque envoi, y compris le dernier
morceau. Pour chaque morceau, la pause en millisecondes vaut
`ceil(octets × 1000 / débit) + 50`. Le client tient compte des clips déjà
en attente avant de découper le suivant. Il réévalue le temps restant avant
chaque envoi et libère aussitôt sa référence au morceau envoyé. Si le clip
ne tient plus dans `WaitMs`, `gf_killcam:clipFailed` libère la victime.

À 682 333 o/s, voici les durées réservées par le client. Elles incluent la
marge finale, hors latence, charge du jeu et retransmissions.

| Fichier WebM | Morceaux | Temps réservé |
|---|---:|---:|
| 2 000 000 octets, environ 8 s à 2 Mbit/s | 16 | 3,75 s |
| 3 090 000 octets, exemple de scène très agitée | 24 | 5,75 s |
| 4,5 Mio, plafond | 36 | 8,75 s |

Le serveur vérifie le ticket et son émetteur, les entiers
`1 ≤ index ≤ total ≤ 36`, la constance de `total`, le poids du morceau
(1 à 131 072 octets), la signature EBML `1A 45 DF A3` du premier et la
somme des octets. Un doublon valide est ignoré. Une signature seule ne
garantit pas la validité du fichier. Le lecteur vérifie aussi la piste VP8.

Un morceau refusé abandonne le ticket. Chaque morceau valide inédit est
relayé **aussitôt** par `gf_killcam:videoPart` à `Config.Video.ForwardBps`
si la victime attend encore ce ticket. Un deuxième décès peut donc lancer
une nouvelle attente sans que la fin ou l'abandon du premier envoi la
perturbe. Le premier morceau porte la durée, les noms et identifiants en
jeu, l'arme, le mode et l'heure du kill (epoch en millisecondes, UTC).

Quand le dernier morceau est reçu, le clip est rangé en mémoire (section 4) et
la victime peut le regarder : sa réapparition est repoussée de la durée de
transfert du dernier morceau à `ForwardBps`, plus **5 s** pour que la lecture
démarre. Le visionnage (section 3) garde ensuite la réapparition ouverte.

Le ticket est **abandonné** si le tueur envoie `clipFailed`, si un morceau est
refusé, si le clip n'est pas complet dans `WaitMs`, ou si le tueur se
déconnecte pendant l'envoi. L'abandon supprime le ticket, efface l'attente de la
victime (elle réapparaît normalement) et lui envoie `gf_killcam:videoAbort` si
elle est connectée. Son écran d'attente se ferme. Si la victime se déconnecte,
le serveur termine l'archivage pour le fondateur et arrête le relais.

Pourquoi des morceaux : un bloc de 1,4 Mo envoyé à 2 Mio/s par événement latent
a donné `latent event packet overflow` et l'éjection du joueur, au kill. Chaque
morceau reste petit et son envoi est espacé, au débit que la limite de FXServer
permet (section suivante).

### Débit d'envoi

Le débit d'envoi ne vient pas du client : il suit la **limite d'envoi latent** de
FXServer. Chaque fragment de 2047 octets d'un envoi latent consomme un jeton du
limiteur `latentEventFlood` du joueur : 150 par seconde, avec une rafale de 175 par
défaut. Les retransmissions comptent aussi. Au-delà, FXServer éjecte le client
(`latent event packet overflow`). Trois points en découlent :

- `server-data/server.cfg` pose la limite à 600 fragments par seconde, rafale 800 :
  `rateLimiter_latentEventFlood_rate` et `rateLimiter_latentEventFlood_burst`.
- Au kill, le serveur relit la convar (150 si elle est absente ou n'est pas un
  nombre), calcule le débit avec `GFKillcamDebit.sur` (`debit.lua`), le plafonne à
  `Config.Video.UploadBps` et le joint à la demande de clip.
- Le client prend ce débit s'il est un entier entre 1 o/s et
  `Config.Video.UploadBps`. Sinon (débit absent ou invalide), il prend le débit de
  repli, 170 583 o/s (limite 150). Il n'envoie jamais plus vite que le débit reçu
  pour le ticket : un clip qui ne tient pas dans `WaitMs` à ce débit n'est pas envoyé.

| Limite de FXServer (fragments par seconde) | Débit demandé | Fragments réels par seconde |
|---|---|---|
| 150 (défaut) | 170 583 o/s | 83 |
| 600 (`server.cfg`) | 682 333 o/s | 333 |

Le calcul vise 60 % de la limite (`GFKillcamDebit.MARGE`), et FXServer n'arrondit la
latence qu'à la milliseconde entière : le débit réel reste donc sous la cible.
`tests/lua/killcam_debit_test.lua` vérifie cette garantie pour des limites de 10 à
5000 fragments par seconde. Les deux convars ne sont lues par FXServer qu'à la
création du limiteur, au premier fragment reçu d'un joueur : un changement exige un
redémarrage du serveur.

### Estimer le débit à 300 joueurs

Les joueurs vivants en attaque et en Redzone enregistrent dans leur mémoire
locale. Seules les éliminations avec un clip déclenchent un transfert. Le
débit utile entrant du serveur en Mbit/s vaut environ
`8 × clips envoyés par seconde × taille moyenne du fichier en Mo`.
Ici, 1 Mo vaut 1 000 000 octets. Le relais vers les victimes ajoute le
même volume en sortie si toutes regardent les clips. Une préférence coupée
évite le relais et conserve l'envoi du tireur pour les archives.

| Clips par seconde | Entrée pour 2 Mo | Sortie vers toutes les victimes pour 2 Mo | Entrée pour 3,09 Mo |
|---:|---:|---:|---:|
| 5 | 80 Mbit/s | 80 Mbit/s | 124 Mbit/s |
| 10 | 160 Mbit/s | 160 Mbit/s | 247 Mbit/s |
| 20 | 320 Mbit/s | 320 Mbit/s | 494 Mbit/s |
| 40 | 640 Mbit/s | 640 Mbit/s | 989 Mbit/s |

Chaque relecture admin ajoute un téléchargement. Le direct F10 utilise
`gf_screen`, avec un flux séparé par cible observée. À la limite configurée,
un tireur peut envoyer jusqu'à environ 5,46 Mbit/s pour le clip et demander
3,28 Mbit/s pour le direct. Les deux ressources se partagent la limite de
fragments du joueur ([ADR 0024](adr/0024-ecran-admin-direct.md)).

Pour dimensionner un hébergement, mesurer aussi les pointes d'éliminations,
la voix, le jeu, les en-têtes, les retransmissions, les paquets par seconde,
le temps des ticks et la mémoire des transferts en cours. Tester avec de vrais
clients et des latences variées. Une simulation Lua à 300 identifiants vérifie
l'isolation des tickets et les plafonds du stockage, sans établir la capacité
du réseau ou de FXServer.

## 3. Lecture chez la victime

Le client rassemble les morceaux par identifiant de clip, dans n'importe quel
ordre. Un seul clip est en cours à la fois : un nouvel identifiant remplace
l'ancien, et un clip incomplet après 15 s est jeté.

### Préférence « killcam » coupée

Le joueur peut couper sa killcam dans les Paramètres du lobby, rubrique
AFFICHAGE. C'est la préférence `killcam` de `gf_ui`, gardée sur son poste (voir
l'[ADR 0020](adr/0020-preferences-affichage-sur-le-poste.md)). Elle ne vaut que
pour ses propres morts. Le serveur doit la connaître, car c'est lui qui annonce
le clip et fait attendre la réapparition :

- `gf_killcam/enregistrement.lua` envoie `gf_killcam:preference` avec `false` au
  chargement si la killcam est coupée, puis à chaque changement de la
  préférence, avec `true` si elle est remise. Sans choix contraire, rien n'est
  envoyé : le serveur part de la killcam active ;
- le serveur note les joueurs qui l'ont coupée, et efface la note à la
  déconnexion ;
- pour une victime qui l'a coupée, la mort est traitée comme celle d'une victime
  absente : pas d'écran d'attente (`gf_killcam:pending`), pas de réserve de
  réapparition (`RemainingMs` reste à 0), pas de relais du clip ;
- le clip reste demandé au tueur et gardé pour le fondateur (section 4).

Tests : `tests/lua/killcam_preference_test.lua` (client) et
`tests/lua/killcam_server_test.lua` (serveur).

### Écran d'attente

Dès la mort, `pending` annonce le nom du tueur. L'écran noir
« Chargement de la killcam… » recouvre la scène pendant le transfert.
Le Lua n'ouvre ni **focus NUI** ni **calque `gf_ui`** pour cet écran : le joueur
est mort, il n'a pas besoin de curseur.

Le client ferme l'écran d'attente (`close`) dans les cas suivants.

- Le serveur signale `gf_killcam:videoAbort` pour ce ticket.
- La victime réapparaît (`gf_core:spawned` sans `spectator`) ou revient
  à son équipement (`gf_ui:beforeLoadout`). Un passage en spectateur
  pendant une attaque conserve l'attente.
- La liste des archives admin prend l'écran.
- L'attente dépasse `Config.Video.WaitMs` + 3 s (15 s) sans clip complet.

Quand le clip est complet, la lecture (`play`) remplace l'écran d'attente : il
n'y a pas de message `close` à ce moment. Une annonce reçue pendant une lecture
ou une liste admin est ignorée.

### Lecture

À réception du clip complet, le client prend le focus NUI (calque `gf_ui`),
ouvre le lecteur et démarre une minuterie de sécurité de 30 s
(`Config.Video.MaxWatchMs`, victime seulement). Le message `play` contient
les métadonnées et le numéro de lecture. La page retire une seule fois
les octets par POST `killcamVideo?session=…`. La fermeture invalide
la demande. Un ancien chargement ne peut pas afficher le clip suivant.

Le lecteur partage le fichier en mémoire avec les vues de ses images.
Avant le décodage, il contrôle les dimensions (au plus 1920 × 1080), le
nombre d'images, les dates croissantes et les images clés VP8. Après une
longue pause du rendu, il conserve la dernière image disponible, puis
reprend à la clé la plus proche de la nouvelle position.

La page lit le WebM avec `demux.js` et décode les images avec WebCodecs
(`lecteur.js`), qu'elle dessine sur un canvas. Il n'y a pas de balise
`<video>` : `webm.js` n'écrit pas d'index `Cues`, et un WebM de ce type ne se
navigue pas de façon fiable dans une balise. Le positionnement se fait donc dans
le lecteur, image par image. Le pilotage de la page est dans `app.js`, la liste
admin dans `liste_admin.js`.

`killerId` et `victimId` désignent les UID publics du répertoire au moment
de la mort. Les vérifications de visite restent côté serveur. Un changement
de visite interrompt le transfert concerné, y compris si un autre joueur
occupe la même adresse réseau. Une vidéo terminée conserve les UID d'origine.

Commandes du lecteur, identiques pour la victime et l'administrateur :

| Action | Bouton | Clavier |
|---|---|---|
| Lecture ou pause | Lecture | Espace |
| Deux secondes en arrière ou en avant | -2 s, +2 s | ← ou → |
| Image précédente ou suivante | Image -, Image + | `,` ou `.` |
| Vitesse | 0,25, 0,5 ou 1 | aucune |
| Position | barre de progression, par glissement | aucune |
| Passer (victime) ou Liste (admin) | Passer, Liste | Échap |

À la fin du clip, le lecteur reste en pause sur la dernière image. **Revoir**
ou **Espace** relance la vidéo. **Échap** ou **Passer** rend les commandes.
La limite de sécurité de 30 secondes reste active, y compris pendant une pause.

En Attaque de zone, la pause entre manches dure 15 secondes à partir du
résultat, transfert compris. Avant de prendre le focus, le menu d'équipement
émet `gf_ui:beforeLoadout`. La killcam de la victime se ferme alors, même
pendant le chargement. Seul un clip correspondant à l'annonce en cours peut
ouvrir le lecteur victime. Un transfert tardif ne peut donc pas masquer le menu.

### Visionnage

La victime garde la killcam ouverte tant qu'elle la regarde. Son client envoie
`gf_killcam:viewing(id, true)` au début de la lecture, puis toutes les
secondes tant que la page est ouverte. Le serveur repousse alors la fin de
l'attente de réapparition de **2,5 s** à chaque message, sans jamais dépasser
**`MaxWatchMs` (30 s) depuis le premier message**.

La lecture se termine par `gf_killcam:viewing(id, false)` : sélection des armes, Échap,
Passer, erreur, fermeture forcée à 30 s, arrêt de la ressource, liste admin,
lecture d'un autre clip, ou réapparition réelle (plus bas). Le serveur lève alors
l'attente à l'instant : la victime réapparaît tout de suite, sans attendre les
2,5 s. Un administrateur ne reçoit aucun `viewing`.

Le serveur n'accepte un `true` que d'une victime dont le clip complet est gardé,
pour ce même identifiant, et au plus un par 400 ms ; les autres sont ignorés
sans repousser l'échéance. Un `false` n'est pas limité : une fermeture ne doit
jamais être ignorée.

Une **réapparition réelle** (`gf_core:spawned` sans `spectator`) ferme aussi la
lecture de la victime : la page se ferme, le focus NUI est rendu et
`viewing(id, false)` part. C'est nécessaire, car `gf_redzone` force la
réapparition environ 33 s après la mort, alors qu'un visionnage peut encore
durer : la victime ne rejoue jamais sous la killcam. Un passage en spectateur
(attaque, `spectator` à true) ne ferme rien : la victime regarde toujours son
clip. Une liste admin ou une lecture admin n'est pas concernée.

### Corps gelé par `gf_redzone`

En redzone, la mort supprime la voiture tout de suite. Environ 1,5 s plus tard
(`CORPS_DELAI_MS`), `gf_redzone` **gèle** le ped (`FreezeEntityPosition`), le
masque (`SetEntityVisible`), puis coupe sa collision (`SetEntityCollision`), dans
cet ordre. Le gel doit précéder la coupure : sans lui, le corps tombe au travers
du sol. La killcam ne gèle ni ne dégèle le ped. À la réapparition, `gf_core`
(`setSpectator`, dans
[`gf_core/client.lua`](../server-data/resources/%5Bsol%5D/gf_core/client.lua))
rend le ped visible, collisionnable et le dégèle.

### `gf_redzone`

`gf_redzone` relit `exports.gf_killcam:RemainingMs` toutes les 100 ms après
`RespawnDelay`, jusqu'à zéro (30 s au plus), au lieu d'armer un seul délai : un
clip reçu en retard prolonge l'attente, et le visionnage la garde ouverte. Quand
la boucle s'arrête, environ 33 s après la mort, la réapparition forcée ferme une
lecture encore ouverte (section Visionnage) : la victime ne rejoue pas sous la
killcam, même si son visionnage dure plus longtemps.

## 4. Mémoire serveur et accès administrateur

### Mémoire

- Les clips ne sont gardés qu'en **mémoire vive** du serveur : jamais écrits sur
  disque, jamais en base.
- Le serveur conserve directement les morceaux reçus, sans réassembler
  puis redécouper le fichier. Les archives restent au plus 10 minutes
  (`KeepMs`), 100 clips (`MaxClips`) et 160 Mio de vidéo
  (`MaxStoreBytes`). Les plus anciens sortent en premier. À 2 Mo par clip,
  le plafond de taille laisse 83 clips, soit environ 8 s d'historique à
  10 clips/s. Les tickets incomplets, les transferts en cours et les
  structures Lua consomment de la mémoire supplémentaire.
- Une seule minuterie programme la prochaine expiration. Même après la
  dernière partie, la libération des fichiers ne dépend plus d'une nouvelle
  élimination ou de l'ouverture de la liste.
- Un redémarrage de la ressource ou du serveur efface tout.

### Liste admin

- Seul le rôle `fondateur` dispose du droit `killcams`, selon
  [les permissions de gf_core](../server-data/resources/%5Bsol%5D/gf_core/droits.lua).
  Le fondateur tape `/killcams` ou, [en service](zone-staff.md), clique sur
  **KILLCAMS** dans l'onglet OUTILS du panneau F10. Le panneau se ferme alors
  pour laisser voir la liste. Le client envoie `gf_killcam:adminList`.
- Le serveur vérifie `exports.gf_core:Peut(src, 'killcams')` (sous `pcall`) et répond
  au plus une fois par seconde et par joueur. Sans ce droit, le demandeur
  ne reçoit ni liste ni message.
- La liste va du plus récent au plus ancien : heure du kill, noms et
  identifiants en jeu du tueur et de la victime, arme, mode, durée, taille. Elle
  ne contient aucun identifiant de compte (licence, IP, Discord).

### Relecture admin

- Un clic sur une ligne ou Entrée envoie `gf_killcam:adminWatch` avec
  l'identifiant du clip et un numéro distinct pour cette demande. Relire le
  même clip ouvre un nouvel assemblage.
- Le serveur réserve un seul transfert par admin, revérifie le droit
  `killcams` avant chaque morceau et envoie `gf_killcam:videoPart` avec le
  numéro de demande. Le premier morceau porte aussi `meta.admin = true`.
- Une fermeture de la liste, une nouvelle sélection ou 20 s sans clip complet
  déclenchent `gf_killcam:adminCancel`. Les anciens morceaux sont ignorés.
  L'espacement à `Config.Video.ForwardBps` reste en vigueur, même si le
  transfert vient d'être annulé. Une commande de fermeture tardive est
  liée à sa liste ou à sa lecture.
- À la fin, la dernière image reste affichée : pas de fermeture automatique.
  **Échap** ou le bouton **Liste** revient à la liste ; **Échap** sur la liste
  ou le bouton **Fermer** ferme le panneau (`killcamAdminClose`).

## Réglages

Le client et le serveur lisent `config.lua`. Le serveur lit aussi
`config_serveur.lua` pour `Config.ReplaySeconds` et les champs vidéo
`ForwardBps`, `KeepMs`, `MaxClips` et `MaxStoreBytes`.

| Réglage | Valeur | Effet |
|---|---|---|
| `Config.Enabled` | `true` | Active la ressource ; à `false`, ni capture ni killcam |
| `Config.ReplaySeconds` | `8` | Durée du clip demandé au tueur, bornée côté serveur à 3..12 secondes |
| `Config.Modes` | `{ attack = true, redzone = true }` | Modes où la killcam est active |

`Config.Video` :

| Réglage | Valeur | Effet |
|---|---|---|
| `Enabled` | `true` | Capture, envoi et lecture. À `false`, aucune killcam (pas de repli) |
| `Width` × `Height` | `1280` × `720` | Résolution de capture (720p) |
| `Fps` | `30` | Images par seconde encodées |
| `Bitrate` | `2000000` | Débit visé de l'encodeur, en bit/s (environ 2 Mo pour 8 s) |
| `RingMs` | `30000` | Durée gardée en anneau chez chaque joueur |
| `ClockMs` | `60000` | Intervalle entre deux demandes de l'heure du serveur |
| `PartBytes` | `131072` | Taille maximale d'un morceau en octets (128 Kio) |
| `MaxParts` | `36` | Nombre maximal de morceaux par clip |
| `MaxClipBytes` | `36 * 131072` | Taille maximale du WebM en octets (4,5 Mio) |
| `UploadBps` | `700000` | **Plafond** du débit d'envoi tueur vers serveur, en **octets** par seconde. Le débit demandé vient de la limite de FXServer (682 333 o/s pour 600 fragments par seconde, section « Débit d'envoi ») et ne dépasse jamais ce plafond |
| `ForwardBps` | `786432` | Débit de relais serveur vers victime ou admin, en octets par seconde (768 Kio/s) |
| `WaitMs` | `12000` | Délai maximal depuis le kill pour recevoir tous les morceaux du tireur |
| `MaxWatchMs` | `30000` | Visionnage de la victime : fermeture au plus tard 30 s après le premier `viewing` |
| `EndMarginMs` | `3000` | **Plus lu** depuis la v2 : la victime est libérée à la fin du visionnage, non plus à la fin du clip. Réglage à retirer par une PR dédiée |
| `KeepMs` | `600000` | Conservation maximale en mémoire pour le fondateur (10 minutes) |
| `MaxClips` | `100` | Nombre de clips gardés ; au-delà, le plus ancien est effacé |
| `MaxStoreBytes` | `160 * 1024 * 1024` | Poids total des vidéos archivées en octets |

Hors de `config.lua`, dans `server-data/server.cfg` (section « Verrous réseau ») :

| Convar | Valeur | Effet |
|---|---|---|
| `rateLimiter_latentEventFlood_rate` | `600` | Fragments par seconde permis à un client pour ses envois latents (défaut de FXServer : 150) |
| `rateLimiter_latentEventFlood_burst` | `800` | Rafale permise (défaut de FXServer : 175) |

Réglages supprimés avec le rejeu par positions : `BufferSeconds`, `SampleMs`,
`BatchMs`, `MaxOthers`, `OthersRadius`, `Video.Bps` (remplacé par `UploadBps`
et `ForwardBps`) et `Video.MarginMs`.

## Événements

Les événements client vers serveur sont listés dans
[`evenements-serveur.md`](evenements-serveur.md), avec leur validation et leur
rate-limit. Ceux de la killcam :

| Événement | Sens | Rôle |
|---|---|---|
| `gf:playerKilled` | écouté | ouvre le ticket, annonce le clip à la victime et repousse sa réapparition |
| `gf_core:spawned` | écouté (local) | réapparition réelle (`spectator` à false) : ferme l'écran d'attente et une lecture victime ; un passage en spectateur ne ferme rien |
| `gf_ui:hudMessage` | écouté | message de HUD, redessiné dans l'image |
| `playerDropped` | écouté | abandon du ticket si le tueur part pendant l'envoi ; rien n'est relayé si la victime part, et son visionnage est oublié |
| `gf_killcam:clipRequest` | serveur vers tueur | demande le clip (ticket, durée, débit d'envoi) |
| `gf_killcam:clipPart` | tueur vers serveur, latent | un morceau du clip |
| `gf_killcam:clipFailed` | tueur vers serveur | pas de clip : abandon |
| `gf_killcam:pending` | serveur vers victime | annonce du clip : écran d'attente (ticket, nom du tueur) |
| `gf_killcam:videoPart` | serveur vers victime ou admin, latent | morceau binaire, métadonnées au premier, numéro de demande sur chaque morceau admin |
| `gf_killcam:videoAbort` | serveur vers victime | le clip est abandonné : l'écran d'attente se ferme |
| `gf_killcam:viewing` | victime vers serveur | visionnage : `true` pendant la lecture, `false` à la fermeture |
| `gf_killcam:preference` | victime vers serveur | préférence « killcam » : `false` la coupe, `true` la remet ; un drapeau par joueur |
| `gf_killcam:heure` | client vers serveur, puis serveur vers client | heure du serveur, UID public et référence de la demande |
| `gf_killcam:adminList` | client vers serveur, puis serveur vers admin | liste des clips gardés |
| `gf_killcam:adminWatch` | client vers serveur | relecture d'un clip gardé, identifiant et numéro de demande |
| `gf_killcam:adminCancel` | client vers serveur | annulation de la demande de cet admin par son numéro |

Export : `RemainingMs(victime)` donne le temps restant avant la réapparition ;
`gf_redzone` le lit.

Supprimés : `gf_killcam:samples`, `gf_killcam:play`, `gf_killcam:clip` et
`gf_killcam:playVideo`. `gf_killcam` n'écoute plus `gf:modeLeft`, puisqu'il ne
garde plus de tampon de positions.

## Limites explicites

- **Pas de repli.** Sans clip vidéo complet à temps (encodeur indisponible,
  envoi refusé ou interrompu, `WaitMs` dépassé, page en erreur), il n'y a pas
  de killcam. La victime réapparaît normalement.
- **Clip perdu** au redémarrage du serveur, après 10 minutes, ou quand la mémoire
  est pleine (`MaxClips`, `MaxStoreBytes`). La victime ne le revoit pas si elle
  se déconnecte avant la lecture.
- **Le HUD de la vidéo est redessiné** à l'image de l'original, sans ses
  animations ; les pages ouvertes par-dessus le jeu n'y sont pas. Le son n'est
  pas enregistré. Le rendu a été comparé à `gf_ui` dans Edge ; les photos
  d'armes restent à vérifier en jeu.
- **Préférences d'affichage du tueur ignorées.** La vidéo redessine le fil des
  éliminations et le marqueur de touche : ceux que le tueur a
  coupés y restent (chantier C38, dans
  [`chantiers-techniques.md`](chantiers-techniques.md)). Seule la préférence
  `killcam` de la victime change le comportement.
- **Une triche affichée hors de l'image du jeu est invisible**, et un tricheur
  peut modifier sa propre capture : un clip est un indice, pas une preuve.
- **Coût de capture.** Chaque joueur vivant dans un mode couvert encode en
  continu à 2 Mbit/s visés, soit environ 7,5 Mo de vidéo pour 30 s. La cadence
  dépend du jeu et de l'encodeur. Un essai avec mouvement sur un client
  Windows à 60 i/s a donné environ 30 i/s en 720p. Le coût sur deux machines
  en combat et l'effet des différentes cartes graphiques restent à mesurer.
- **Temps de transfert.** À 682 333 o/s, un clip de 2 Mo réserve environ
  3,75 s côté tireur. Le relais se fait au fil de l'arrivée des morceaux.
  Le temps d'attente réel inclut la latence et la disponibilité du jeu. Si
  plusieurs clips d'un même joueur ne peuvent pas partir dans les 12 s,
  les demandes hors délai échouent sans accélérer les autres.
- **Limite de repli.** Sans les convars de `server.cfg`, le débit de repli
  de 170 583 o/s demanderait 12,53 s pour 2 Mo. Le client signale
  `clipFailed` avant l'envoi de ce clip.
- **Qualité 720p.** L'heure et le HUD s'adaptent à la hauteur du canvas.
  Le lecteur prend la taille du WebM. Vérifier la lisibilité des textes et
  des photos d'armes en combat sur les deux postes.
- **Risque de rendu** : des joueurs signalent une image noire avec le rendu
  Enhanced et DLSS (discussion citizenfx/rfc #156). Non vérifié sur ce
  serveur : à tester en jeu avant de compter sur la vidéo.
- **Essais à deux joueurs non faits.** Le plantage signalé en attaque de zone,
  au moment du kill, n'est pas revérifié. Les essais à faire sont le chantier
  C25, étape 5 : deux joueurs s'entretuent en attaque et en redzone, sans
  plantage chez le tueur ni chez la victime.
- **Borne de réapparition** : `gf_redzone` relit `RemainingMs` pendant 30 s au
  plus après `RespawnDelay`, soit environ 33 s après le kill. Au-delà, la
  réapparition forcée ferme la lecture (`gf_core:spawned` sans `spectator`) : la
  victime ne rejoue pas sous la killcam. Un visionnage peut durer plus que cette
  borne (clip reçu jusqu'à `WaitMs`, puis `MaxWatchMs` de 30 s) : il est alors
  coupé à la réapparition, pas prolongé.
- Seuls les modes listés dans `Config.Modes` sont couverts. Pas de killcam si le
  tueur est absent (suicide, déconnexion), si son anneau est vide, ou si
  `Config.Enabled` est à `false`.

## Dépannage rapide

- Aucune killcam : vérifier `Config.Enabled`, `Config.Video.Enabled`, le mode
  dans `Config.Modes`, et que le tueur était connecté.
- La victime réapparaît sans vidéo : le tueur n'a pas envoyé le clip à temps
  (`clipFailed`, `WaitMs`). Lire le journal client du tueur avec
  `scripts/journal_client.py`.
- Écran d'attente qui reste affiché : il se ferme au plus tard à `WaitMs` + 3 s
  (15 s avec `WaitMs` à 12 s).
  Si la victime reste bloquée au-delà, c'est un défaut de la page NUI.
- Clip reçu en retard ou jamais : vérifier les deux convars `rateLimiter_latentEventFlood_*`
  de `server.cfg` (sans elles, le débit de repli, 170 583 o/s, ne fait pas tenir un
  clip typique dans `WaitMs`), puis `Config.Video.WaitMs` et `UploadBps`. Un seul
  morceau refusé abandonne tout le clip. Un envoi de 3,09 Mo réserve environ
  5,75 s à 682 333 o/s. Tenir compte des clips déjà dans la file.
- `latent event packet overflow` dans le journal du serveur : un client a dépassé la
  limite d'envoi latent de FXServer. Vérifier que `server.cfg` pose
  `rateLimiter_latentEventFlood_rate 600` et `_burst 800` hors commentaire, puis
  redémarrer : ces convars ne sont lues qu'à la création du limiteur. Ce n'est pas
  un réglage de `config.lua`.
- Victime qui réapparaît trop tôt ou trop tard : vérifier `Config.Video.MaxWatchMs`
  et l'envoi de `gf_killcam:viewing` (`false` à la fermeture). Une réapparition
  forcée par `gf_redzone`, vers 33 s, ferme la lecture : c'est voulu.
- Victime sans killcam alors qu'elle la veut : vérifier la préférence `killcam`
  dans Paramètres > AFFICHAGE du lobby. Une killcam coupée ne reçoit ni clip ni
  attente : c'est voulu.
- Si la liste ne s'ouvre pas, vérifier le droit `killcams` du fondateur.
  Un clip absent peut avoir expiré ou avoir été évincé par les plafonds
  de taille et de nombre. Un redémarrage de la ressource vide les archives.
- Les événements sont documentés dans
  [`evenements-serveur.md`](evenements-serveur.md), la place de la ressource
  dans [`architecture.md`](architecture.md), la décision dans
  [l'ADR 0012](adr/0012-killcam-video-pov.md) et
  [l'ADR 0026](adr/0026-killcam-binaire.md).
