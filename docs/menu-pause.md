# Menu pause (`gf_menu`)

## Objectif

Remplacer le menu pause natif de GTA V (touche Échap, `INPUT_FRONTEND_PAUSE`)
par une page NUI propre au serveur. Le frontend natif est bloqué à chaque frame
par `DisableFrontendThisFrame()` ; la touche 200 est neutralisée puis capturée
par la ressource. Le joueur garde un seul point d'entrée pour reprendre la
partie, consulter son profil, lire le règlement, rejoindre
Discord et quitter le serveur.

## Écran

La page `html/index.html` se décompose en quatre zones :

- un rail de navigation à gauche, organisé en groupes **PARTIE** (REPRENDRE),
  **ÉQUIPEMENT** (CASIER, CROSSHAIR, BOUTIQUE, CAISSES, PASS DE COMBAT,
  CONTRIBUTEUR — les sections autres que le Casier et le Crosshair sont
  marquées « BIENTÔT »),
  **ADMIN** (PANNEAU ADMIN, visible uniquement des admins) et **SERVEUR** (RÉGLEMENT,
  DISCORD, PARAMÈTRES DU JEU « BIENTÔT », QUITTER LE SERVEUR) ;
- une carte de profil à droite : pseudo, ID, K/D, victoires, parties, durée de
  session, date d'adhésion (« membre depuis ») et libellé du mode ;
