# Mesures des modes et des ressources

## Ce que mesurent les essais

Le moniteur `resmon` mesure les ressources du client FiveM. Pour mesurer la
charge de FXServer, il faut aussi observer le serveur, les parties actives et
les messages envoyés. Les scénarios ci-dessous rejouent les scripts du dépôt
avec des joueurs, une horloge ou un navigateur simulés. Ils comptent du travail
évité. Ils ne donnent ni le nombre de joueurs supportés ni un gain de FPS.

La référence initiale du 22 décembre 2026 est `fd54915c`. Les essais de
Domination et du viseur ont été repris sur `4a4e5b76`, qui ajoute la rotation
des camps et les repères HTML. La comparaison porte sur
les mêmes entrées, avec les mêmes distances, délais de réapparition, règles de
score, touches et contrôles d'accès. Les temps de calcul sur un poste varient
avec sa charge. Les tests de la [suite](tests.md) vérifient surtout les
résultats, l'ordre des événements et les nombres d'opérations.

## Coût par mode

| Situation rejouée | Avant | Après | Contrôle associé |
|---|---:|---:|---|
| Domination, deux instances de 20 joueurs, 60 s stables après le départ | 9 600 envois | 2 400 envois | `domination_server_test.lua` |
| Domination, une image avec les trois drapeaux hors champ | 18 dessins | 0 dessin | `performance_image_test.lua` vérifie aussi les 18 dessins dans le champ et les sommets des deux faces |
| Attaque, quatre pans de mur hors champ | 16 triangles | 0 triangle | `attack_performance_client_test.lua` couvre la pente, les bords et la sortie en véhicule |
| Attaque, spectateur sans clic pendant 60 images | 60 tris | 0 tri | Même test avec changement de cible, de camp et disparition du dernier allié |
| Attaque, deux parties simultanées de 20 joueurs pendant le choix des armes | 40 constructions de HUD | 4 constructions, 40 destinataires | `attack_performance_server_test.lua` vérifie aussi le badge des éliminés pendant le combat |
| Redzone, 48 joueurs, tireur hors zone sur une image | 47 positions distantes et 48 vitesses | 0 position distante, 0 vitesse | `performance_redzone_test.lua` contrôle également le retour dans la zone |
| Redzone, 100 joueurs après le premier classement, 60 s sans changement | 60 tris | 0 tri | `redzone_scoreboard_test.lua` couvre aussi les morts, les départs et les égalités. À éliminations et morts égales, l’ordre d’inscription reste stable même si les sessions rouvrent en sens inverse. |
| Lobby, 30 états inchangés dans le créateur | 30 placements | 0 placement supplémentaire | `lobby_scene_test.lua` vérifie les transitions et la conservation de la saisie |
| Lobby, 30 recherches dans un casier de 100 armes regroupées en 99 cartes | 1 980 cartes créées | 0 nouvelle carte | `lobby_inventaire.test.js` vérifie aussi le changement de couleur, les filtres et le garage |

En Domination le calcul reste à un pas de 250 ms. À chaque changement de
drapeau, de contestation, de score ou de résultat, tous les participants de la
partie reçoivent le nouvel état. Les entrées et sorties de zone et les délais
de retour sont propres à chaque joueur. Le décompte, qui continue de diminuer
après le départ, assure un rappel chaque seconde. Le test fait aussi expirer
une réservation inutilisée avant de réaffecter le joueur à une autre partie.
Si les camps changent au moment d'une réapparition, le joueur rejoint sa
nouvelle base. La victoire annule les réapparitions prévues au même instant.

Sur 600 images à projection constante, le client n'envoie aucun message
supplémentaire de position des drapeaux. Le rappel d'état de chaque seconde
contient les coordonnées afin qu'une page rechargée retrouve les repères.
Le HUD recalcule leur opacité si la fenêtre change de taille. Le blocage du
saut près de la clôture reste appliqué à chaque image, même à l'arrêt.

### Comparaison dans FXServer

Une sonde temporaire sur le serveur de développement a exécuté le script de
`4a4e5b76` et le script courant avec les mêmes personnages simulés. Pour chaque
destinataire, elle conserve le dernier message MessagePack décodé. Elle compare
tous ses champs après chaque pas de 250 ms, y compris les pas sans émission.
Les 20 000 états observés concordent, soit 40 joueurs sur 500 pas dont les 20
premiers correspondent à la préparation des deux matchs.

| Minute simulée après préparation | Envois avant → après | Octets des états avant → après | Réduction du volume |
|---|---:|---:|---:|
| Positions de départ, scores stables | 9 600 → 2 400 | 1 252 360 → 313 120 | 75,0 % |
| Mouvements, contestations et morts fréquentes | 9 600 → 9 581 | 1 403 871 → 1 401 358 | 0,18 % |

