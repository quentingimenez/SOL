# Panneau d'administration (`gf_admin`)

## Objectif

Offrir aux administrateurs un panneau à boutons pour consulter la liste des
joueurs, piloter les parties et accéder aux outils du serveur. Le client ne
décide jamais de ce qui compte : le serveur revérifie les droits sur chaque
action. Le détail du contrat réseau est dans
[les événements serveur](evenements-serveur.md) et l'ordre de démarrage dans
[l'architecture](architecture.md).

## Ouverture

Depuis l’accueil, **F10** propose la prise de service aux helpers et aux
grades supérieurs. Refuser laisse le joueur à l’accueil. Accepter hors file
le place dans l’instance staff. Sur la terrasse, **F10** ouvre le panneau.
**Sortir de service** demande confirmation et ramène le staff et ses invités
à l’accueil. Voir [le fonctionnement de la terrasse](zone-staff.md).

Les deux entrées passent par la même vérification serveur :

- par la touche **F10** ;
- par le menu Échap (voir [le menu pause](menu-pause.md)), groupe **ADMIN** >
  bouton **PANNEAU ADMIN**. Le callback NUI `openAdmin` est enregistré côté
  `gf_menu` : il répond `{ ok = false }` si la page n'est pas prête, sinon il
  ferme le menu, déclenche l'événement **client local** `gf_admin:open` et répond
  `{ ok = true }`.

L'entrée **ADMIN** du menu n'est visible que si le serveur indique que le joueur
a le droit `panneau` (helper et plus, voir « Rôles et bannissements » ci-dessous).
Cet état client ne sert qu'à l'affichage : il n'ouvre aucun accès par lui-même.
Un joueur sans rôle ne peut pas ouvrir le panneau.

## Onglets

Le panneau propose les onglets **JOUEURS**, **PARTIES** et **OUTILS**, puis
**SANCTIONS** et **JOURNAL** (visibles selon le rôle). La fiche joueur contient
le bloc de sanction : bannir (durée et raison), message privé et, pour le
fondateur, le rôle. Chaque bouton n'apparaît que si le serveur indique le droit
(`gf_admin:data`, champ `droits`) ; le serveur décide de chaque action dans tous
les cas, même si l'interface en propose une.

### JOUEURS

La liste des joueurs affiche, pour chacun : **id**, **nom**, **mode**, **équipe**
et **ping**. Les actions disponibles sur un joueur sont :

- donner une arme au **Casier** (commande `give`) ;
- changer son **mode** (`setmode`) ou son **équipe** (`setteam`). `setmode` vers
  une Redzone pleine est refusé, même pour un admin : il lit « Redzone pleine
  (100/100). » et le joueur visé ne bouge pas. Pour le faire entrer, libérer
  d'abord une place (`setmode <autre joueur> lobby`) ;
- **réinitialiser le personnage** (`resetchar`) ;
- **expulser** le joueur (`kick <uid> [raison...]`) : la raison est nettoyée, avec
  « aucune raison » par défaut ; impossible de s'expulser soi-même ;
- **téléporter l'admin près du joueur** (`goto <uid>`) ou **amener le joueur près
  de l'admin** (`bring <uid>`) : +1,5 m sur l'axe x. Ces deux commandes sont
  **en jeu seulement**. Hors convocation depuis l’accueil par un staff en service, elles exigent le **même monde** (routing bucket)
  que la cible — sinon le serveur répond « … est dans un autre mode : utilise
  d'abord setmode. » — et refusent de cibler l'admin lui-même. Dans le cas de
  `bring`, la cible est notifiée ;
- **soigner** le joueur (`heal <uid>`) : santé maximale si la cible n'est pas
  morte (le serveur émet `gf:healGranted` avant `gf_admin:heal`) ;
- **geler / dégeler** le joueur (`freeze <uid>`) : la commande bascule l'état et
  la cible est notifiée ; le gel est oublié à la déconnexion.

### PARTIES

Ces commandes de partie exigent le rôle fondateur en jeu.

- `startround` : lancer une manche ;
- `endmatch` : arrêter le match ;
- `nextzone` : passer à la zone d'attaque suivante ;
- `endgame` : terminer la partie Redzone ;
- `nextmap` : passer à la map suivante.

### OUTILS

- `editor` : éditeur de maps en jeu ;
- `maps` : liste des maps ;
- **DONNER UNE VOITURE** : choix d'un joueur connecté (ou « Moi ») et d'une
  voiture déclarée (dépôt et pack `carspack`, avec recherche) ; la voiture va au
  garage du joueur, visible dans l'onglet VOITURES du casier. Événement serveur
  `gf_admin:giveVehicle`. Elle remplace le menu du véhicule de base : la
  commande `/customveh` est retirée ;
- `announce <texte...>` : annonce à tous les joueurs (titre **ANNONCE**,
  8 secondes). Le texte est nettoyé et doit faire entre 1 et 120 caractères ;
  l'auteur et le texte sont journalisés côté serveur ;
- `killcams` : bouton **KILLCAMS**, qui ouvre la liste des killcams gardées
  10 minutes en mémoire (la vidéo de l'écran du tueur, avec HUD et heure). Le
  panneau se ferme pour laisser voir la liste et le lecteur. C'est la commande
  client de `gf_killcam`, sans argument ; le serveur revérifie les droits avant
  de répondre. Voir [`killcam.md`](killcam.md).

Chaque bouton exécute côté client la commande serveur existante au moyen de
`ExecuteCommand`. La source de la commande est l'administrateur : le serveur
revérifie ses droits avant de l'appliquer. Les actions ci-dessus sont enregistrées
côté serveur avec `RegisterCommand` et réservées aux admins : même si le client
affiche l'entrée, c'est bien le serveur qui décide de l'accès. La liste
des commandes et leurs effets sont décrits dans
[jouer.md](jouer.md#commandes-en-jeu).

### Vue du joueur

La commande `spectate <uid>` permet à un administrateur de regarder un joueur,
et `spectate` seule arrête la vue en cours. Elle est réservée aux
administrateurs et utilisable **en jeu seulement**. Depuis le panneau, l'action
`spectate` ferme le panneau (`GFAdminCommands.opensUi('spectate')`) pour rendre
la main au jeu.

Pendant la vue, l'administrateur suit la cible dans son monde (routing bucket)
et retrouve son monde d'origine à l'arrêt. Il est invisible et intouchable près
de la cible, qui n'est pas prévenue. La vue s'arrête automatiquement si la cible
quitte le serveur, avec le message « Le joueur a quitté le serveur : vue
arrêtée. ». Rejouer la même commande ou taper `spectate` seule arrête la vue.
Changer de cible arrête silencieusement la vue précédente puis démarre la
nouvelle.

La caméra suit le personnage réseau que le serveur a confirmé pour cette
visite. Une fermeture en retard ne peut pas interrompre la caméra suivante.
Une reconnexion exige une nouvelle commande. Une demande de service annulée
pendant la lecture des droits reste annulée. Si une panne du registre
retarde la fermeture de la caméra, le monde choisi par le nouveau mode
et la position du personnage qui vient de réapparaître restent prioritaires.

Au démarrage, une ligne d'action `spectate` avec la cible est journalisée ; elle
ne contient aucun identifiant (license, IP). Aucune ligne n'est ajoutée à
l'arrêt.

La vue utilise la caméra de spectateur du jeu, et non l'écran exact du joueur :
un menu de triche affiché seulement chez lui reste invisible. Pour voir l'écran
réel du joueur, utilisez la commande `screen` décrite ci-dessous.

### Écran en direct

Dans **F10 → Voir son écran**, choisissez la qualité. Le bouton **Quitter**
en haut à droite ferme le direct dès l'ouverture, même si la première image
n'est pas arrivée. La souris reste disponible dans la visionneuse. **F10**
rouvre le panneau pour changer de qualité ou de joueur. La cible conserve
ses commandes pendant toute la capture.

**Échap** ferme aussi la vue et arrête le partage du joueur. Un deuxième
appui ouvre le menu de pause en partie. La fermeture est immédiate, même
si le serveur n'a pas encore confirmé l'arrêt du flux.

La commande `screen <uid> [basse|moyenne|haute|ultra]` permet à un administrateur
de voir l'écran du joueur désigné, avec le préréglage de qualité choisi. Taper
`screen` seule arrête l'écran en cours. Elle est réservée aux administrateurs
et utilisable **en jeu seulement**, comme `spectate`. Un préréglage inconnu est
refusé avec le message « Qualité inconnue : basse, moyenne, haute ou ultra. ».

Le préréglage par défaut est `haute`. Les valeurs indiquent les cibles de
l'encodeur pour une connexion qui dispose du débit nécessaire.

| Préréglage | Largeur | Cadence visée | Débit vidéo |
|---|---|---|---|
| `basse` | 640 px | 15 i/s | 0,5 Mbit/s |
| `moyenne` | 960 px | 24 i/s | 1 Mbit/s |
| `haute` | 1 280 px | 30 i/s | 1,4 Mbit/s |
| `ultra` | 1 280 px | 30 i/s | 2 Mbit/s |

Relancer `screen` sur la même cible avec un autre préréglage change la qualité
de la capture **sans interrompre la vue en cours**. Taper `screen <même uid>`
sans préréglage arrête la vue. Changer de cible arrête silencieusement la vue
précédente avant de démarrer la nouvelle. La vue s'arrête automatiquement après
`Config.MaxSeconds` (600 secondes). Si le registre des visites devient
indisponible, le relais cesse et les arrêts en attente sont adressés aux
seules visites d’origine dès que leur présence est confirmée.

Le direct encode la texture du jeu en VP8. Le serveur fixe un débit de
montée qui laisse de la place à l'envoi simultané d'une killcam. Si les
accusés de réception tardent, Ultra réduit son débit jusqu'à celui de Haute
en conservant sa cadence. Le débit remonte quand la liaison se stabilise.
Une image clé trop grosse entraîne une baisse temporaire de résolution.
La capture revient à la largeur choisie après plusieurs clés assez légères.
En cas de retard, la visionneuse continue à afficher les images déjà prêtes
pendant qu'elle réordonne les lots. Si un lot manque, elle peut réclamer une
image clé. À la fermeture, elle ignore les derniers lots en vol.

Une barre d'informations est affichée sous l'image. Elle contient le nombre
d'images dessinées par seconde, la résolution, le préréglage, la vie, le kevlar,
l'arme, le chargeur et les munitions, le mode, le véhicule et la vitesse.
La capture ne voit pas le HUD NUI du joueur. Ses données sont
envoyées à part avec chaque lot et affichées par la visionneuse.

Ce qui apparaît dans l'image, ce sont les éléments que le jeu dessine dans son
rendu : le monde, les armes, les véhicules et le HUD dessiné par le jeu. Les
surcouches hors rendu du jeu, comme le HUD NUI, les menus ou les notifications
NUI, n'apparaissent pas. Une triche dessinée en surimpression hors du rendu
du jeu peut donc rester invisible.

**La cible n'est pas prévenue** et son image n'est ni enregistrée ni diffusée à
d'autres joueurs. Le contrat réseau de `gf_screen` est décrit dans
[les événements serveur](evenements-serveur.md).

## Rôles et bannissements

Les droits d'administration ne sont plus « tout ou rien ». Quatre niveaux, chacun
avec les droits des niveaux inférieurs :

- **helper** : voir la liste des joueurs, les bans et le journal ;
- **modérateur** : expulser, bannir, lever un ban posé par un modérateur, observer,
  voir l'écran, `goto`, `bring`, geler, message privé ;
- Un **admin** peut aussi lever tout ban et réinitialiser un personnage (`resetchar`).
- Le **fondateur** gère en plus les parties (`startround`, `endmatch`, `nextzone`,
  `endgame`, `nextmap`), les dons d’armes, de véhicules et de monnaies, les rôles,
  la purge du journal, les annonces, les soins, `setmode`, `setteam`, les cartes,
  les photos, les vidéos de killcam et la personnalisation du véhicule de base.

Le fondateur est défini sur la machine hôte (`ADMIN_IDENTIFIERS`, ACE
`sol.admin`), par l'un de ses identifiants (licence, Discord, Steam...). Il ne
reçoit jamais de rôle. Connecté, il ne peut être banni ni par nom ni par id. Un
ban posé sur lui hors ligne ne l'empêche pas d'entrer : la console écrit alors
« ban n°X ignoré : fondateur », sans identifiant. Les rôles helper, modérateur et admin sont donnés par le
fondateur (fiche joueur, ou `role <uid> <rôle>`) et stockés dans `gf_admin_roles`.
Ils ne donnent aucune ACE. Un retrait fait par le panneau ou la commande prend
effet tout de suite ; le rôle est lu en cache pendant 5 secondes au plus, et un
retrait fait directement en base prend effet à l'expiration de ce cache.

Les règles de cible : `mp` et `goto` n'ont pas de condition de rang (un
modérateur écrit à un collègue ou le rejoint). `setmode`, `setteam`, `soin`,
`resetchar` et `freeze` peuvent viser le fondateur lui-même (outils de test).
`screen` exige un rang inférieur, sauf entre deux fondateurs distincts.
Le reste (`kick`, `ban`, `spectate`, `bring`) exige un rang strictement
inférieur et ne vise jamais soi-même. La règle de chaque action est
dans `gf_core/droits.lua`, et la décision de `gf_core` (`Peut`). Voir
[l'ADR 0018](adr/0018-roles-et-bannissements.md).

Un ban empêche la connexion : le joueur voit la raison et la fin. Un ban se pose
sur les identifiants license, license2, fivem, discord et steam, jamais sur
l'adresse IP. Le contrôle attend au plus 4 secondes ; si la base est indisponible,
le joueur entre et la vérification est relancée. Un joueur banni déjà connecté
est expulsé tout de suite. Un joueur absent se banit par son nom exact.

## Sécurité

- Les droits sont revérifiés côté serveur sur `gf_admin:requestData`
  (`core:Peut(src, 'panneau')`) **et** sur chaque commande exécutée depuis le
  panneau, avec le droit précis de l'action et la cible, même si le client
  affiche déjà l'entrée. Les commandes d'action
  (`kick`, `goto`, `bring`, `heal`, `freeze`, `announce`, `spectate`, `screen`)
  sont enregistrées avec `RegisterCommand` côté serveur : **aucun nouveau
  message client → serveur** n'est ajouté pour ces commandes. En revanche,
  le serveur vérifie et relaie les lots `gf_screen:frame` du joueur à l'admin
  autorisé. Le protocole est documenté dans
  [les événements serveur](evenements-serveur.md).
- `gf_admin:requestData` reçoit le numéro de la demande d’ouverture ou
  d’actualisation. Le serveur identifie la visite, vérifie les droits et
  recopie ce numéro dans la réponse. Le client ignore toute réponse au
  panneau précédent, y compris les photos reçues après la fermeture.
- À service inchangé, le serveur traite **une demande par visite toutes les
  500 ms**. Si les paquets arrivent plus rapprochés, il garde la dernière
  demande pour la fin du délai et vérifie à nouveau la visite et les droits.
- La réponse `gf_admin:data` contient la liste des joueurs (UID public, nom, mode,
  équipe, ping) et le catalogue d'armes. **Aucune donnée d'identification** —
  licence, IP, Steam, Discord — n'est affichée ni transmise.
- Sans rôle staff, F10 reste silencieux et le serveur ne transmet aucune donnée.
- L'événement d'ouverture `gf_admin:open` est un événement **client local** : il
  ne traverse pas le réseau et ne modifie aucun droit.

## Journal des actions

Chaque action d'administration réussie est enregistrée dans la table MariaDB
`gf_admin_log`, créée par la migration `0005` de `gf_db`. Le journal répond aux
questions qui, quoi, sur qui et quand. `id` est une clé primaire auto-incrémentée
(`BIGINT UNSIGNED`) ; `created_at` est l'horodatage de l'action, avec
`CURRENT_TIMESTAMP` comme valeur par défaut, et un index accélère les
consultations triées par date. `admin_name` (`VARCHAR(64)`, obligatoire) donne
le nom de l'administrateur et `admin_identifier` (`VARCHAR(64)`, nullable) son
identifiant lorsqu'il est connu. `action` (`VARCHAR(32)`, obligatoire) nomme la
commande exécutée. `target_name` (`VARCHAR(64)`, nullable) et
`target_identifier` (`VARCHAR(64)`, nullable) désignent le joueur concerné
quand il y en a un ; pour une map ou un véhicule, le kind, l'id ou le modèle
sont précisés dans `details` (`VARCHAR(255)`, nullable), qui contient les
informations complémentaires de l'action.

La migration 0019 ajoute une clé de reprise unique à chaque nouvelle ligne.
Une réponse SQL perdue permet de rejouer l'envoi sans dupliquer l'action.
La purge attend la fin des écritures et ajoute sa propre trace dans la même
transaction. Les actions arrivées entre-temps attendent en mémoire.

Les actions journalisées sont aussi `ban`, `unban`, `role`, `mp` (avec son texte),
`trefles` (commande comprise), `coins`, `photo` (prise manuelle) et `journal_efface`. Une
action refusée n'est pas journalisée. Pendant une panne de la base, les lignes
attendent en mémoire (200 au plus) et partent au retour de la base. Les actions
journalisées sont `setmode`, `setteam`, `startround`, `endmatch`,
`nextzone`, `endgame`, `nextmap`, `give`, `admin_give`, `resetchar`, `kick`,
`goto`, `bring`, `heal`, `freeze`, `announce`, `spectate`, `screen`, `map_save`,
`map_enable`, `map_delete` et `vehicle_custom`. L'écriture a lieu **uniquement
après le succès** de l'action : un refus ou un échec n'ajoute aucune ligne. Elle
est asynchrone et ne se fait que si `gf_db` est démarrée et prête
(`exports.gf_db:Pret()` renvoie vrai). Chaque action produit également une courte
ligne dans la console du serveur, **sans identifiant** : aucune licence ni
adresse IP n'y figure.

La commande `journal [page]` (helper et plus) affiche le journal sans identifiant,
par pages de 15 lignes. `journal effacer` (fondateur seul) efface tout le journal
et laisse une ligne `journal_efface` avec le nombre de lignes effacées. Pour une
lecture SQL sur la base `sol` :

```sql
SELECT created_at, admin_name, action, target_name, details
FROM gf_admin_log
ORDER BY created_at DESC
LIMIT 100;
```

## Limites connues

La vue du joueur utilise la caméra de spectateur du jeu : elle ne capture pas
l'écran exact du joueur.

## Comment tester

1. En tant qu'admin, vérifier que l'entrée **ADMIN** apparaît dans le menu Échap
   et que le bouton **PANNEAU ADMIN** ouvre le panneau. Ouvrir aussi le panneau
   directement avec **F10**.
2. Comme non-admin, vérifier que l'entrée **ADMIN** n'apparaît pas et qu'un faux
   `isAdmin` côté client n'ouvre rien.
3. Vérifier que F10 reste sans effet pour un joueur sans rôle et propose
   la prise de service au staff à l’accueil. Vérifier que le serveur contrôle
   encore le rôle à la confirmation et les droits de chaque commande.
4. Contrôler la surface réseau avec `python -m unittest discover -s tests -v`
   (contrat d'événements) et le dépôt avec `bash scripts/verifier-docker.sh`.
5. Les commandes de test existantes sont décrites dans
   [jouer.md](jouer.md#commandes-en-jeu) et la procédure de test local dans
   [`debug-test.md`](debug-test.md).

## Panneau : sanctions, messages et journal

- **Fiche joueur** : BANNIR (nombre et unité minutes, heures, jours ou définitif,
  raison facultative), MESSAGE PRIVÉ (160 caractères), et RÔLE (fondateur seul).
  Le rôle actuel s'affiche à côté du joueur dans la liste.
- **Onglet SANCTIONS** (helper et plus) : liste paginée des bans (joueur, raison,
  auteur, début, fin ou définitif, levé par qui). LEVER n'apparaît que si le rôle
  le permet. BANNIR UN JOUEUR ABSENT accepte le nom exact
  (espaces permis) ou `#` suivi de l'UID public de la fiche.
- **Onglet JOURNAL** (helper et plus) : liste paginée, sans identifiant.
  EFFACER LE JOURNAL (fondateur) demande deux clics, et laisse une trace.
- Chaque événement de la NUI est revérifié par le serveur (type, plage, taille,
  débit d'une seconde) avant toute action, et n'émet aucun identifiant
  (license, discord, steam) vers l'interface. Voir [les événements serveur](evenements-serveur.md).
- Un ban hors ligne par nom expulse le joueur s'il est connecté sous ce nom ; le
  ban garde alors tous ses identifiants (license, discord, steam...). La recherche consulte
  `gf_stats_players`. La fiche rassemble l'historique du compte Cfx.re et
  celui de l'ancienne licence liée dans `gf_comptes`.
- La date du journal est lue en secondes Unix (`UNIX_TIMESTAMP`) et affichée
  `JJ/MM/AAAA HH:MM`. La liste des joueurs lit les rôles en une seule requête.
- Les flèches gauche et droite parcourent les seuls onglets visibles.
- Les textes saisis sont coupés par caractères UTF-8 (80 pour la raison, 64 pour
  un nom, 160 pour un message, 255 pour les détails du journal) sans casser un
  caractère.

## Limites connues

- Une liste de 15 lignes tient dans l'onglet ; au-delà, on passe à la page suivante.
- Le contournement Discord reste réservé au fondateur (ACE), comme avant.
