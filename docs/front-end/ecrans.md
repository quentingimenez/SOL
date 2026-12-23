# Écrans

Lecture des sept maquettes de référence : ce que montre chaque écran, comment il
se compose, ce qui existe déjà dans le dépôt et ce qu'il reste à faire. Les
tailles renvoient aux [jetons](charte-graphique.md) et les composants à
[`composants.md`](composants.md).

Les captures sont des rendus réduits : le cadre gris `#171717` autour de chaque
image est le cadre de capture, pas une interface. La cible est 1920 × 1080.

## Carte des écrans

| Maquette | Écran | Ressource | État |
|---|---|---|---|
| A | Validation de partie (« PARTIE TROUVÉE ») | `gf_lobby` + calque `gf_ui` | **à créer** : aucune acceptation n'existe |
| B | Recherche de partie | `gf_lobby` | **partiel** : la file existe, pas les filtres ni le chrono |
| C | Lobby principal | `gf_lobby` | existe, à réaligner |
| D | Menu pause | `gf_menu` | existe, à réaligner |
| E | Casier (choix des armes) | `gf_menu` | existe, à réaligner |
| F | Armes (catalogue staff) | `gf_menu`, panneau admin | existe, à réaligner |
| G | Administration des joueurs | `gf_admin` | existe, à réaligner |

« Réaligner » veut dire : mêmes zones, mêmes identifiants DOM, mêmes appels
NUI ; seuls le style, la géométrie et la typographie changent.

---

## A — Validation de partie (`PARTIE TROUVÉE`)

**Maquette** : modale centrée, présentée en trois états côte à côte. À l'écran,
un seul état s'affiche.

**Rôle.** Quand la file atteint le seuil, chaque joueur doit accepter la partie.
La modale annonce le mode, le nombre de joueurs, le temps restant, et l'état de
l'acceptation collective.

**Composition**