- un panneau central qui affiche la section choisie (contenu construit par la
  page à partir de l'état reçu) ;
- un bas d'écran qui rappelle les touches et affiche le nombre de joueurs en
  ligne ainsi que le build quand il est fourni.

La page est autonome : elle ne charge aucune bibliothèque ni URL externe.

## Crosshair

L'onglet **CROSSHAIR** règle le viseur dessiné en jeu à la place du point de
GTA, à la manière de Valorant :

- couleur (nuancier ou code `#rrggbb`), contour (épaisseur, opacité), point
  central (taille, opacité), lignes intérieures et extérieures (longueur,
  épaisseur, écart, opacité), chaque bloc activable à part ;
- aperçu en direct à la taille réelle (mêmes pixels et même arrondi qu'en
  jeu) ; chaque réglage s'applique aussitôt en jeu ;
- **AUCUN · POINT GTA** retire le crosshair et rend le point natif de GTA (réglage
  par défaut d'un nouveau joueur) ; **RÉINITIALISER** revient aux valeurs
  d'origine ;
- profils : un nom (20 caractères) et **ENREGISTRER** gardent le réglage
  courant ; **CHARGER** le réapplique, **SUPPRIMER** le retire. Douze profils
  au plus ; un même nom remplace l'ancien.

Les tailles sont des pixels d'un écran 1080p, mis à l'échelle de la résolution
du joueur. La page calcule les formes (`html/js/crosshair_geo.js`) ; le client
(`crosshair.lua`) les revalide (`crosshair_regles.lua`) et les affiche sur un calque NUI prioritaire
au-dessus des objectifs quand le joueur tient une arme à feu à pied, en masquant le réticule
de GTA (composant HUD 14). Rien n'est dessiné dans un véhicule, mort, menu
natif ouvert ou à la lunette d'un sniper. Réglages et profils restent sur le
poste du joueur (KVP de `gf_menu`) : rien en base, rien côté serveur.

Le même onglet s'ouvre depuis le lobby : **Paramètres > VISEUR** déclenche
l'événement local `gf_menu:openCrosshair`. Le menu se pose alors en calque
`gf_ui` au-dessus du lobby, sur CROSSHAIR. Sa fermeture dépile le calque, et le
lobby reprend le focus (voir [`lobby.md`](lobby.md)).

## Accessoires d'armes

Dans le Casier, le bouton **ACCESSOIRES** apparaît pour les armes possédées
qui disposent de composants configurables. Le joueur choisit les pièces par
catégorie et visualise immédiatement les pièces sur une copie locale de son
personnage. L'enregistrement conserve ses préférences par arme ; quitter l'aperçu
sans enregistrer ne les modifie pas. La scène d'aperçu se déroule sur la Maze Bank :
les autres joueurs sont masqués localement et le vrai personnage reste à sa place.
Après l'enregistrement, le menu se ferme et restaure la caméra normale et la
visibilité ; le bouton Retour permet également de quitter l'aperçu sans enregistrer.
Le serveur refuse les composants incompatibles et les armes non
possédées. Le Casier s'ouvre hors partie et, en Redzone, seulement hors de la zone
de combat, à pied (export `gf_redzone:CasierAutorise`, même marge que le
serveur) ; il est masqué et refusé ailleurs en partie, en Attaque de zone
notamment, pour ne pas poser la caméra sur la Maze Bank en plein combat.
Les composants des armes natives viennent du catalogue serveur ; ceux des
armes ajoutées sont lus dans leurs fichiers `weapons.meta`. Un pack qui ne
fournit pas de laser, de lampe ou d'autre composant ne l'affiche pas.

## Touches

| Touche | Action |
|---|---|
| **Échap** | ouvre le menu ; le referme quand il est déjà ouvert |
| **F10** | ouvre le panneau d'administration `gf_admin` (admins uniquement, aussi depuis **ADMIN > PANNEAU ADMIN** dans le menu Échap) |
| **↑ / ↓** | navigue dans le rail et les éléments de la section courante |
| **Entrée** | valide l'élément sélectionné |
| **Souris** | sélection et clic sur les éléments du rail et des panneaux |

Le menu ne peut pas s'ouvrir pendant que l'interface du lobby est affichée :
`gf_lobby` garde la priorité et son focus. Seule exception : l'onglet CROSSHAIR,
ouvert depuis Paramètres > VISEUR (section Crosshair). Un changement de mode ou un spawn
(`gf_core:modeChanged`, `gf_core:spawned`) referme le menu et rend la main au
jeu. Un délai de 400 ms (`Config.ReopenDelayMs`) empêche la réouverture
immédiate après une fermeture.

## Protocole NUI

Le client envoie trois types de messages à la page via `SendNUIMessage` :

| Type | Charge utile | Rôle |
|---|---|---|
| `open` | `{ mode, casier, onglet }` | la page devient visible et active. `mode` : mode courant ; `casier` : le Casier est accessible ; `onglet` (facultatif) : clé de l'item du rail à ouvrir, `crosshair` depuis le lobby. Sans `onglet`, la page reste sur son accueil. |
| `close` | néant | la page se masque et rend le focus |
| `state` | état construit côté serveur | profile, statistiques, règlement, fonctionnalités |

La page répond par les callbacks enregistrés côté client :

| Callback | Effet |
|---|---|
| `ready` | signalement que la page est prête ; mémorise l'état reçu si le menu est déjà ouvert |
| `close` | fermeture demandée depuis la page |
| `quit` | demande de déconnexion transmise au serveur |
| `openAdmin` | ouverture du panneau d'administration (entrée **ADMIN > PANNEAU ADMIN**) : répond `{ ok = false }` si la page n'est pas prête ; sinon ferme le menu, déclenche l'événement client local `gf_admin:open` et répond `{ ok = true }` |

Chaque callback délivre **une seule réponse** à la page. Le transport est
`fetch('https://gf_menu/<callback>')`. Si `ready` n'arrive jamais, un garde-fou
`SetTimeout(Config.PageReadyTimeoutMs, ...)` referme le menu pour ne pas piéger
le joueur dans une page vide. Les callbacks dont l'argument n'est pas une
fonction usable sont ignorés sans lever d'erreur.

L'entrée **ADMIN** et le bouton **PANNEAU ADMIN** ne sont visibles que si l'état
serveur indique `isAdmin === true` : un état client bricolé n'ouvre rien. Le
serveur de `gf_admin` revérifie les droits lors de l'ouverture et sur chaque
commande ; le panneau n'est pas accessible aux non-admins. Voir
[le panneau d'administration](panneau-admin.md).

## Données et sécurité

Toutes les données affichées viennent du serveur via `gf_menu:requestState` :
le client n'envoie ni statistiques, ni identité, ni argent. Le serveur utilise
exclusivement `source` pour retrouver le joueur, sans accepter le moindre
argument : un client ne peut donc pas consulter ou modifier l'état d'un autre
joueur. Les deux événements réseau sont limités :

- `gf_menu:requestState` : 1 appel / 500 ms par joueur, lecture seule, envoie
  `gf_menu:state` au demandeur ;
- `gf_menu:quit` : 1 appel / 1000 ms par joueur, termine par `DropPlayer` avec
  le motif `Config.QuitReason`.

Les libellés, le règlement, la liste des fonctionnalités et l'URL Discord
viennent de `config_serveur.lua` côté serveur. Voir
[le contrat d'événements](evenements-serveur.md) et
[les règles de code](regles-de-code.md).

## Dépendances

- `gf_core` : mode courant, changements de mode, apparition, priorité du lobby ;
- `gf_stats` : export `GetPlayerStats(src, callback)` pour les statistiques
  persistantes (kills, morts, parties, victoires, date d'adhésion) ;
- `gf_ui` : pile des calques NUI. `PushLayer` est appelé à l'ouverture depuis le
  lobby et depuis le catalogue admin (`gf_inventory:openAdmin`), `PopLayer` à
  chaque fermeture. L'ouverture par Échap n'empile pas de calque : son
  `PopLayer` ne change alors rien. Le menu ne lit pas les préférences
  d'affichage (`GetPrefs`).

L'ordre de démarrage est décrit dans [l'architecture](architecture.md) :
`gf_menu` démarre après `gf_stats`.

## Limites connues

- Les sections BOUTIQUE, CAISSES, PASS DE COMBAT,
  CONTRIBUTEUR et PARAMÈTRES DU JEU sont « à venir » : elles s'affichent avec
  un badge et ne proposent aucune action.
- Le menu est indisponible quand l'interface du lobby est ouverte.
- Il n'y a pas de carte : le serveur n'utilise pas les minimaps interactives
  natives, et la page n'en affiche aucune.
- `Config.DiscordUrl` est vide par défaut : renseigne l'invitation Discord dans
  `gf_menu/config_serveur.lua` (côté serveur) pour que le panneau Discord affiche un
  lien cliquable. Aucune URL n'est codée en dur dans la page.

## Comment tester

1. Suites unitaires : `python3 -m unittest discover -s tests -v` (contrôles
   statiques, lanceurs Lua et Node) puis
   `node --test tests/js/*.test.js`. Les suites Lua se lancent avec
   `lua5.4 tests/lua/menu_state_test.lua` et
   `lua5.4 tests/lua/menu_nui_callbacks.lua` et `lua5.4 tests/lua/menu_viseur_test.lua`
   quand l'interpréteur est présent.
2. Rendu : ouvrir `gf_menu/html/index.html` dans un navigateur avec un état
   factice pour vérifier le rail, la carte de profil et les panneaux ; la page
   ne dépend d'aucun service externe.
3. Contrôle du dépôt : `bash scripts/verifier-docker.sh`.
4. En jeu : appuyer sur Échap, vérifier que le menu natif ne s'ouvre pas,
   naviguer au clavier et à la souris, ouvrir le règlement, puis
   refermer avec Échap. Vérifier aussi que le menu ne s'ouvre pas dans le
   lobby et qu'il se referme sur un changement de mode. Depuis le lobby,
   Paramètres > VISEUR ouvre l'onglet CROSSHAIR ; la fermeture rend la main au
   lobby. Le démarrage du
   serveur et la procédure de test local sont décrits dans
   [`debug-test.md`](debug-test.md).
