# Jouer : modes, commandes et éditeur de maps

Ce que voit et fait un joueur ou un administrateur une fois connecté : règles
des deux modes, interface, commandes de la console F8 et éditeur de maps.
Pour installer le serveur : [installation.md](installation.md). Pour les
accès (ports, journaux, console, base de données) et le déroulé de débogage
et de test : [debug-test.md](debug-test.md).

## Modes de jeu

- **Attaque de zone** (`/attack`) : 2 équipes. L'une attaque une zone (en rouge), l'autre la défend.
  Chaque manche se déroule en 3 temps :
  1. **Choix des armes (10 s)** : les attaquants apparaissent **dans leur voiture**, garées
     côte à côte en rangées de 3, les défenseurs **à pied**, en groupe serré dans la zone ;
     tout le monde est gelé et choisit
     **2 armes** parmi celles qu'il possède (plus tard : armes customisées gagnées dans des caisses).
  2. **Placement (15 s)** : on peut rouler ; les défenseurs se placent, la zone est **fermée aux
     attaquants**.
  3. **Combat** : la zone s'ouvre. Les voitures des attaquants restent, on peut en descendre
     et y remonter.
     Pas de réapparition : **la dernière équipe en vie gagne**. Un joueur mort regarde ses
     **alliés** (clic gauche / clic droit pour changer). Temps écoulé = victoire de la défense.

  À la fin de chaque manche, chacun voit **MANCHE GAGNÉE** ou **MANCHE PERDUE** pendant quelques
  secondes, puis les camps s'inversent (annonce **CHANGEMENT DE CAMP**). La première équipe à
  **2 manches gagnées** remporte le match (**VICTOIRE** / **DÉFAITE**).
  **Vie et soins** (attaquants et défenseurs) : chaque manche commence avec **100 PV + 100 de
  kevlar**, **2 bandages** (touche **3**, +50 PV) et **2 kevlars** (touche **4**, +50 de kevlar).
  Utiliser un objet prend quelques secondes (animation, on peut marcher mais pas tirer).
  Chaque kill sur un ennemi rapporte **1 kevlar** (2 kevlars au maximum : un kill à 2 n'en rapporte pas).
  Les quantités s'affichent sous les barres de vie, avec la touche à utiliser.
- **Redzone** (`/redzone`) : chacun pour soi. Une seule partie à la fois (10 min), **100 joueurs au
  plus** ; pleine, le lobby affiche **PLEINE** et l'on attend qu'une place se libère. Une escouade
  entre entière ou pas du tout.
  On apparaît **à pied** près de la zone, on va au **point véhicule** (marqueur bleu) et on
  appuie sur **E** pour monter dans sa voiture, on roule jusqu'à la zone rouge, on appuie sur
  **F** : la voiture disparaît et on se bat. On ne peut tirer et être touché **que dans la zone**.
  À la mort, retour au point d'apparition, à pied.
  À la fin de la partie : podium, puis nouvelle partie sur la map suivante.

Les véhicules ne se percutent pas entre eux (pas de « pit »), seuls les piétons peuvent être renversés.

Chaque mode a son propre « monde » (routing bucket) : les joueurs du lobby, de
l'Attaque et de la Redzone ne se voient pas. Le score et les victoires sont décidés
**uniquement par le serveur** ; les tirs sur coéquipiers ou joueurs protégés sont annulés
côté serveur.

## Véhicules et photos des menus

Les anciens choix de véhicule de base non versionnés sont ignorés, les personnalisations restent disponibles.
Le véhicule de base (attaquants et point véhicule de la Redzone) est le **Bison HF** en noir
intégral (ressource `gf_vehicles`, `Config.DefaultModel` et `Config.DefaultCustom`). La commande admin
`/customveh` est retirée : le panneau F10 (onglet OUTILS, **DONNER UNE VOITURE**) range une voiture
au garage d'un joueur, visible dans l'onglet **VOITURES** du casier. Chaque joueur y a le Bison HF
(voiture d'origine) et peut **ÉQUIPER** une de ses voitures : elle remplace le véhicule de base pour
lui en redzone et en attaque.

**Photos des menus** : **automatiques**. Quand un admin arrive au lobby, son jeu photographie les
modèles qui n'ont pas encore de photo (écran « Préparation des photos des menus… » quelques
secondes, jamais pendant une partie) : chaque objet est posé dans un studio (fond vert détouré),
photographié à partir de son modèle 3D et enregistré dans `gf_thumbs/thumbs/<famille>/<id>.png`.
Pour refaire une photo à la main : **`/thumbs vehicles [modèle]`** (ou `/thumbs weapons`). Les menus (onglet
**Véhicule**…) affichent ces photos ; le même mécanisme servira aux armes et aux tenues.

**Ajouter un véhicule** : `py scripts/ajouter_vehicule.py <dossier du pack ou dlc.rpf> --nom "Nom"`
copie, nettoie et déclare tout ; sa photo se prend toute seule quand un admin arrive au lobby. Guide complet
(et ajout d'une nouvelle famille de photos) : [ajouter-un-modele.md](ajouter-un-modele.md).

## Interface en jeu

Sur tous les modes : en bas au centre, un gros chiffre de **vie** (« + VIE », barre blanche en
segments) et de **kevlar** (bouclier, barre bleue) ; sous 25, la vie passe en rouge. En bas à
droite, le **HUD des armes** : l'arme en main dans un grand cercle (image, chargeur « 30 / ∞ », nom),
l'autre arme dans un petit cercle, avec la touche 1 ou 2. Munitions illimitées : il faut juste
recharger. Les barres vie/armure de GTA sous la minimap sont masquées. Chiffre de dégâts + son à
chaque touche, son de kill, messages **DOUBLÉ / TRIPLÉ / QUADRUPLÉ / QUINTUPLÉ…** et kill feed propre
au mode (en haut à droite).

## Personnaliser une arme à l’accueil

Dans **Inventaire → Armes**, choisis le coloris puis **Accessoires** sous
l’arme. L’aperçu sur la Maze Bank utilise un double de ton personnage.
**Retour** ou **Échap** annule les changements. **Enregistrer** les conserve
et rend la main au lobby. Les fusils d’assaut compatibles proposent le
chargeur de 60 balles. Sun Chaser, Sun Chaser Easter et Winter Drum rouge
ont un tambour de 24 cartouches.

## Lobby et personnage

À sa première connexion, le joueur compose son personnage (visage, cheveux,
tenue, accessoires et tatouages) puis arrive dans un **lobby statique** : caméra
fixe, personnage visible, escouade de 4 joueurs maximum avec invitations, barre
de modes et bouton **Jouer**. L'onglet **Personnage** rouvre l'éditeur
d'apparence ; l'onglet **Armes** reste réservé aux prochaines versions. Le détail
de l'interface, du protocole NUI et des règles d'escouade est dans
[lobby.md](lobby.md).

## Armes et casier

Les administrateurs utilisent `/armes` en partie pour ajouter une arme à leur
Casier. Le menu Échap permet ensuite d'équiper les armes possédées dans les
emplacements 1 et 2. Le choix est enregistré par joueur et utilisé au prochain
spawn en Redzone ou par défaut au choix des armes en Attaque. Les photos
manquantes sont créées à l'arrivée d'un admin au lobby.

## Commandes en jeu

Le chat est retiré : les commandes se tapent dans la console F8, sans barre oblique.

| Commande | Qui | Effet |
|---|---|---|
| `lobby` | tous | retour au lobby |
| `attack` | tous | ramène au lobby pour lancer la recherche d’Attaque de zone |
| `redzone` | tous | rejoindre la Redzone (refusé si elle est pleine : « Redzone pleine (100/100). ») |
| `pos` | tous | affiche ta position (pour créer de nouvelles zones) |
| `lobbyui` | tous | réaffiche l'interface du lobby si elle a disparu |
| touche **TAB** (maintenue) | tous | classement |
| touches **1** et **2** | tous | sortir l'arme choisie en 1re / 2e position (la roue des armes de GTA est désactivée) |
| touche **Échap** | tous | ouvre le menu pause SOL PVP (profil, règlement, Discord, quitter) à la place du menu natif |
| touche **F10** | helper et plus | ouvre le panneau d'administration (aussi depuis le menu Échap) ; les actions y sont revérifiées par le serveur |
| `startround` | admin | force le lancement : fait entrer l'admin et toute la file du lobby (escouades entières, sans seuil, dans la limite des places), puis lance la manche (possible en solo) |
| `endmatch` | admin | arrête le match, scores à zéro |
| `nextzone` | admin | zone d'attaque suivante (hors match) |
| `setteam [id] [A\|B]` | fondateur | change l'équipe d'un joueur |
| `endgame` | admin | termine la partie Redzone en cours (podium puis map suivante) |
| `nextmap` | admin | relance une partie Redzone sur la map suivante |
| `setmode [id] [lobby\|attack\|redzone]` | fondateur | déplace un joueur ; refusé vers une Redzone pleine, comme pour un joueur ([ADR 0016](adr/0016-redzone-100-places.md)) |
| `whoami` | tous | affiche ton rôle (fondateur, helper, modérateur, admin ou joueur) et tes identifiants à mettre dans ADMIN_IDENTIFIERS |
| `editor` ou `maps` | fondateur | éditeur et liste des maps (voir ci-dessous) |
| `resetchar [id]` | admin | efface le personnage d'un joueur pour retester la création |
| `give [id] [arme]` | fondateur | ajoute une arme du catalogue (ex. `carbine`) au Casier d'un joueur ; aussi depuis la console serveur |
| `kick <id> [raison...]` | modérateur | expulse un joueur ; raison nettoyée (défaut « aucune raison »), pas de soi-même |
| `goto <id>` | modérateur | en jeu seulement : téléporte l'admin à +1,5 m sur x de la cible ; même mode requis (sinon utilise d'abord `setmode`) ; pas de soi-même |
| `bring <id>` | modérateur | en jeu seulement : amène la cible à +1,5 m sur x de l'admin ; même mode requis, cible notifiée ; pas de soi-même |
| `heal <id>` | fondateur | soigne la cible (santé maximale si elle n'est pas morte) ; émet `gf:healGranted` avant `gf_admin:heal` |
| `freeze <id>` | modérateur | bascule gel/dégel de la cible, notifiée ; le gel est oublié à la déconnexion |
| `spectate [id]` | modérateur | en jeu seulement : `spectate [id]` regarde le joueur, `spectate` seul arrête ; même monde, cible non prévenue, arrêt automatique si elle part |
| `screen [id]` | modérateur | en jeu seulement : `screen <id>` regarde l'écran réel du joueur (2 à 5 images/s), `screen` seul arrête ; cible non prévenue, arrêt automatique après 10 min |
| `killcams` | fondateur | en jeu seulement : ouvre la liste des killcams gardées 10 minutes en mémoire (vidéo de l'écran du tueur) ; même action que le bouton KILLCAMS du panneau F10, onglet OUTILS |
| `announce <texte...>` | fondateur | annonce à tous (titre ANNONCE, 8 s) ; texte nettoyé de 1 à 120 caractères, auteur et texte journalisés |
| `ban <id> <durée> [raison]` | modérateur | bannit un joueur connecté (expulsé tout de suite) ; durée `30m`, `2h`, `7j` ou `perm` (1 minute à 3650 jours) ; pas de rôle égal ou supérieur, pas de soi-même ; l'adresse IP n'est jamais retenue |
| `banhors <nom exact> <durée> [raison]` | modérateur | bannit un joueur absent, retrouvé par son nom dans la base ; refusé si le nom est ambigu |
| `unban <numéro>` | modérateur | lève un ban : un modérateur ne lève que les bans posés par un modérateur ; l'admin et le fondateur lèvent tout |
| `bans [page]` | helper | liste les bans (numéro, nom, fin, auteur), sans identifiant |
| `mp <id> <texte>` | modérateur | message privé à un joueur en jeu, 160 caractères au plus, un envoi toutes les 3 s ; le texte est journalisé |
| `role <id> <helper\|moderateur\|admin\|aucun>` | fondateur | donne ou retire un rôle d'administration, pris en compte tout de suite |
| `journal [page]` | helper | journal des actions d'administration, sans identifiant ; `journal effacer` (fondateur) efface tout et laisse une trace |
| touche **E** en Redzone | tous | prendre son véhicule sur un point véhicule |
| touche **F** en Redzone | tous | sortir du véhicule (il disparaît) |

En Attaque de zone, les voitures restent utilisables pendant la manche, même après la mort du conducteur. À la fin de chaque manche, le serveur retire tous les véhicules de la partie avant le changement de camp.

> **Recherche** : un chef d’escouade la lance depuis le lobby (Attaque de zone puis JOUER) ; tous les joueurs du lobby qui ont un personnage y sont inscrits. Le match démarre à 20 joueurs et en prend 30 au plus (`Config.Matchmaking` de `gf_lobby`, voir [lobby.md](lobby.md)). Si un match est déjà en cours, la file attend sa fin. Les participants reviennent au lobby à la fin du match.
>
> Les joueurs inscrits dans la file votent pour la carte du prochain match : la plus votée est jouée, une égalité se départage au hasard et, sans vote, la rotation actuelle s’applique.

Le combat commence avec 3 minutes au chrono. Il se met en pause tant qu’au moins un attaquant vivant se trouve dans la zone et reprend lorsque le dernier en sort. À zéro, la défense gagne la manche. Sans réglage, la pause n’a pas de limite. Le réglage `Config.MaxPauseEnabled` de `gf_attack` (désactivé par défaut) limite la pause totale à `Config.MaxPauseTime` secondes par manche : au-delà, le chrono repart.

> **Tester seul** : tape `/startround` en tant qu'admin, avec une file de lobby vide pour rester seul. Comme l'autre équipe est vide,
> la manche se termine au chrono et le point revient à ton équipe (mode test). En attaque, sors de la zone pour laisser le chrono défiler.

## Créer des maps en jeu (`/editor`)

Les maps (redzones et zones d'attaque) se créent **en jeu** avec l'éditeur `/editor`.

Tape `/editor` (admin). Tu passes au lobby et un panneau s'ouvre à gauche avec deux onglets :
**Redzone** et **Attaque de zone**. Choisis « + Nouvelle… » ou « Modifier » sur une map existante.

La caméra passe en **vue du ciel** :
- **Z Q S D** (ou W A S D) : déplacer la caméra, **Maj** pour aller plus vite ; le déplacement suit
  l'orientation de la vue
- **Molette** : zoomer / dézoomer
- **Molette maintenue + glisser** : tourner la vue (gauche / droite) et l'incliner (haut / bas),
  de la vue du dessus jusqu'à une vue oblique
- Panneau **Angle de vue** : **↺ Gauche** / **Droite ↻** (45°), **Incliner** / **Redresser** (15°),
  **Vue du dessus** pour revenir à la vue verticale orientée nord ; chaque nouvelle édition repart de la vue du dessus
- **Clic gauche** : placer · **Clic droit** : retirer le dernier élément

**Redzone** (4 étapes)
1. *Cercle* : clic pour placer le centre ; taille avec le curseur ou **Maj + molette**.
2. *Points d'apparition* (vert) : clic pour chaque point où les joueurs apparaissent **à pied**
   (en dehors du cercle).
3. *Points véhicule* (bleu) : clic pour chaque point où l'on prend sa voiture avec **E**,
   près des points d'apparition. Les voitures sont automatiquement tournées vers la zone.
4. *Nom* puis **Enregistrer**.

**Attaque de zone** (4 étapes)
1. *Délimitation* : clic pour chaque coin de la zone, dans l'ordre. Clique sur le premier point
   (jaune) ou sur « Fermer la zone » pour la refermer.
2. *Départ des attaquants* : un clic, en dehors de la zone.
3. *Départ des défenseurs* : un clic, à l'intérieur de la zone.
4. *Nom* puis **Enregistrer**.

Les maps sont sauvegardées dans `server-data/resources/[sol]/gf_maps/data/maps.json`
(pense à le sauvegarder !). Une nouvelle map est utilisée à la **prochaine partie / prochain match**.
Tant qu'aucune map n'est cochée pour un mode, les zones de secours des `config_serveur.lua` sont utilisées.

**Maps en jeu / retirées** : dans la liste (`/maps`), chaque map a une **case à cocher**.
Cochée = la map est jouée (et sera proposée au vote plus tard). Décochée = elle reste
sauvegardée mais n'est plus jouée. Le changement compte à partir de la prochaine partie.

## Domination sur Nuketown

Choisir Domination puis Jouer. Dès 12 joueurs, accepter avec Espace et voter
pendant 10 secondes. Jusqu’à 20 joueurs peuvent rejoindre la confirmation.
Pour un essai staff, entrer dans cette file puis taper `/startround`.

Rester 5 secondes dans un cercle pour le prendre. Les adversaires présents
ensemble suspendent la capture. Un drapeau rapporte 1 point toutes les 5 secondes à
son propriétaire. À égalité à 200, le premier avantage départage les équipes.
Le bleu désigne toujours les alliés. Le casier du menu Échap change les armes
sur place. Après une mort, retour au fond du camp A ou C en 2 secondes, hors chargement.
Si un camp est envahi, les deux équipes peuvent échanger leurs côtés de réapparition
sans déplacer les joueurs vivants ni changer la propriété des drapeaux.
Le match terminé, retour à l’accueil sans réinscription.