| Zone | Contenu | Style |
|---|---|---|
| en-tête de page | « HUD · POP-UP », titre « PARTIE TROUVÉE », sous-titre d'une ligne | étiquette 11, `--gf-display-xl`, `--gf-text-s` |
| colonne | carte de 546 de large, liseré supérieur de 4 | voir [carte](composants.md#carte) |
| en-tête de carte | `♠ ATTAQUE DE ZONE · 20 JOUEURS` + compte à rebours à droite | étiquette 11 `--gf-text-2` ; chrono 12 `--gf-accent` |
| titre | « PARTIE TROUVÉE » / « PARTIE ANNULÉE » | `--gf-display-l`, capitales, italique |
| progression | 20 segments + « 12 / 20 PRÊTS » | voir [barre segmentée](composants.md#barre-de-progression-segmentée) |
| bouton | primaire pleine largeur, 64 de haut | « ACCEPTER » (parallélogramme) |
| repli | bouton fantôme « REFUSER » | labels 10, centré |
| pied de carte | phrase d'attente ou de refus | `--gf-text-s`, `--gf-text-2` |
| barre de temps | bord inférieur, 6 de haut | se vide sur la durée |

**États**

| État | Liseré | Titre | Bouton | Pied |
|---|---|---|---|---|
| en attente (défaut) | accent | PARTIE TROUVÉE | ACCEPTER, primaire | « En attente des autres joueurs… » |
| acceptée | accent | PARTIE TROUVÉE | ✓ ACCEPTÉE, bouton d'état vert | « En attente des autres joueurs… » |
| annulée | danger | PARTIE ANNULÉE, en `--gf-danger` | ✕ UN JOUEUR N'A PAS ACCEPTÉ, bouton d'état rouge | « Retour automatique en file » |

**Règles**

- Le compte à rebours est le même pour tous ; il descend de 15 s (valeur à
  confirmer côté serveur) et s'arrête net à l'annulation.
- Les segments s'allument **un par un**, à la réception de l'acceptation, jamais
  en avance sur le serveur.
- Un joueur qui n'a pas répondu ne bloque pas l'affichage : le pied indique
  « En attente des autres joueurs… », pas une liste de noms.
- La fermeture par `ÉCHAP` vaut refus ; le voile ne ferme pas.
- La maquette signale qu'un joueur inconnu n'a pas d'écran dédié : 15 s puis
  retour en file.

**Écart.** Rien n'existe. La file actuelle lance la partie dès le seuil atteint
(`Config.Matchmaking.attackMin = 20`, jusqu'à deux équipes de 15) sans demander
d'acceptation : c'est une fonctionnalité à concevoir côté serveur (contrat,
délai, exclusion) avant d'être habillée. Le travail visuel ne commence qu'une
fois la règle de jeu décidée : voir [ADR 0005](../adr/0005-charte-graphique-nui.md)
pour la limite de périmètre.

---

## B — Recherche de partie

**Maquette** : trois cartes côte à côte, une par état (repos, survol, en file).

**Rôle.** Lancer ou rejoindre la file d'attente d'un mode, et suivre cette file.

**Composition**

| Zone | Contenu |
|---|---|
| en-tête de page | « HUD · LOBBY », titre « RECHERCHE DE PARTIE », sous-titre d'une ligne |
| carte | 560 × 245 environ, `--gf-surface-2` |
| en-tête de carte | badge du mode (carré d'accent 36) + filtres à droite |
| filtres | `PERFO` · `RAM` · `CLASSÉS`, onglets de filtre de 48 |
| titre | « ATTAQUE DE ZONE », `--gf-display-l` |
| méta | `♠ Gagne des caisses d'armes`, `--gf-text-s` |
| pied | « 20 JOUEURS · 2 ÉQUIPES » + action à droite |
| action | parallélogramme pleine largeur de pied : « RECHERCHER » |

**États**

| État | Bandeau de pied | Action | Pied de carte |
|---|---|---|---|
| repos | filet de 1 px | RECHERCHER, primaire | « Carte au calme. La barre basse invite à lancer la recherche. » |
| survol | filet d'accent | RECHERCHER, primaire | « Au survol : bord et halo verts, barre basse pleine. » |
| en file | fond `--gf-accent-weak` | `EN FILE 15 / 20 JOUEURS` + barre + chrono `00:42` | « ✕ QUITTER LA FILE » en danger |

**Règles**

- Le chrono de file s'affiche à droite du compteur, en monospace ; il mesure le
  temps d'attente, pas un délai restant.
- Le bouton de sortie de file est un texte de danger, pas un bouton plein : il
  partage la ligne avec le compteur.
- Les trois états de la maquette ne coexistent jamais : une carte est au repos,
  survolée, ou en file.

**Écart.** La file existe (`gf_lobby`, `Config.Matchmaking`, événements de
file), mais l'interface se réduit au bouton « JOUER » de la barre des modes,
qui devient « EN FILE » / « QUITTER LA FILE » avec le mode en sous-libellé et
le nombre d’inscrits sur la carte du mode. Le nombre de joueurs par partie
s’affiche séparément (`gf_lobby/html/js/modes.js`).
Il manque : une carte de recherche dédiée, les filtres `PERFO` / `RAM` /
`CLASSÉS`, le chrono d'attente et la barre de remplissage. À décider avec
l'utilisateur avant de coder : ces filtres n'ont pas d'équivalent serveur.

---

## C — Lobby principal

**Maquette** : 1528 px de large, un seul état (joueur seul dans l'escouade).

**Rôle.** Point de départ : identité du joueur, escouade, choix du mode, départ.

**Composition**

| Zone | Position | Contenu |
|---|---|---|
| barre haute | 64, pleine largeur | monogramme + `SOL PVP` / `LOBBY` ; onglets `PERSONNAGE` (actif), `CASIER`, `ARMES` ; à droite `◆ CONNECTÉ`, `1 / 48 EN LIGNE`, `BUILD b059cc2` |
| panneau profil | gauche, 320 | avatar 60, `PROFIL`, pseudo, `JOUEUR #1 · NIV. [-]`, `ROLE`, `STATUT`, `K/D`, `VICTOIRES` |
| scène | centre | personnage 3D + filigrane « PERSONNAGE (PED EN JEU) » et ellipse au sol |
| panneau escouade | droite, 364 | titre `ESCOUADE` + `1 / 4`, sous-titre « Vous êtes chef d'escouade. », membre avec badges `CHIEF` et `VOUS`, trois emplacements libres, `+ INVITER UN JOUEUR` |
| barre des modes | bas, 160 | `MODES DE JEU` + « Choisis ta partie » + 4 cartes de mode + CTA `JOUER` / `REDZONE` |

**Règles**

- Le CTA `JOUER` est le seul élément de hauteur 112 : il termine la rangée des
  modes et porte le mode retenu en sous-libellé.
- La carte du mode sélectionné a le liseré supérieur et la bordure d'accent ;
  les modes non jouables portent un badge `BIENTÔT` ambre et un titre éteint.
- `1 / 48 EN LIGNE` est un compteur serveur, pas une estimation.
- Aucune décoration entre les panneaux : la scène occupe tout l'espace libre.

**Écart.** La maquette montre quatre places. Le compteur effectif de
l’escouade est `1/10` en solo. Quatre lignes sont visibles et la liste défile.
L'écran existe (`gf_lobby/html/index.html` : `#topbar`, `#main-nav`,
`#profile-panel`, `#squad-panel`, `#map-vote`, `#modes-bar`,
`#toasts`). Réaligné dans la quatrième PR de migration (branche
`feat/gf_lobby-charte`) : fond `#040705`, accent unique `#3dff57`, rayons 0,
Saira Condensed et JetBrains Mono embarquées, panneau de profil à 320 px et
escouade à 364 px à 96 px des bords, barre haute à 64 px, bouton `JOUER` à
280 × 112, onglets de la barre haute en monospace 44 px, badge `CHIEF` en ambre.

Reste hors périmètre : le contenu des onglets (`INVENTAIRE`, `CAISSES`,
`BOUTIQUE`, `PASS DE COMBAT`, `LEADERBOARD` au lieu de `PERSONNAGE`, `CASIER`,
`ARMES`), le personnage 3D et le filigrane du centre, pilotés côté Lua, et
l'absence d'écran de recherche dédié (B).

---

## D — Menu pause

**Maquette** : 1073 px de large, écran complet.

**Rôle.** Reprendre la partie, accéder à l'équipement, au règlement, au Discord,
quitter le serveur. Structure décrite dans [`menu-pause.md`](../menu-pause.md).

**Composition**

| Zone | Contenu |
|---|---|
| barre haute | `PAUSE` + `SOL PVP · MENU`, à droite `1 / 48 EN LIGNE` et `BUILD` |
| bandeau de partie | pastille danger `REDZONE TEST`, chrono `3:30`, `CHACUN POUR SOI · KILLS 0 · MORTS 0` |
| filet de rail | 5 px d'accent, toute la hauteur, à l'extrémité gauche |
| rail | groupes `PARTIE`, `ÉQUIPEMENT`, `ADMIN`, `SERVEUR` ; items de 450 × 44 |
| scène | vide : le jeu reste visible (l'annotation « [ JEU EN ARRIÈRE-PLAN — FL OU ] » de la maquette n'est pas affichée) |
| carte de profil | `K/D`, `VICTOIRES`, `PARTIES`, `SESSION`, `MEMBRE DEPUIS`, `RANG`, `MODE ACTUEL` (pastille danger) |
| barre de touches | `↑` `↓` NAVIGUER, `ENTRÉE` CHOISIR, `ÉCHAP` REPRENDRE |

**États du rail**

| État | Rendu |
|---|---|
| courant | barre pleine d'accent, texte noir, parallélogramme de 10 |
| survol | fond `--gf-accent-weak`, texte clair |
| à venir | texte éteint + badge `BIENTÔT` ambre, non cliquable |
| destructif | texte `--gf-danger` (« QUITTER LE SERVEUR ») |

**Écart.** Existe (`gf_menu/html/index.html`, `.rail-item`, `.stage-panel`).
Réaligné dans la deuxième PR de migration (jetons `--gf-*`, filet de rail de
4 px, barre haute `PAUSE` + `SOL PVP · MENU`, item courant en drapeau, badges
`BIENTÔT` ambre). L'annotation de maquette de la scène vide n'est pas affichée
en jeu. Reste hors périmètre : le bandeau de
partie (`REDZONE TEST`, chrono, `KILLS`/`MORTS`) que l'état NUI ne fournit pas
encore, et la largeur exacte de la carte de profil.

---

## E — Casier

**Maquette** : 1077 px de large, panneau plein écran sans barre haute.

**Rôle.** Choisir l'arme de chaque emplacement pour le mode courant.

**Composition**

| Zone | Contenu |
|---|---|
| en-tête | `ÉQUIPEMENT`, titre `CASIER`, sous-titre « Choisis une arme pour chaque emplacement » |
| recherche | champ 360, loupe, croix |
| catégories | colonne de 260 : `TOUS` (actif, fond d'accent), `FUSIL D'ASSAUT`, `MITRAILLETTE`, `FUSIL À POMPE`, `PRÉCISION` |
| grille | 4 colonnes de cartes d'arme, gouttière 16 |
| carte | zone d'image 16:9, nom, catégorie, `EMPLACEMENT 1` / `EMPLACEMENT 2`, `ACCESSOIRES`, badge `EMPTY 1/2` |
| colonne droite | `TON LOADOUT` : `EMPLACEMENT 1` / `EMPLACEMENT 2` avec vignette et nom, index entre crochets |
| action | `VALIDER`, 294 × 53, en bas à droite |

**Règles**

- L'emplacement déjà occupé par une arme reste visible dans la carte (bouton
  `--selected`), pour éviter deux armes sur le même emplacement.
- La colonne de droite est un récapitulatif, pas un second choix : elle ne se
  clique pas.
- `ACCESSOIRES` n'apparaît que pour une arme possédée et configurable (le
  serveur refuse les composants incompatibles).

**Écart.** Existe (`gf_menu`, section `CASIER` : `.weapon-grid`, `.weapon-card`,
`.weapon-photo`, `.weapon-actions`, `.accessory-*`). Réaligné dans la deuxième
PR de migration (liseré d'accent, cartes à angles vifs, jetons de couleur,
polices embarquées, barre de recherche et filtres sur les jetons). Reste hors
périmètre : la colonne `TON LOADOUT` et les catégories en colonne à gauche — la
grille garde une barre de filtres et l'emplacement s'y choisit directement ; le
badge `EMPTY 1/2` n'a pas d'équivalent côté données.

---

## F — Armes (catalogue staff)

**Maquette** : 1058 px de large, liseré ambre en haut.

**Rôle.** Gérer les armes et skins disponibles dans le casier des joueurs.

**Composition**

| Zone | Contenu |
|---|---|
| en-tête | `ADMINISTRATION` (ambre), titre `ARMES`, sous-titre « Sélectionne une arme pour l'ajouter à ton casier » |
| compteur | `7 / 10 OBTENUES` |
| recherche | `Nom du skin` |
| filtres | `TOUS` (actif), `AK FEM VVS`, `ARP FEM`, `BASE` |
| grille de skins | 6 colonnes, carte 249, pas de 268 ; bordure de la couleur de donnée du skin, nom, catégorie, action `OBTENUE` (inerte) ou `+ AJOUTER` (primaire) |
| grille d'armes de base | mêmes cartes, sans bordure colorée : Carbine, Fusil bullpup, SMG, POW, Fusil à pompe, Fusil de précision |

**Règles**

- Le liseré ambre de 4 px en haut de page marque l'administration ; aucun écran
  joueur ne le porte.
- Une arme déjà obtenue montre un bouton `OBTENUE` désactivé, pas `+ AJOUTER`
  grisé : l'état est lisible sans survol.
- La couleur du skin ne déborde jamais du cadre de sa carte.

**Écart.** Existe (`gf_menu`, panneau `ADMINISTRATION > ARMES`, libellés
`ARMES ADMIN`, `OBTENUE` / `+ AJOUTER`). Réaligné dans la deuxième PR de
migration : liseré et surtitre ambre (`.stage-panel.is-admin`), cartes à angles
vifs, libellé `+ AJOUTER`, polices embarquées. Reste hors périmètre : la grille à
6 colonnes, la grille séparée des armes de base et le compteur `7 / 10 OBTENUES`
— le panneau affiche le catalogue complet, une carte par famille de coloris.

---

## G — Administration des joueurs

**Maquette** : 1060 px de large, liseré ambre.

**Rôle.** Surveiller, déplacer, soigner, équiper, sanctionner un joueur.

**Composition**

| Zone | Contenu |
|---|---|
| en-tête | monogramme, `ADMINISTRATION`, `SOL PVP · ACCÈS STAFF` ; à droite `JOUEURS : 1`, `ACTUALISER`, `FERMER` |
| onglets | `JOUEURS` (actif), `PARTIES`, `OUTILS` |
| liste (gauche, 220) | champ `Nom ou identifiant`, lignes de 56 : avatar 34, nom, ping, point d'état |
| détail (droite, 960) | avatar 39, nom, `DISCORD [-]`, puis `STATUT`, `PING`, `K/D`, `SESSION` |
| actions | grille de 4 colonnes, boutons 225 × 48 : `SPECTATE` (primaire), `TP SUR LUI`, `RAMENER`, `SOIGNER`, `DONNER ARME`, `FREEZE`, `KICK` (danger), `BAN` (danger) |

**Règles**

- Une seule action primaire : la plus fréquente (`SPECTATE`).
- Les sanctions (`KICK`, `BAN`) sont les seules en danger, en bas de grille.
- Le panneau de détail ne se vide jamais brutalement : entre deux sélections, il
  garde la dernière fiche et l'état « aucun joueur sélectionné » s'affiche en
  `--gf-text-3`.
- Les libellés visibles sont en français ; les codes (`SPECTATE`, `FREEZE`,
  `KICK`, `BAN`) restent tels quels comme dans la maquette.

**Écart.** Existe (`gf_admin/html/index.html` : `#tabs` JOUEURS / PARTIES /
OUTILS, `#player-list`, `#panel-players`, boutons d'action). Réaligné dans la
première PR de migration (`feat/gf_admin-charte`) : liseré ambre, jetons
`--gf-*`, polices embarquées, grille d'actions en `auto-fill` de 180 px,
libellés alignés sur la maquette (`REGARDER` → `SPECTATE`, `EXPULSER` →
`KICK`, `ALLER VERS` → `TP SUR LUI`, `AMENER` → `RAMENER`, `Geler / dégeler`
→ `FREEZE`, `DONNER` → `DONNER ARME`), sous-titre `SOL PVP · ACCÈS STAFF`.
Restent hors périmètre : le bouton `BAN` de la maquette (le panneau actuel ne
câble que l'expulsion — c'est une fonctionnalité à décider, pas un habillage),
et la fenêtre centrée de 1100 × 680, remplacée par la page entière.

---

## Écrans sans maquette

Ces écrans existent et n'ont pas de référence dessinée. Ils se réalignent sur
les jetons, sans composition imposée :

| Écran | Ressource | Ce qu'il faut garder |
|---|---|---|
| création de personnage | `gf_lobby` (`#creator-root`) | la scène et les commandes restent lisibles sur fond noir |
| vote de carte | `gf_lobby` (`#map-vote`) | une carte = un mode de repli |
| transition de lancement | `gf_lobby` (`#transition-overlay`) | étiquette + titre + phrase, pas de spinner coloré |
| résultats de partie | `gf_ui` (`.results-*`) | tableaux à filets de 1 px, chiffres tabulaires |
| écran de sélection (staff) | `gf_screen` | violet → vert |
| cartes et véhicules | `gf_maps`, `gf_vehicles` | accent par ressource → accent commun |

Une maquette dessinée pour l'un de ces écrans se dépose dans ce dossier et
s'ajoute au tableau ci-dessus.

## Critères d'acceptation d'une page réalignée

Une page est conforme quand, sur une capture en 1920 × 1080 :

1. le fond de page est `#040705` et il n'y a **aucun** `border-radius` visible ;
2. l'accent est `#3dff57` et il n'y a qu'une famille d'accent à l'écran ;
3. le titre d'écran est en affiche condensée italique, capitales, 52 ;
4. les étiquettes sont en monospace espacé, capitales, 11 ;
5. les boutons d'action ont la géométrie de parallélogramme et l'une des
   quatre hauteurs ;
6. les polices proviennent de `html/fonts/`, jamais d'un service externe ;
7. chaque contrôle au clavier montre un `:focus-visible` de 2 px ;
8. le contraste du texte courant atteint 4,5:1 au minimum.