Ces tailles mesurent `msgpack.pack(data)` hors enveloppe et transport. Dans
la seconde minute, au pas `i` de 1 à 240, le joueur `j` de 1 à 40 rejoint
le drapeau `1 + j % 3` si `(i + 17*j) % 121 < 20`, sinon sa position initiale.
Une mort est simulée si `(i + 9*j) % 43 == 1`. Quand le jeu change à chaque
pas, les envois restent nécessaires. Le même essai serveur a vérifié douze
allers-retours Base64 de 1 à 130 496 octets dans le runtime Lua de FXServer.

### Trois modes et 48 joueurs simulés

Le scénario `tests/lua/performance_modes_test.lua` réunit 20 joueurs en
Attaque, deux parties de 12 en Domination et 4 joueurs en Redzone, avec
`gf_core` et `gf_audit`. Sur une minute stable, les envois de Domination
passent de 5 760 à 1 440. Les 1 440 mises à jour du HUD des autres modes
sont conservées. Chaque joueur reçoit 60 rappels dans cette minute.

Cet essai a révélé un défaut de transmission des tirs présent sur `fd54915c`.
Le [relais Lua](pieges-fivem.md#7-exports-entre-ressources) consommait
l'identifiant du tireur comme receveur de l'export. Le mode recevait
uniquement l'identifiant de la victime. En Domination, le noyau refusait
alors un tir entre adversaires. En Redzone, une erreur de lecture pouvait
laisser passer un tir interdit et déplacer le crédit d'une élimination.

La version `4a4e5b76` a également corrigé l'appel. Le registre conserve
le passage des deux identifiants dans l'ordre attendu.
Il réutilise la même fonction d'appel et retrouve l'export pour chaque
cible soumise à la règle du mode. Il tient ainsi compte des redémarrages
de ressources. Les règles de dégâts et le traitement des erreurs restent
configurés comme avant.

Une sonde temporaire a rejoué le scénario sur FXServer sans client connecté.
Les personnages et l'horloge étaient simulés, les règles de dégâts passaient
par le relais réel de Cfx. Les 3 284 vérifications ont réussi. Les cinq
appels de Domination et les cinq de Redzone ont tous transmis les deux
identifiants. Attaque contrôle les protections et les équipes sans export
de dégâts. Le test vérifie les quatre tueurs, les refus entre parties et
les 48 destinataires du fil des éliminations.

Depuis le passage au compte Cfx, le banc Lua vérifie aussi pour chaque
victime et chaque tireur le compte, le jeton et l’absence du numéro de
connexion dans le crédit de partie. Le total du banc atteint 3 308 contrôles.
La mesure sur FXServer ci-dessus reste celle de la version précédente.

### Identification des victimes

Sur un impact dont la seule cible figure à la fois dans `hitGlobalId` et
`hitGlobalIds`, `Victimes.collecter` passe de 784 à 72 octets alloués
en moyenne. La mesure porte uniquement sur cette fonction en Lua 5.4 dans
l'image de vérification, avec les natives simulées et le ramasse-miettes
suspendu. Le test `victimes_test.lua` répète 4 096 fois la même entrée
et exige une nouvelle résolution du personnage à chaque tir. Les références
des cinq fonctions sont conservées. Seule une deuxième cible distincte
nécessite une table de dédoublonnage.

Une comparaison avec la référence sur 50 000 entrées générées, dont des
doublons, listes trouées, valeurs invalides et entités disparues, a donné
les mêmes victimes dans le même ordre, motifs de refus, nombres d'entités
et indicateurs de cible inconnue. Le nombre de résolutions est inchangé.

## Fonctions communes

| Ressource | Travail évité et invariant à contrôler |
|---|---|
| `gf_core` | Un parcours des joueurs actifs pour les protections et l'anti-écrasement. Les règles de tir sont reconstruites à l'attribution des armes. Le HUD évite 60 encodages JSON sur 60 relevés stables. Le fil d'élimination lit 20 instances au lieu de 40 pour 20 joueurs et respecte le monde 0. |
| `gf_inventory` | Le catalogue admin de 300 armes demande une seule liste de droits. Le tri est invalidé après une nouvelle attribution, y compris un coloris. Les deux emplacements et les accessoires restent validés côté serveur. |
| `gf_ui` | Après chargement des photos, 100 changements de munitions ne relisent plus l'état de la ressource. Un seul contrôle de survol reste actif après 100 passages rapides entre les cartes du lobby, du menu, de l'administration ou de la sélection. |
| `gf_menu` | Le viseur HTML de `4a4e5b76` conserve ses 18 formes avec un seul message sur 60 images stables. Le réticule GTA reste masqué à chaque image. Sur 30 clics en 290 ms, le casier émet deux demandes et conserve la réponse pendant la lecture des photos. |
| `gf_admin` | Sur 65 joueurs, les étiquettes passent de 2 144 à 65 lectures d'identifiant. Les droits, les noms et la visibilité restent contrôlés. |
| `gf_maps` | L'éditeur évite les publications identiques du catalogue et les déplacements de caméra inchangés. Le contour est redessiné dès son retour dans le champ. |
| `gf_screen` | L'encodage et le décodage Base64 traitent 256 groupes par bloc. Une seconde simulée du direct Ultra passe de 83 338 à 327 morceaux intermédiaires dans chaque sens. Débit, contrôle des paquets et format restent identiques. |
| `gf_killcam` | Sur 100 photos connues, deux armes affichées entraînent deux demandes de décodage. Sans arme il n'y en a aucune. Le catalogue des URL reste disponible jusqu'au remplacement ou à la fermeture. Le cache est limité à 32 images décodées. Le muxeur WebM ne trie que les entrées désordonnées. |
| `gf_thumbs` | Chaque appel lit l'index au plus une fois. Les demandes simultanées réutilisent les photos déjà reçues. Le test de 199 photos vérifie une lecture à froid, puis aucune à chaud, avec la taille et la cadence des lots existantes. |
| `gf_vehicles` | Les métadonnées des modèles sont lues au démarrage. Dix personnalisations du banc passent de 44 à 4 lectures de modèles. Le véhicule concerné garde sa nouvelle version et sa photo. |
| `gf_weapons` | Les doublons sont éliminés avant les appels natifs sur le catalogue. Les fichiers d’origine sont préservés. |
| `gf_loadscreen` | La progression et les couleurs déjà déterminées sont réutilisées. Les particules continuent de bouger. |
| `gf_stats` | Le classement réutilise le rang déjà obtenu. Un achat d'arme évite la requête du garage, et les tirages d'une même caisse réutilisent leurs poids. |
| `gf_pass` | Les récompenses sont indexées par niveau et la progression est calculée sans relire toute la liste à chaque palier. Le test vérifie l'ordre des remises et les reprises. |
| `gf_audit` | Les observations d'une même passe partagent leurs lectures de personnage, d'état et de véhicule. La fréquence des contrôles et les seuils restent identiques. |
| `gf_journal` | La file circulaire de 20 000 entrées conserve l'ordre des lots. Avec cinq débordements et deux lots de 200 lignes, le test passe de 8 019 800 décalages de lignes à zéro. |
| `gf_discord` et profils du lobby | Un minuteur partagé libère les fiches Discord périmées. Le lobby purge les entrées à la connexion. Les lectures ne prolongent aucune échéance. Un joueur présent conserve sa photo. |
| Bot Discord | 1 000 réactions partielles sur d'autres messages n'effectuent plus de requête lorsque le règlement est connu. Les réactions du règlement restent vérifiées après récupération. Le banc utilise un faux client Discord. |

Les autres ressources du projet ont été examinées. `gf_db` vérifie les
migrations au démarrage, `gf_nuketown` déclare les données de carte et
`gf_testbridge` est une passerelle activée uniquement pour les essais.
Leurs fichiers restent inchangés. Les ressources Cfx.re et oxmysql sont des
dépendances externes. Le poids des modèles reste un sujet distinct, suivi
dans les [chantiers techniques](chantiers-techniques.md).

## Contrats et risques de régression

Le changement est de niveau L. Les contrôles portent sur les échanges entre
ressources, le cycle de vie des personnages, les calques et les données de
plusieurs instances. Le [registre](contrats.md) énumère les noms des exports
et événements. La recherche dans les scripts complète le registre pour les
appels par une variable Lua.

- `gf_inventory:GetObtained(src)` reste la liste triée et indépendante des
  armes obtenues, accompagnée des chargeurs. La boutique et le catalogue
  utilisent toujours cette forme. Pour un contrôle ponctuel, `gf_core`
  fournit en second argument un ensemble facultatif `{ [id] = true }`.
  Cette forme renvoie uniquement les armes obtenues demandées et leurs
  chargeurs, sans garantie d'ordre. Le noyau vérifie les identifiants,
  complète les armes de départ et restitue l'ordre du choix. Une liste
  longue ou pleine de doublons reste filtrée avec l'inventaire entier.
- Le casier enregistre le choix pour le compte. Il émet
  `gf_inventory:selectionChanged` uniquement pour la vie de la demande,
  même si une première lecture du casier précède l’écriture en base.
  Redzone et Domination utilisent `gf_core:UpdateWeapons` pour faire
  relire les emplacements par le noyau. Une nouvelle demande, un changement
  de mode, la mort ou le remplacement du personnage annulent une remise
  en attente. `UpdateWeapons(src, ids, autorise)` et
  `GiveWeapons(src, ids, armour, autorise)` acceptent en dernier argument
  une fonction serveur facultative. Elle doit rendre vrai tant que la
  manche ou la partie autorise la remise. Une erreur annule la remise.
  Ce contrôle précède l’attribution des armes, la mise à jour de l’ordre
  de réapparition et l’envoi au client. Les règles de dégâts, les équipes
  et les state bags gardent leurs propriétaires.
- En Redzone, `gf_core:IsDeathPending(src)` indique au serveur si une
  annonce attend une nouvelle lecture de la santé. Une apparition
  effacerait cette lecture. La Redzone diffère donc l’ordre de ce joueur
  par pas de 100 ms. Une mort confirmée annule l’ordre et engage le délai
  de réapparition. Un refus laisse le joueur entrer une seule fois.
  Les autres joueurs continuent leur rotation. La vérification de la
  visite s’applique aussi à chaque échantillon de vitesse. Les mesures
  de taille du tableau ne mesurent pas le coût de ces lectures serveur.
- `gf_core:GetEquippedWeapons(src, true)` demande au casier d’attendre
  le préchargement de la visite pour l’apparition en Redzone. Si cette
  lecture est déjà en cours, le deuxième résultat vaut `true`. Le serveur
  vérifie à nouveau la même visite et son ordre après 150 ms, sans bloquer
  les autres joueurs. Sans ce second argument, la lecture reste immédiate.
- `gf_ui:weapons`, `gf_ui:hudMessage`, `GetHudState` et `gf_thumbs:updated`
  conservent les mises à jour de munitions et de photos. Les deux
  destinataires de `gf_inventory:locker` sont le hub du lobby et le menu.
  Une fermeture ou un remplacement pendant un chargement ne doit jamais
  faire réapparaître un ancien panneau.
- Les données réseau de `gf_domination:state` sont consommées par le client
  et le relevé. Leur forme est inchangée. Le client transmet au HUD les
  coordonnées projetées seules ou jointes à un état. Un consommateur ne
  doit pas utiliser le nombre de messages reçus comme horloge.

## Essai en jeu

Le premier passage à 60 FPS a vérifié l'ouverture et la fermeture de
`gf_admin`, `gf_maps`, `gf_menu` et `gf_screen` avec
`python scripts/verifier_nui.py --sans-client`. Ce passage précède les
derniers ajustements. Un écran noir signalé pendant l'essai de référence a
interrompu la comparaison. Le relevé du lobby ne permet pas de déduire le
coût d'un combat en Domination.

Sur un poste dédié, garder le même plafond de 60 FPS, la même résolution,
la même carte, le même point de vue et autant de joueurs dans les deux
versions. Ouvrir le jeu normalement avec un plafond déjà opérationnel. Ne
pas changer la fréquence du bureau pour obtenir ce plafond. Si la capture
fait clignoter l'écran, utiliser le relevé direct de `resmon 1` dans F8.
Relever plusieurs valeurs après stabilisation, avec la médiane et l'étendue
par mode. Ne pas comparer un lobby vide et un combat en cours.

1. Au lobby, garder le formulaire du créateur ouvert pendant que la file
   change. Vérifier la saisie, l'apparence, le cadrage et les portraits.
   Rechercher une arme et un véhicule, changer de coloris, fermer puis
   rouvrir le casier avant la fin des photos.
2. À deux en Attaque, vérifier le mur en bord d'écran, le soin, les tirs,
   la mort et la manche suivante. Avec deux alliés encore en vie dans le
   même camp et un adversaire, changer de cible en spectateur puis faire
   disparaître la cible. Vérifier la visibilité et les collisions du
   personnage à la réapparition.
3. En Redzone, faire entrer puis sortir un tireur de la zone. Contrôler
   les tirs, la protection des piétons face à un véhicule roulant, les dégâts
   sur un véhicule arrêté, les scores, les égalités et le classement.
4. En Domination, se placer à deux sur le même point, en sortir séparément,
   capturer puis reprendre le drapeau. Vérifier le cercle, la lettre et les
   deux faces en tournant la caméra, le score, la mort et le retour. Avec
   deux matchs simultanés, vérifier l'absence de fuite entre instances.
5. Rejouer les [essais vidéo à deux](tests.md#killcam-à-deux-joueurs).
   Changer d'arme pendant le direct, fermer puis rouvrir la visionneuse.
   Vérifier les photos, le retour des commandes et les journaux des deux
   clients et du serveur.
