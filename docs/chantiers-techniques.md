# Chantiers techniques

Ce qu'il faut revoir, modifier ou ajouter pour que le dépôt respecte les
[règles de code](regles-de-code.md). La liste vient d'une revue du code faite
en novembre 2026. [`must-have.md`](must-have.md) dit quelles fonctionnalités
construire ; ce document dit ce qui doit changer pour que celles qui existent
soient justes, sûres et mesurées.

Chaque chantier donne :

- le **constat** : ce que fait le code aujourd'hui ;
- ce qu'il faut **faire** ;
- la **matière brute** : la donnée de première main dont partir ;
- les **outils** ;
- la **preuve** attendue, qui ne repose ni sur l'auteur ni sur le relecteur.

Un chantier = une branche et une PR (plusieurs au-delà de 400 lignes environ),
selon [`AGENTS.md`](../AGENTS.md). Les noms de convars, de natives et de
champs cités ici se confirment avant usage (`scripts/native.py`, code source
de FiveM) : la revue les donne de mémoire.

Légende : ⬜ à faire · 🟡 commencé · 🧪 code fusionné, preuve en jeu à
faire · ✅ fait · ❓ hypothèse à vérifier avant tout correctif.

## Vue d'ensemble

| # | Chantier | Priorité | État | Dépend de | Règles |
|---|---|---|---|---|---|
| C1 | Validation des tirs | haute | 🟡 | — | S4, S9 |
| C2 | Journal brut des matchs | haute | ✅ | — | D2, S9, P3 |
| C3 | Vie et soins contrôlés par le serveur | haute | 🟡 | C2 | S1 |
| C4 | State bags lus comme vérité | haute | ✅ | — | S3 |
| C5 | Verrous FXServer et véhicules créés par le serveur | haute | 🟡 | — | S5, S8 |
| C6 | Équilibrage tiré des fichiers du jeu | moyenne | 🟡 | C2 | A3, V8 |
| C7 | Manche d'Attaque en machine à états testée | moyenne | 🧪 | — | A1, V5 |
| C8 | Charge et réseau mesurés | moyenne | 🟡 | C2 | P5, V7 |
| C9 | Playtests et équilibre des maps | moyenne | ⬜ | C2 | V8 |
| C10 | Une seule commande de vérification | moyenne | ✅ | — | V1 |
| C11 | Mutation, propriétés et fuzzing | moyenne | 🟡 | C10 | V4, U2, U3 |
| C12 | Migrations de schéma | haute avant [`must-have.md`](must-have.md) § 1 | ✅ | — | D4 |
| C13 | Suivi d'oxmysql | basse | ✅ | — | E3 |
| C14 | Rendu du lobby comparé à une référence | basse | ⬜ | — | V6 |
| C15 | Documentation contradictoire | basse | ✅ | — | — |
| C16 | Délais, boucles par image et taille des fichiers | basse | 🟡 | C7, C17 | A4, A6, P1 |
| C17 | Registre des contrats entre ressources | haute | ✅ | — | A2, S3 |
| C18 | Harnais Lua partagé | haute | 🟡 | — | V2, V3 |
| C19 | Démarrage sans erreur de script et scénarios console | haute | ✅ | — | V6, A7 |
| C20 | Documentation tenue par les tests | moyenne | ✅ | — | A6, V1 |
| C21 | Mesure du flux de correctifs | moyenne | ✅ | — | V8 |
| C22 | Calques NUI possédés par gf_ui | moyenne | 🧪 | C17, C18 | A2, N2 |
| C23 | gf_core sans connaissance des modes | moyenne | 🧪 | C17, C18, C19 | A1, A2 |
| C24 | Utilitaires communs et données d'armes exposées | basse | ✅ | C17 | A2, A3 |
| C25 | Killcam refaite proprement | moyenne | 🧪 | — | P1, V6 |
| C26 | Image du bot Discord publiée et suivie | basse | 🧪 | — | E3 |
| C27 | Poids du pack de voitures pour les joueurs | moyenne | ⬜ | — | P1 |
| C28 | Règle de dégâts d'un mode non évaluable | moyenne | ⬜ | — | S4, A1 |
| C29 | Suite du pass de combat : quêtes et menu pause | basse | ⬜ | — | — |
| C30 | Pile modale morte de la personnalisation du lobby (`customization.js`) | basse | ⬜ | — | — |
| C31 | Motifs de débit de `gf_stats/trefles.lua` (verrou sans délai de garde, remboursement sans contrôle) | haute | ⬜ | — | — |
| C32 | Scène du lobby refaite à chaque état, côté page et créateur | basse | 🟡 | — | P5 |
| C33 | Armes trop lourdes en mémoire | haute | 🟡 | — | P1, V8 |
| C34 | Modèles d'armes en double | moyenne | 🟡 | — | P1, V6 |
| C35 | Contrôle de position et plafond de pause côté serveur (SEC-07, SEC-10) | haute | 🟡 | C3 | S1, S9, P5 |
| C36 | Débit latent de gf_screen, limite partagée avec la killcam | moyenne | 🟡 | — | S8 |
| C37 | Paramètres du jeu du menu Échap (`gameSettings`) encore « BIENTÔT » | basse | ⬜ | — | — |
| C38 | Killcam : la vidéo ignore les préférences d'affichage du tueur | basse | ⬜ | — | — |
| C39 | Table des codes de touches `b_<n>` non documentée par Cfx.re | basse | ⬜ | — | — |
| C40 | Éditeur de personnage : le panneau couvre le ped sous 1732 px de large | basse | ⬜ | — | — |
| C41 | Sécurité opérationnelle : secrets, image et conteneur | moyenne | 🟡 | — | E1, E2 |
| C42 | Réponses tardives du casier et du créateur | moyenne | ⬜ | — | P5, V2 |

Les chantiers C17 à C24 viennent de la [méthode de développement](methode/README.md)
(ADR [0003](adr/0003-methode-de-developpement.md) et
[0004](adr/0004-architecture-cible.md)) : C17 à C21 forment le filet de
vérification, livré avant les refactors C22 à C24 et C16.

## Avancement (27 novembre 2026)

Ce qui est fusionné et ce qu'il reste à prouver. « En jeu » veut dire avec de
vrais clients FiveM (`FiveM.exe -cl2` pour un second client) sur le serveur
de développement.

| # | PR | Fait | Reste à faire |
|---|---|---|---|
| C1 | #55, SEC-05 | Module `ShotValidation` : arme hors loadout, plafond de dégât, cadence ; refus journalisés. L'[ADR 0028](adr/0028-protection-addons.md) impose le refus des armes sans attribution connue, y compris pendant une transition | Contrôler les transitions en jeu. Mesurer le délai de mort, la distance et les poings avant tout changement des autres seuils de `config_serveur.lua`. Limiter la distance arme par arme. La cadence lit `damageTime`, que le tireur peut falsifier. Les plafonds ne peuvent pas encore être remplis sans risque : une touche mortelle annonce 484, 572, 605 ou 730 de dégât, sans rapport stable avec l'arme, et `willKill` vient du client du tireur, donc exempter les touches mortelles ouvrirait une faille ; il faut d'abord la mesure de C6 en jeu |
| C2 | #59 | Ressource `gf_journal` (table `gf_match_events`), `scripts/recalculer_match.py`, `scripts/exporter_journal.sh` | — |
| C3 | #62 | `gf_audit` surveille la vie, l'armure, les déplacements, les montées à pied et les indices de visée. Les alertes sont regroupées sans sanction. | Mesurer les fausses alertes en partie réelle, notamment les montées, les changements de personnage et les obstacles signalés à la mort. Voir [ADR 0023](adr/0023-debit-reseau.md). |
| C4 | #61 | Le serveur décide depuis ses tables (`Proteges`, `Equipes`, `Modes`) ; un garde rétablit les state bags réécrits par un client et journalise l'anomalie ; preuve en local avec un vrai client, voir ci-dessous | — |
| C5 | — | Verrous du [choix 0028](adr/0028-protection-addons.md). Les événements de jeu qui visent le personnage d'un autre joueur sont annulés, et les entités hors liste refusées (`gf_core/net_guard.lua`, SEC-06) | Jouer les scénarios en jeu ; créer le véhicule de mode côté serveur, puis les verrous restants ci-dessous |
| C6 | #64 | Tableau des tirs et du temps pour tuer : [`equilibrage-armes.md`](equilibrage-armes.md) (build 1.0.3889.0) | Compter les tirs pour tuer en jeu, à 10, 25 et 50 m, et comparer au tableau ; puis la part des kills de chaque arme (C2) avant tout réglage. Les plafonds et cadences des armes à feu (`damageCaps`, `fireIntervals`, C1) restent vides jusqu'à cette mesure |
| C7 | #58, #90, #97 | Module `AttackRules` (machine à états, 26 tests, 500 suites aléatoires) ; #90 vu en jeu : la manche se termine au passage en live quand un départ en sélection ou en placement a vidé une équipe ; #97 : un match commencé avec deux équipes peuplées se termine par forfait dès qu'une équipe n'a plus de joueur, à toute phase y compris la pause entre deux manches, manches de test en solo inchangées, 43 tests | Voir le forfait de #97 en jeu à deux clients |
| C11 | #100 | Lecteur RPF7 de `scripts/ajouter_vehicule.py` durci : traversée de chemin, lectures hors bornes, cycles de répertoires, profondeur des `.rpf` imbriqués limitée à 8, bombe de décompression (512 Mo par fichier, 4 Go au total) ; 14 tests, dont un fuzz déterministe de 2 000 mutations (bibliothèque standard) ; 8 vrais packs extraits à l'identique de l'ancien code | Test de mutation, Hypothesis et atheris avec fuzz nocturne en CI (dépendance et CI à décider) |
| C12 | #56, #95 | Ressource `gf_db` : migrations numérotées et table `gf_schema_version` ; preuve #95 : une base en version 2 (migrations 1 et 2) a migré au démarrage jusqu'à la version 4, avec sauvegarde, vérification et restauration en local sur piles jetables, serveur restauré en marche | La seule variante « en CI » de la preuve n'est pas automatisée |
| C13 | #57 | `vendorise.json` et `scripts/suivre_vendorise.py`, testés | — |
| C17 | #129 | `scripts/contrats.py` produit les `contrat.json` et [le registre](contrats.md) avec les accès directs et les alias locaux simples (`local inv = exports.gf_inventory`). `tests/test_contrats.py` couvre les réaffectations et les noms masqués. Le registre signale notamment la dépendance cachée de `gf_vehicles` vers `gf_core` et leur cycle. | Rechercher aussi les noms calculés, les alias indirects et les affectations conditionnelles lors de la fiche d'impact. |
| C18 | #129 | `tests/lua/lib/assert.lua` et `fivem.lua` ; trois tests migrés sans perte d'assertion (3, 56 et 18), sabotage vu en échec ; les suites Lua ne tournent plus qu'une fois | Migrer les autres tests quand on les touche |
| C19 | #129 | `scripts/verifier-journal-serveur.sh` dans le smoke, qui attend aussi la dernière ressource de `server.cfg` ; `scripts/scenario.py` et deux scénarios joués sur le serveur de développement | — |
| C20 | #129 | Liste des ressources calculée, table et ordre de démarrage d'`architecture.md`, index de `docs/README.md`, cliquet de taille ; documents périmés corrigés | — |
| C21 | #129 | `scripts/mesurer_flux.py` : 24 fonctionnalités, 22 correctifs, 3 chaînes correctif après fonctionnalité sur les 60 derniers commits au 28 novembre 2026 | Relever le chiffre après chaque lot de PR |
| C22 | #130 | Pile de calques dans gf_ui (`layers.lua`, exports `PushLayer`/`PopLayer`, événement `gf_ui:layersChanged`, calque retiré à l'arrêt de sa ressource) ; gf_admin, gf_maps, gf_menu et gf_vehicles l'utilisent ; `gf_lobby:menuOverlay` supprimé, interdit par `tests/test_lobby_nui.py` | Captures de chaque page ouverte depuis le lobby, le menu pause et un match |
| C24 | #130 | `gf_core/crash_marker.lua` repris par gf_core et gf_thumbs (mêmes clés KVP) ; gf_thumbs limite ses requêtes avec `RateLimit` de gf_core ; gf_weapons expose `GetWeaponMeta`, gf_inventory ne lit plus ses fichiers. Le délai de gf_menu reste son module testé `menu_state.lua` | — |
| C16 | #58 | Délais de `gf_attack` passés à `GetGameTimer()` | Mesurer chaque `Wait(0)` avec `resmon` ; découper `gf_lobby/server.lua`, `gf_lobby/client.lua` et `gf_attack/server.lua` (775 lignes) |

Le smoke de la CI (#96) lit la liste des ressources vérifiées dans les lignes
`ensure gf_` de `server-data/server.cfg` : `gf_audit` et `gf_inventory`,
auparavant oubliées, sont désormais vérifiées.

### Preuves tirées du journal de production (26 novembre 2026)

Le 26 novembre 2026, trois joueurs ont joué en production, en Redzone et en
Attaque : le journal `gf_match_events`, lu par des requêtes en lecture seule,
contient 896 événements de 16 h 31 à 23 h 27.

| # | Résultat | Ce que montre le journal |
|---|---|---|
| C1 | 486 touches acceptées, aucun tir légitime refusé ; 39 refus `arme-hors-loadout` et 31 refus `regle-mode` | Les 39 refus viennent d'un même joueur entre 17 h 59 et 18 h 05, avec des armes que le serveur ne donne jamais : annulées et journalisées ; les 31 refus sont des tirs hors de la zone Redzone, attendus. Les plafonds et les cadences restent à remplir |
| C2 | 6 matchs terminés (4 Redzone, 2 Attaque), jusqu'à 3 joueurs et 26 morts | `scripts/recalculer_match.py` recalcule les 6 matchs à l'identique de la ligne `resultats` |
| C3 | 3 anomalies `touche-mortelle-sans-mort` entre 18 h 00 et 18 h 10, vie vue par le serveur à 200 ; aucune anomalie `soin-sans-objet` sur les 52 kills | Vrais positifs, pendant le bug de la Redzone où les joueurs ne pouvaient pas mourir, corrigé depuis. Restent la ressource de test qui force un soin et le taux de fausses alertes sur plus de parties |
| C6 | Dégât maximal au corps 31 pour `WEAPON_SPECIALCARBINE` (32 au tableau) et 50 pour `WEAPON_PISTOL50` (51 au tableau) | Premier relevé en jeu cohérent avec le tableau ; le nombre de tirs pour tuer reste à compter |
| C7 | Les manches d'Attaque ont enchaîné leurs phases normalement : scores, raisons de fin, départs en placement et en live | Un départ pendant la sélection ou le placement vidant une équipe laissait la manche passer en live et durer tout le chrono sans adversaire ; corrigé par la branche `fix/attack-empty-team-at-live`, à voir en jeu à deux clients |
| C12 | Migrations 1 et 2 le 26/11 à 16 h 30, puis migration 3 à chaud à 18 h 55 sur une base en version 2 | Preuve d'une base de la version précédente migrée, en production plutôt qu'en CI ; restent la sauvegarde et la restauration du runbook après migration |

Une touche mortelle à la tête annonce un dégât sans rapport stable avec
l'arme : 484, 572, 605 et 730 relevés, contre 31 à 50 pour une touche
normale. `willKill` vient du client du tireur : exempter les touches
mortelles ouvrirait une faille. Les plafonds ne peuvent donc pas encore
être remplis sans risque ; il faut d'abord la mesure de C6 en jeu.

### Preuves du 27 novembre 2026

Le 27 novembre 2026, #90 a été vu en jeu ; les autres preuves viennent de
tests, de piles jetables locales et du code de la CI. C3 et C4 ont été
vérifiés sur un banc de test : un serveur jetable construit depuis `main`
(sans base, `TXADMIN=false`), un vrai client FiveM connecté et une ressource
de test locale, hors dépôt, qui agit côté client.

| # | Résultat | Preuve |
|---|---|---|
| C3 | Anomalie `soin-sans-objet` prouvée en local | En Redzone sans protection, la vie du joueur est baissée à 150 puis, une fois stable et la grâce de 3 s passée, remise de force à 200 côté client, sans objet ni soin accordé ; `gf_audit` émet `gf:anomalie` de type `soin-sans-objet` (`[gf_audit] anomalie soin-sans-objet joueur 1`) ; la remontée de vie de la réapparition, pendant la grâce, n'a déclenché aucune fausse alerte. Reste à mesurer le taux de fausses alertes sur de vraies parties avant toute sanction |
| C4 | Anomalie `state-bag` prouvée en local avec un vrai client | Dans le lobby, le serveur considère le joueur protégé (`gf_protected = true`) ; le client écrit `LocalPlayer.state:set('gf_protected', false, true)` ; le serveur journalise `gf:anomalie` de type `state-bag` (`cle=gf_protected recu=false serveur=true`) et la ligne `[gf_core] anomalie state-bag`, garde `IsProtected = true`, et 2 s plus tard le client relit `gf_protected = true` : la valeur a été rétablie |
| C7 | #90 vu en jeu, #97 prouvé par 43 tests | En jeu, l'adversaire a quitté et l'utilisateur a gagné la manche aussitôt : un départ en sélection ou en placement vidant une équipe termine la manche au passage en live. Les 43 tests de #97 prouvent le forfait d'un match commencé avec deux équipes peuplées dès qu'une équipe n'a plus de joueur, à toute phase y compris la pause entre deux manches, sans changer les manches de test en solo. Reste à voir ce forfait en jeu à deux clients |
| C11 | #100, durcissement du lecteur RPF7 | Traversée de chemin démontrée (une entrée `../x` écrivait hors du dossier de sortie), lectures hors bornes, cycles de répertoires, profondeur des `.rpf` imbriqués limitée à 8, bombe de décompression (512 Mo par fichier, 4 Go au total) ; 14 tests, dont un fuzz déterministe de 2 000 mutations (bibliothèque standard) ; 8 vrais packs extraits à l'identique de l'ancien code |
| C12 | #95, preuve complète en local sur piles jetables | Une base en version 2 (migrations 1 et 2) a migré au démarrage jusqu'à la version 4 ; `scripts/sauvegarder.sh` (code 0), `scripts/restaurer.sh --verifier`, puis extraction et import dans la pile `sol-restore` du runbook. Le test a trouvé un défaut du runbook : le serveur restauré s'arrêtait aussitôt (« Ctrl-C pressed in server console », pas d'entrée standard) ; corrigé dans #95 (`init`, `stdin_open`, `tty`). Après correction : serveur restauré en marche, 15 ressources démarrées, `gf_db` « schéma à jour (version 4) » sans migration rejouée |
| Smoke | #96 : `gf_audit` et `gf_inventory`, auparavant oubliées, sont vérifiées | La liste des ressources vérifiées est lue dans les lignes `ensure gf_` de `server-data/server.cfg` |

Avec la preuve en production du 26/11, C12 passe à ✅ ; la variante « en CI »
de la preuve n'est pas automatisée.

En local, la vie vue par le serveur suit celle du client avec plusieurs
secondes de retard : client 200 et serveur 150, puis client 150 et serveur
200. C'est cohérent avec le refus « mort refusé … : vivant » vu en production
le 26/11 : la mort est vérifiée sur une vie serveur pas encore à jour.

## C1 — Validation des tirs

Les contrôles d'équipement sont actifs. La [procédure de recette](protection-addons.md)
couvre le retour au lobby et la réattribution. Les seuils restent à mesurer.

- **Constat initial** : le handler `weaponDamageEvent` de `gf_core/server.lua` annule
  un tir entre deux modes, sur un joueur protégé ou sur un coéquipier. Il ne
  vérifie pas que `data.weaponType` est l'une des deux armes que le serveur a
  validées pour ce joueur (`S.choice[src]` dans `gf_attack/server.lua`, issu
  de `ResolveSelection`), ni que `data.weaponDamage` est plausible, ni que
  deux touches du même tireur respectent la cadence de l'arme. Les armes sont
  données par le client (`GiveWeaponToPed` dans `gf_core/client.lua`).
- **Faire** : un module pur de validation des tirs, appelé par le handler.
  Arme hors du loadout (Attaque) ou de l'équipement fixe (Redzone,
  `Config.Loadouts`) : refus. Dégât au-dessus du plafond de l'arme pour la
  partie du corps touchée : refus. Intervalle plus court que la cadence de
  l'arme, moins une tolérance réseau : refus. Chaque refus passe par
  `CancelEvent()` et le journal.
- **Matière brute** : les champs que le serveur reçoit à chaque touche
  (`weaponType`, `weaponDamage`, `willKill`, et `hitComponent`, `damageTime`
  à confirmer dans le code de FiveM) ; les valeurs de `weapons.meta` (C6) pour
  les plafonds.
- **Outils** : tests Lua dans `tests/lua/` ; deux clients (`FiveM.exe -cl2`)
  et un testeur humain.
- **Preuve** : sur une manche complète à deux clients, aucun tir légitime
  refusé ; un tir avec une arme hors loadout, donnée en développement par une
  ressource de test, est annulé et journalisé.

## C2 — Journal brut des matchs

- **Constat** : chaque touche est oubliée dès que `lastDamager` est mis à jour.
  `gf_stats_players` ne garde que quatre compteurs (kills, morts, parties,
  victoires). On ne peut ni auditer un kill contesté, ni mesurer un temps pour
  tuer, ni calculer un taux de victoire par map.
- **Faire** : un journal où l'on ne fait qu'ajouter, une ligne par événement :
  touche (refusée comprise, avec sa raison), mort, début et fin de phase, fin
  de manche (map, camp gagnant), arrivée et départ en cours de manche. Clé :
  identifiant de match, numéro de manche, `GetGameTimer()`. Écriture par lots,
  asynchrone. Les compteurs de `gf_stats` en deviennent vérifiables.
- **Matière brute** : les événements que le serveur voit déjà
  (`weaponDamageEvent`, `gf:playerKilled`, fins de phase de `gf_attack` et
  `gf_redzone`).
- **Outils** : table MariaDB (après C12) ou un fichier JSON lines par match
  dans un volume ; le choix se justifie dans la PR (volume, requêtes,
  sauvegarde).
- **Preuve** : un script indépendant recalcule, à partir du seul journal, le
  tableau de fin de match affiché en jeu, à l'identique.

## C3 — Vie et soins contrôlés par le serveur

- **Constat** : `gf_attack:useItem` décompte bien bandages et kevlars côté
  serveur, mais c'est le client qui remet la vie et l'armure
  (`SetEntityHealth`, `SetPedArmour` dans `gf_attack/client.lua`). Le serveur
  ne relit jamais la vie d'un joueur : un client invulnérable, ou qui se
  soigne seul, passe inaperçu.
- **Faire** : un audit côté serveur. Vie et armure relues au fil des touches ;
  une touche `willKill` sans mort qui suit, ou une vie qui remonte sans objet
  utilisé, est journalisée comme anomalie. Pas de sanction automatique avant
  d'avoir mesuré le taux de fausses alertes.
- **Matière brute** : le journal C2 et les valeurs que OneSync réplique au
  serveur (`GetEntityHealth`, `GetPedArmour` côté serveur, à confirmer).
- **Preuve** : aucune anomalie sur une manche normale à deux clients ; une
  anomalie quand une ressource de test force un soin en développement.

## C4 — State bags lus comme vérité ❓

- **Constat** : le handler des tirs lit `Player(victim).state.gf_protected` et
  `.gf_team` pour annuler un tir. Ces valeurs sont écrites par le serveur
  (`state:set(…, true)`), mais un client peut écrire dans ses propres state
  bags répliqués. Si FXServer accepte cette écriture, un joueur peut se
  déclarer protégé ou changer d'équipe aux yeux du serveur.
- **Faire** : d'abord vérifier, sans rien corriger (AGENTS.md : observer
  avant de corriger). En développement, depuis un client :
  `LocalPlayer.state:set('gf_protected', true, true)`, puis lire la valeur
  côté serveur. Si elle a changé : faire lire au serveur ses propres tables
  (`Modes`, `S.team`, un registre des joueurs protégés) et refuser l'écriture
  du client (`AddStateBagChangeHandler`).
- **Matière brute** : la valeur observée ; le traitement des state bags dans
  le code source de FiveM.
- **Preuve** : la valeur lue par le serveur après l'écriture du client.

## C5 — Verrous FXServer et véhicules créés par le serveur

- **Constat** : `server.cfg` ne posait que `sv_scriptHookAllowed 0`, et seuls
  `weaponDamageEvent` et `explosionEvent` étaient contrôlés. Le véhicule de
  mode est créé par le client, en réseau (`CreateVehicle(…, true, false)` dans
  `gf_core/client.lua`), puis son identifiant réseau est envoyé au serveur
  (`gf_core:vehicle`) : cela interdit `sv_entityLockdown strict`.
- **Faire** : créer le véhicule de mode côté serveur
  (`CreateVehicleServerSetter`), le client ne faisant plus que monter dedans.
  Puis poser `sv_enforceGameBuild` (build exigé par les véhicules DLC et les
  tatouages), `sv_entityLockdown`
  (`strict` si tout fonctionne) et `sv_filterRequestControl`, et les exiger
  dans la classe `ConfigurationServeur` de `tests/test_depot.py`.
- **Matière brute** : les messages de FXServer et du client avec chaque
  réglage ; ce qui casse, consigné réglage par réglage.
- **Preuve** : FXServer refuse lui-même un client aux fichiers modifiés et une
  entité créée par un client ; une manche d'Attaque et une partie de Redzone
  se jouent normalement, `/customveh` compris.
- **Avancement (SEC-06)** : lu dans le code public de cfx au commit du build
  installé (38435 : `StateBagPacketHandler.cpp`, `ServerGameState.cpp`), pas
  encore vu en jeu. Posé et exigé par `tests/test_depot.py` :
  - `setr sv_stateBagStrictMode true` : FXServer jette tout state bag écrit par
    un client. Aucun script client du dépôt n'en écrit. L'anomalie `state-bag`
    (C4) ne devrait donc plus apparaître : le garde reste en second rideau ;
  - `set sv_enableNetworkedSounds false` : FXServer rejette le son réseau
    (`NETWORK_PLAY_SOUND_EVENT`) d'un client ; aucun son réseau dans le dépôt ;
  - `Config.NetGuard` (`gf_core/config_serveur.lua`) : une ligne par garde ; un
    événement visant le personnage d'un autre joueur est annulé. Les rafales
    sont plafonnées par joueur ([ADR 0023](adr/0023-debit-reseau.md)).
    Mesurer les refus en jeu pour ajuster les seuils.
- **Protection des ajouts** ([ADR 0028](adr/0028-protection-addons.md)).
  Le niveau 1 tolère les sons et les modifications graphiques reconnues.
  Les explosions par téléphone et les changements d'état d'entité relayés
  par script sont désactivés. Les dons réseau et projectiles sont refusés.
  Il reste à qualifier en jeu les textures intégrées et la livraison privée
  via [Asset Escrow](protection-addons.md). Les originaux publics restent
  réutilisables.
- **Pas posé, et pourquoi** :
  - `sv_entityLockdown` : la voiture des modes naît chez le client, et l'aperçu
    du Casier (`ClonePed` de `gf_menu`) part en réseau par erreur d'argument ;
  - `sv_filterRequestControl` : voir [`pieges-fivem.md`](pieges-fivem.md) § 2 ;
  - `sv_enforceGameBuild` : demande un essai avec un vrai client.
- **Limite** : un tricheur peut mentir sur le type de population ou le script
  d'une entité. Seul le verrou du serveur ferme vraiment cette porte.

## C6 — Équilibrage tiré des fichiers du jeu

- **Constat** : `Config.Weapons` (`gf_core/config.lua`) ne contient que nom,
  libellé, catégorie et munitions, et cite un wiki pour les noms. Personne ne
  connaît le temps pour tuer de chaque arme contre 100 PV et 100 de kevlar.
- **Faire** : pour les 11 armes, le nombre de balles et les millisecondes pour
  tuer, au corps et à la tête, à 10, 25 et 50 m. Ensuite seulement, si des
  écarts sont jugés trop forts, des réglages (`SetWeaponDamageModifier`) dans
  `config.lua`, avec leur source.
- **Matière brute** : les `weapons.meta` du jeu, ceux de base et les dernières
  surcharges des DLC (`Damage`, `HeadShotDamageModifierPlayer`,
  `DamageFallOffRangeMin`, `DamageFallOffRangeMax`, `DamageFallOffModifier`,
  `TimeBetweenShots`). Puis le journal C2 : taux de choix et part des kills
  de chaque arme.
- **Outils** : CodeWalker ou OpenIV pour lire les archives du jeu (jamais
  commitées) ; un script Python pur, testé, qui calcule le tableau.
- **Preuve** : le nombre de balles mesuré en jeu sur une cible à distance
  fixe est celui du tableau.
- **Avancement** : tableau calculé pour le build 1.0.3889.0 dans
  [`equilibrage-armes.md`](equilibrage-armes.md) ; mesure en jeu et part des
  kills (C2) à faire.

## C7 — Manche d'Attaque en machine à états testée

- **Constat** : `gf_attack/server.lua` (801 lignes) mêle les phases
  (`waiting`, `select`, `place`, `live`…) et les natives. Aucun test ne couvre
  le déroulé d'une manche.
- **Faire** : extraire les règles dans un module pur, piloté par des
  événements : arrivée, départ, mort, fin de minuteur, attaquant dans la zone.
  Dans `tests/lua/`, des suites d'événements aléatoires à graine fixe
  vérifient ces invariants :
  - chaque manche se termine ;
  - un seul camp gagne ;
  - aucun score ne dépasse 2 ;
  - un joueur n'est que dans une équipe ;
  - l'écart d'effectif reste au plus de 1 après l'équilibrage sans escouade ; une escouade n'est jamais coupée ;
  - un départ, à n'importe quelle phase, ne bloque pas le match.
- **Preuve** : un défaut posé exprès fait échouer un invariant (sabotage) ; en
  jeu, une manche avec un départ volontaire à chaque phase.

## C8 — Charge et réseau mesurés

Les [mesures par mode](performances.md) couvrent les scripts avec des
joueurs simulés. Dans FXServer, les deux instances de Domination livrent les
mêmes états sur les 500 pas comparés. La capacité en match réel, la latence
et la perte de paquets restent à mesurer sur des clients distincts.

- **Constat** : les matchs d'Attaque visent 16 à 40 joueurs, le serveur a
  48 places. Le smoke de la CI prouve que les ressources démarrent, sans aucun
  client connecté ; aucun temps de tick n'est mesuré.
  `Config.KillCreditWindow = 10` (secondes) est une valeur choisie, pas
  mesurée.
- **Faire** : des mesures de référence sur un match réel ; la fenêtre de
  crédit réglée sur la distribution mesurée du délai entre la dernière touche
  et la mort (C2) ; les scénarios à deux clients rejoués sous 150 ms de
  latence et 2 % de perte. Cfx.re ne fournit pas de client sans écran : la
  vraie montée en charge demande de vrais joueurs (C9).
- **Matière brute** : le profileur de FXServer (`profiler record`, puis
  `profiler view`, lisible dans les DevTools de Chrome) ; le graphe de
  performances de txAdmin (svMain, svSync, svNetwork) ; les lignes
  « hitch warning » du journal ; `resmon` et `netgraph` côté client.
- **Outils** : `FiveM.exe -cl2` ; clumsy (Windows) pour la latence et la
  perte.
- **Preuve** : les chiffres du profileur et de txAdmin sur un match complet,
  sans aucun « hitch warning ».

## C9 — Playtests et équilibre des maps

- **Constat** : aucune donnée de match réel n'est gardée ; l'équilibre d'une
  map d'Attaque se juge sur impression.
- **Faire** : des playtests planifiés et enregistrés (journal C2 et vidéo).
  Pour chaque map, le taux de victoire de l'attaque avec son intervalle de
  confiance ; un questionnaire court aux joueurs.
- **Repères** : l'intervalle de confiance à 95 % fait environ ±10 points sur
  100 manches et ±5 points sur 400. Une map à 65 % sur 400 manches est
  déséquilibrée ; 55 % sur 100 manches ne permet aucune conclusion.
- **Preuve** : les données des joueurs, pas l'avis de l'auteur.

## C10 — Une seule commande de vérification

- **Constat** : la CI enchaîne `bash scripts/verifier.sh` et
  `python -m unittest discover -s tests -v`. En local, chaque outil absent est
  « ignoré ». Sur le poste de développement, le 26 novembre 2026 (Git Bash),
  6 contrôles (JSON, shellcheck, actionlint, hadolint, gitleaks, ruff) ont été
  sautés sur les 11 étapes du script, qui a conclu quand même « Toutes les
  vérifications statiques sont passées ». Les tests
  Lua et Node sont sautés (`skipTest`) quand `lua5.4` ou `node` manque.
- **Faire** : une commande unique, appelée telle quelle par la CI, qui échoue
  si un outil manque ; les outils installés en local, ou la commande lancée
  dans l'image de la CI par Docker.
- **Preuve** : la CI et le poste local affichent la même liste d'étapes
  exécutées.

## C11 — Mutation, propriétés et fuzzing

- **Constat** : aucun test de mutation, de propriété ni de fuzzing.
  `scripts/ajouter_vehicule.py` lit des packs fournis par des tiers (dossiers,
  `dlc.rpf` décompressé avec `zlib`) : c'est l'entrée non fiable du dépôt.
- **Faire** : mutation des lignes changées avant chaque fusion (mutmut,
  Stryker, à la main pour le Lua) ; Hypothesis sur les fonctions de lecture de
  pack et une cible atheris lancée chaque nuit en CI ; propriétés de la
  machine à états (C7).
- **Preuve** : le score de mutation des lignes changées dans chaque PR ; un
  corpus de fuzz qui ne fait rien planter.

## C12 — Migrations de schéma

- **Constat** : `docker/db/init/` ne s'exécute que sur un volume vide. Une
  nouvelle table (profil, monnaies : [`must-have.md`](must-have.md) § 1)
  n'arriverait jamais sur la base de production existante sans commande
  manuelle.
- **Faire** : des migrations numérotées et une table de version, appliquées
  au démarrage ou par `scripts/deployer.sh`, testées en CI sur une base créée
  par la version précédente.
- **Preuve** : en CI, une base de la version précédente migre vers le schéma
  attendu ; la sauvegarde puis la restauration du runbook passent après
  migration.

## C13 — Suivi d'oxmysql

- **Constat** : `oxmysql` 2.14.3 est recopié dans
  `server-data/resources/[standalone]/` ; Dependabot ne le suit pas.
- **Faire** : noter sa source et sa version, et les vérifier par un test ;
  surveiller les versions et les avis de sécurité du dépôt amont ; mettre à
  jour par une PR dédiée.
- **Preuve** : la version installée correspond à celle notée, et aucun avis
  de sécurité ouvert ne la concerne.

## C14 — Rendu du lobby comparé à une référence

- **Constat** : le rendu du lobby se juge sur des captures
  (`scripts/capturer-jeu.ps1`) regardées à l'œil.
- **Faire** : des images de référence versionnées ; une comparaison SSIM
  (scikit-image), avec un masque sur le personnage animé et un seuil fixé ;
  un échec au-delà du seuil.
- **Preuve** : le chiffre de similarité, pas un avis.

## C15 — Documentation contradictoire

- **Constat** :
  - [`docs/README.md`](README.md) dit que la protection de `main`
    « reste à activer » sur un dépôt privé ; le ruleset « Protection de main »
    est actif et le dépôt est public (vérifié avec l'API GitHub en novembre
    2026) ;
  - [`CONTRIBUTING.md`](../CONTRIBUTING.md) § 7 exige « 1 approbation » ;
    [`AGENTS.md`](../AGENTS.md) § 6 dit que le ruleset n'en exige pas ;
  - [`architecture.md`](architecture.md), « Limites connues », dit que la
    logique Lua n'a pas de tests unitaires ; `tests/lua/` en contient.
- **Faire** : une PR `docs` qui aligne ces trois points sur l'état réel.
- **Preuve** : `gh api repos/quentingimenez/SOL/rulesets` et le
  contenu de `tests/lua/`.

## C16 — Délais, boucles par image et taille des fichiers

Les [tests de performance](performances.md) couvrent désormais les parcours
de joueurs, de zones et de véhicules, les drapeaux, les murs, le viseur,
le rechargement et les caméras. Le relevé comparable de `resmon` en partie
complète et le découpage des grands fichiers restent ouverts.

- **Constat** :
  - `gf_attack` mesure ses délais avec `os.time()`, à la seconde près ;
  - 24 appels `Wait(0)` dans les ressources `gf_*`, à justifier un par un ;
  - `gf_lobby/server.lua` (1 527 lignes avant découpage), `gf_lobby/client.lua`
    (1 172), `gf_attack/server.lua` (775) et `gf_attack/rules.lua` (693)
    dépassaient le seuil de la règle A6 (relevé du 28 novembre 2026). En #133,
    `gf_lobby/server.lua` est découpé en `etat.lua`, `fichier.lua`,
    `escouade.lua` et `lancement.lua` ; les autres restent au-dessus et le
    cliquet de C20 les empêche de grossir.
- **Faire** : passer les délais à `GetGameTimer()` pendant C7 ; mesurer chaque
  `Wait(0)` avec `resmon` et allonger l'attente hors des moments qui en ont
  besoin ; découper ces fichiers quand on y travaille, dans une PR `refactor`.
- **Preuve** : `resmon` au repos, avant et après.

## C17 — Registre des contrats entre ressources

- **Constat** : environ la moitié des appels entre ressources ne sont pas
  dans les `fxmanifest.lua` (16 fichiers passent par `GetResourceState` et
  `pcall`) ; le bus `gf:*` compte environ 17 événements, dont 3 décrits dans
  [`evenements-serveur.md`](evenements-serveur.md), et plusieurs ont deux
  émetteurs ; les state bags et le protocole `gf_lobby:menuOverlay` ne sont
  écrits nulle part. `tests/test_evenements.py` ne couvre que les
  événements client → serveur.
- **Faire** : un `contrat.json` par ressource `gf_*` (exports fournis et
  consommés, événements émis et écoutés, state bags écrits et lus, calques
  NUI, tables possédées, dépendances dures et optionnelles, dette connue) ;
  `scripts/contrats.py` qui extrait ces faits du code et génère
  `docs/contrats.md` ; `tests/test_contrats.py` : le code et le registre
  concordent dans les deux sens, toute consommation a un fournisseur, toute
  dépendance dure est dans le manifeste, la documentation générée est à
  jour.
- **Matière brute** : le code des ressources, `server.cfg`, les manifestes.
- **Outils** : expressions régulières dans l'esprit de
  `tests/test_evenements.py`, bibliothèque standard Python.
- **Preuve** : sabotage — un export non déclaré, un appel à un export
  inexistant et un nouvel événement `gf:*` non déclaré font chacun échouer
  le test avec un message clair.

## C18 — Harnais Lua partagé

- **Constat** : les 33 fichiers de `tests/lua/` (environ 9 800 lignes)
  recopient chacun leurs assertions, leurs compteurs et leur faux FiveM
  (événements, exports, horloge, threads, NUI), avec des différences d'un
  fichier à l'autre ; les noms ne suivent pas une convention
  (`*_test.lua` ou non) ; les suites Lua tournent deux fois (étape 5b de
  `scripts/verifier.sh` et `tests/test_lobby_nui.py`).
- **Faire** : `tests/lua/lib/assert.lua` et `tests/lua/lib/fivem.lua` (bac à
  sable qui charge un vrai fichier de ressource : bus d'événements, exports,
  horloge pilotable, threads pas à pas, state bags, NUI, fichiers de
  ressource) ; découverte limitée aux fichiers de premier niveau ; trois
  tests représentatifs migrés ; règle « un test touché est migré » ; un seul
  lancement des suites Lua.
- **Matière brute** : les faux FiveM existants, à unifier sans perdre
  d'assertion.
- **Outils** : `lua5.4` de l'image de vérification.
- **Preuve** : les tests migrés passent ; un sabotage du code produit (pas du
  harnais) les fait échouer.

## C19 — Démarrage sans erreur de script et scénarios console

Les [scénarios de refus de lancement](tests.md#scénarios-console-dattaque)
distinguent les deux configurations du vote. Sur un serveur vide, utiliser
`manche-attaque-confirmation.json` avec le réglage par défaut. Le scénario
`manche-attaque.json` vise le lancement direct sans confirmation.

- **Contrôle du démarrage**. Une ressource peut démarrer puis échouer
  à la première exécution. Le job `smoke` appelle désormais
  `scripts/verifier-journal-serveur.sh <journal>`. Le code 1 signale une
  erreur de script et le code 2 un journal absent ou vide.
- **Essais de développement**. `scripts/scenario.py` envoie les commandes
  par `scripts/fivem_rcon.py` et vérifie les nouvelles lignes du journal.
  Les trois scénarios couvrent le redémarrage de `gf_attack` et les deux
  refus de lancement sur serveur vide.
- **Matière brute** : journaux du serveur de développement et de la CI.
- **Outils** : `scripts/fivem_rcon.py`, Docker Compose de développement.
- **Preuve** : le script sort en code 1 sur la fixture fautive et 0 sur la
  propre ; un scénario dont l'attente est fausse échoue.

## C20 — Documentation tenue par les tests

- **Constat** : trois jours après le début du projet, la table des
  ressources de [`architecture.md`](architecture.md) en oublie sept, l'ordre
  de démarrage quatre, [`debug-test.md`](debug-test.md) parle de « six
  ressources », [`docs/README.md`](README.md) n'indexe pas tous les
  documents, et la liste `RESSOURCES_SOL` de `tests/test_depot.py`
  oublie cinq ressources ; aucune garde n'empêche un fichier de dépasser
  600 lignes (A6).
- **Faire** : dériver la liste des ressources de `server.cfg` dans les
  tests ; vérifier la table et l'ordre de démarrage de `architecture.md` et
  l'index de `docs/README.md` ; un cliquet de taille (fichiers tolérés avec
  leur taille maximale, qui ne peut que baisser) ; corriger les documents
  périmés que ces tests trouvent.
- **Matière brute** : `server-data/server.cfg`, l'arborescence `docs/`.
- **Outils** : `unittest`.
- **Preuve** : ajouter une ligne `ensure gf_essai` sans documenter la
  ressource, ou allonger un fichier toléré, fait échouer la vérification.

## C21 — Mesure du flux de correctifs

- **Constat** : la part de correctifs (24 pour 25 fonctionnalités sur 60
  commits) a été comptée à la main ; rien ne dit si la méthode la fait
  baisser.
- **Faire** : `scripts/mesurer_flux.py`, en lecture seule sur `git log` :
  nombre de commits par type, rapport correctifs / fonctionnalités,
  correctifs par portée, correctifs qui suivent une fonctionnalité de la
  même portée de moins de N jours (7 par défaut), en texte ou en JSON.
- **Matière brute** : l'historique de `main` (titres en Conventional
  Commits).
- **Outils** : bibliothèque standard Python ; tests sur un dépôt Git
  temporaire.
- **Preuve** : le décompte du script concorde avec `git log` : 25
  fonctionnalités et 24 correctifs sur les 60 commits qui finissent à
  `8efec29` ; 24 et 22 sur les 60 derniers commits au 28 novembre 2026, après
  la fusion de la méthode (#128).

## C22 — Calques NUI possédés par gf_ui

- **Constat** : gf_admin, gf_maps, gf_menu et gf_vehicles émettent
  `gf_lobby:menuOverlay` pour masquer le lobby sous leur page ; le protocole
  n'est écrit nulle part. Quatre correctifs ont porté sur des pages ou
  effets NUI restés affichés ou mal superposés (#18, #63, #65, #117).
- **Faire** : une pile de calques dans gf_ui (`PushLayer`, `PopLayer`,
  événement de changement) ; gf_lobby, gf_menu, gf_maps, gf_admin et
  gf_vehicles l'utilisent ; `gf_lobby:menuOverlay` disparaît.
- **Matière brute** : les appels à `SetNuiFocus` et `menuOverlay` des
  ressources.
- **Outils** : harnais Lua (C18), `scripts/capturer-jeu.ps1`, clic NUI.
- **Preuve** : chaque page ouverte depuis le lobby, depuis le menu pause et
  pendant un match, une capture par situation, avant et après.

## C23 — gf_core sans connaissance des modes

- **Constat** : gf_core appelle `exports.gf_attack:CanJoin()`, expose
  `UpdateRedzoneWeapons` et nomme les ressources des modes dans sa
  configuration ; gf_attack et gf_redzone dépendent de gf_core : cycles au
  fonctionnement. `gf_core/server.lua` fait 913 lignes.
- **Faire** : un point d'enregistrement `RegisterMode(nom, contrat)` dans
  gf_core ; gf_attack et gf_redzone s'y enregistrent ; remplacement de
  `UpdateRedzoneWeapons` par une fonction générique ; registre des contrats
  mis à jour.
- **Matière brute** : `gf_core/server.lua`, `gf_core/config.lua`, les
  appels des modes.
- **Outils** : harnais Lua, scénarios console (C19).
- **Preuve** : le registre ne montre plus de cycle gf_core ↔ mode ;
  rejoindre chaque mode et changer d'arme en Redzone, vus en jeu par un
  humain.

## C24 — Utilitaires communs et données d'armes exposées

- **Constat** : `gf_core/rate_limit.lua` n'est utilisé que par gf_core ;
  gf_lobby, gf_menu et gf_thumbs écrivent chacun leur délai entre deux
  requêtes. Le marqueur de plantage en KVP existe deux fois (gf_core,
  gf_thumbs). gf_inventory lit les `weapons.meta` de gf_weapons avec
  `LoadResourceFile`.
- **Faire** : le limiteur de débit et le marqueur de plantage exposés par
  la plateforme et repris par ces ressources ; gf_weapons expose les
  données d'armes dont gf_inventory a besoin.
- **Matière brute** : les limiteurs existants et leurs valeurs, à conserver.
- **Outils** : harnais Lua (C18).
- **Preuve** : mêmes refus aux mêmes cadences qu'avant (tests T2) ; casier
  et accessoires inchangés en jeu.

## C25 — Killcam refaite proprement

- **Constat** (avant la livraison) : la killcam vidéo (ADR
  [0006](adr/0006-killcam-video.md)) était coupée (`Config.Video.Enabled =
  false`, 30 novembre 2026) : en attaque de zone, le jeu du tueur plantait au
  moment du kill, quand le serveur lui demandait d'encoder son clip. Seul le
  rejeu de données jouait, en repli.
- **Faire** : les étapes de l'ADR [0012](adr/0012-killcam-video-pov.md) :
  1. capture avec HUD et heure (faite) ; 2. envoi par morceaux et mémoire
  serveur (faite) ; 3. lecteur de la victime et retrait du rejeu de données
  (faits) ; 4. accès admin (fait) ; 5. essais à deux joueurs et plus (à
  faire). Ne jamais charger le jeu du tueur au moment du kill.
- La capture continue conserve les images encodées sur le poste du tireur.
  Le [transfert binaire](adr/0026-killcam-binaire.md) relaie les morceaux de
  128 Kio au fil de l'arrivée. Le lecteur WebCodecs sert à la victime et à
  la relecture des archives en RAM (commande `/killcams` et bouton F10).
  Voir le [guide](killcam.md). Le [scénario à deux joueurs](tests.md#killcam-à-deux-joueurs)
  de l'étape 5 reste à valider en jeu, notamment quand le direct se ferme
  pendant l'envoi d'un clip.
- **Matière brute** : `gf_killcam/capture.lua`, `html/capture.js`, rapports
  de plantage du tueur (signature `GTA5_b3889.exe+…`) à récupérer en test.
- **Outils** : test à deux joueurs (T6), journal client
  (`scripts/journal_client.py`).
- **Preuve** : deux joueurs s'entretuent et se tuent normalement en attaque et
  en redzone, sans plantage ni chez le tueur ni chez la victime.

## C26 — Image du bot Discord publiée et suivie

- **Constat** : le bot Discord (`discord-bot/`, ADR
  [0008](adr/0008-bot-discord.md)) se construit sur la machine qui le lance :
  la CI ne publie pas son image sur GHCR, et Dependabot ne suit ni ses
  dépendances `npm` ni son image de base `node`.
- **Faire** : dans une PR dédiée (fichiers `.github/`), construire et publier
  l'image du bot dans `docker.yml`, l'utiliser par digest dans
  `docker-compose.prod.yml`, ajouter les écosystèmes `npm` et `docker` de
  `/discord-bot` à `.github/dependabot.yml`.
- **Matière brute** : `discord-bot/Dockerfile`, `discord-bot/package-lock.json`.
- **Outils** : `scripts/verifier-docker.sh` (hadolint lit déjà le Dockerfile).
- **Preuve** : une PR Dependabot `npm` ouverte pour `discord-bot/` ; le
  déploiement de production tire l'image du bot sans dossier `discord-bot/`.
- **Livré** : job `bot` de `docker.yml` (image
  `ghcr.io/quentingimenez/sol-discord-bot`, scan Trivy), écosystèmes
  `npm` et `docker` de `/discord-bot` dans Dependabot, image tirée par
  `docker-compose.prod.yml` (`DISCORD_BOT_IMAGE_REF` pour un digest) et
  gabarit Unraid `deploy/unraid/SOL-DiscordBot.xml`
  ([runbook](runbooks/deploiement-unraid.md#bot-discord)). Reste la preuve :
  première PR Dependabot `npm` et premier démarrage sur Unraid.

## C27 — Poids du pack de voitures pour les joueurs

- **Constat** : les 168 voitures de `carspack` (ADR
  [0009](adr/0009-pack-voitures-hors-git.md)) font télécharger environ 3,3 Go
  à chaque joueur à sa première connexion. Au démarrage, FXServer signale 489
  modèles de plus de 16 Mo en mémoire (`Asset carspack/… uses … MiB`).
- **Faire** : mesurer en jeu le temps de connexion et les chargements de
  modèles (voitures invisibles quelques secondes) ; si besoin, alléger les
  textures les plus lourdes (`.ytd` en 2K/1K) ou retirer des voitures de
  `scripts/carspack_selection.txt`.
- **Matière brute** : journal de démarrage de FXServer, `vehicules.json`.
- **Outils** : `scripts/journal_client.py`, `scripts/mesurer_flux.py`.
- **Preuve** : connexion d'un joueur neuf chronométrée, et aucune voiture
  invisible ou plantage au chargement en redzone.

## C28 — Règle de dégâts d'un mode non évaluable

- **Constat** : le registre des modes (`gf_core/modes.lua`) autorise les
  dégâts quand aucune définition n'est enregistrée pour le mode, ou quand
  l'invocateur lève une erreur : depuis SEC-05 l'erreur est écrite en console
  et `Config.ModeRuleErrorAction = 'refuser'` annule le dégât (`'accepter'` par
  défaut). Pendant le `restart` de `gf_redzone`,
  la règle de zone n'existe donc plus : les tirs redeviennent libres. Le
  correctif du kill hors zone ferme le cas d'une victime non résolue tant que
  la définition est enregistrée (voir #`gf_core/server.lua`, branche
  `victime-inconnue`), pas celui du mode momentanément retiré.
- **Faire** : au retrait d'un propriétaire, mémoriser la règle de dégâts de
  chaque mode retiré (`allowDamageExport`) et refuser les dégâts tant qu'un
  mode qui en portait une n'est pas réenregistré ; une erreur d'invocateur
  refuse aussi pour ces modes (passer le réglage à `'refuser'`). Mettre à jour
  le commentaire du module et `tests/lua/core_modes_test.lua`.
- **Matière brute** : `gf_core/modes.lua`, `gf_core/server_modes.lua`,
  journal d'un `restart gf_redzone` pendant un match.
- **Outils** : tests Lua (`tests/lua/core_modes_test.lua`), scénarios console
  (C19).
- **Preuve** : test unitaire où un mode retiré portant `allowDamageExport`
  refuse les dégâts ; en jeu, un `restart gf_redzone` pendant un match ne
  rend aucun joueur tuable hors zone.

## C29 — Suite du pass de combat : quêtes et menu pause

- **Constat** : le pass de combat v1 (ADR
  [0014](adr/0014-pass-de-combat-v1.md)) ne crédite de l'XP que pour les
  éliminations, les parties et les victoires (`gf:modeKill`,
  `gf:matchEnded`), et sa fenêtre n'existe que dans le hub du lobby
  (`gf_lobby`, vue `pass`). L'onglet du panneau F10 (`gf_menu`) reste
  « BIENTÔT DISPONIBLE », et aucune quête du jour n'existe.
- **Faire** : des quêtes quotidiennes (une table `gf_pass_quests`, un
  tirage par joueur et par jour, de l'XP en récompense) ; l'onglet pass du
  panneau F10 qui ouvre la même vue que le hub ; décider en ADR si les
  récompenses de quête passent par les trèfles.
- **Matière brute** : le protocole `gf_pass:pass`/`gf_pass:hub` de la v1 ;
  la table d'entrée morte de `gf_menu` ; le calendrier de saison
  (`GFPass.saison`).
- **Outils** : harnais Lua (C18), scénarios console (C19).
- **Preuve** : une quête terminée crédite son XP en jeu ; la fenêtre F10
  affiche la même progression que le hub, vue par deux clients.

## C30 — Pile modale morte de la personnalisation du lobby

- **Constat** : `gf_lobby/html/js/customization.js` monte bien les cinq onglets
  de `#main-nav` (`mount`, vivant). En revanche la pile de la fenêtre modale
  (branche de `makeTab` pour les onglets non `hub`, `openModal`,
  `buildModal`, `makeArt`, `closeModal`, `trapTab`) est inatteignable : tous
  les onglets ont `action: 'hub'`, et `window.Customization` (`open`, `close`)
  n'a aucun appelant dans le dépôt. La feuille
  `gf_lobby/html/css/customization.css` garde les règles de cette modale
  (`cust-dialog`, `cust-backdrop`, `cust-art`).
- **Faire** : recenser les règles CSS de la modale, puis retirer la pile
  modale, `window.Customization` et ces règles, sans toucher à `mount` ni aux
  onglets. Si la personnalisation revient dans le lobby, la rebâtir sur une
  vue du hub (`Hub.register`), pas sur une modale.
- **Matière brute** : `gf_lobby/html/js/customization.js`,
  `gf_lobby/html/css/customization.css`, la balise de chargement dans
  `gf_lobby/html/index.html` et la liste des fichiers de
  `gf_lobby/fxmanifest.lua`.
- **Outils** : recherche de références dans le dépôt (`rg`) ; scénario
  console (C19) et contrôle NUI (`python scripts/verifier_nui.py`) pour la
  barre d'onglets.
- **Preuve** : aucune référence restante à `window.Customization` ni aux
  fonctions de la modale ; après retrait, la barre d'onglets s'ouvre dans le
  lobby, sans erreur de script dans le journal client.

## C31 — Motifs de débit de `gf_stats/trefles.lua`

- **Constat** : `trefles.lua` porte les motifs que la boutique a corrigés (ADR
  [0015](adr/0015-boutique-v1-sans-paiement-reel.md), `gf_stats/boutique.lua`).
  Dans `openCrate`, le verrou `ouverture[src]` est posé avant le débit (l. 221),
  et le `requete` local (l. 41-47) n'a pas de délai de garde : si la base ne
  répond pas, le verrou ne se libère qu'à la déconnexion (`playerDropped`).
  Une erreur synchrone du débit (`suite(nil)`) est annoncée « Pas assez de
  trèfles pour cette ouverture » (l. 227-229). Le remboursement (l. 248-252)
  n'est pas contrôlé : si son appel échoue, le joueur ne reçoit aucune réponse
  et le prix reste débité sans objet remis, sans trace. L'écriture de
  `gf_crate_openings` (l. 242-244) ignore aussi son échec. La remise
  (`remettre`) bénéficie du correctif F7 de `gf_inventory:grantWeapon` sans
  modification du module.
- **Faire** : appliquer à `trefles.lua` les règles de `boutique.lua` : délai de
  garde sur chaque requête, verrou par jeton, panne distinguée d'un solde
  insuffisant, remboursement contrôlé avec alerte serveur en cas d'échec,
  journal avec alerte. Une PR dédiée, avec un test de régression vu rouge sur
  le code d'avant.
- **Matière brute** : `gf_stats/trefles.lua` (`openCrate`, `remettre`, `fin`),
  `gf_stats/boutique.lua` comme modèle, `gf_inventory/server.lua`
  (`grantWeapon`).
- **Outils** : tests Lua (`tests/lua/stats_trefles_exports_test.lua` à
  étendre, harnais de `tests/lua/boutique_server_test.lua`).
- **Preuve** : un test où la base ne répond pas pendant un débit de caisse
  vérifie que le joueur reçoit une panne, que le verrou se libère après le
  délai, et qu'aucun trèfle n'est perdu ni dupliqué ; en jeu, une caisse
  ouverte pendant une coupure de base ne fait ni perdre ni dupliquer de
  trèfles.

## C32 — Scène du lobby refaite à chaque état, côté page et créateur

Les états identiques ne replacent plus le créateur et ne reconstruisent plus
les cartes de l'escouade. Les contrôles Lua et JavaScript sont décrits dans
[les mesures du lobby](performances.md). Il reste à observer le formulaire
pendant une vraie évolution de file avec plusieurs joueurs.

- Avant cette optimisation, chaque état réinitialisait le formulaire du
  créateur et reconstruisait le profil, l'escouade et les modes. Les essais
  suivants couvrent les chargements de modèle en cours et les changements
  de file avec des joueurs simulés.
- `tests/lua/lobby_scene_test.lua` exerce `gf_lobby/client.lua` et le
  maintien de la scène. `tests/js/lobby_file.test.js` vérifie le formulaire,
  les cartes et leurs actions lors d'un changement d'état.
- **Outils** : `scripts/verifier_nui.py` (capture avant/après), `resmon` au lobby.
- **Preuve** : trente états reçus au lobby sans à-coup (`resmon` avant et
  après) ; un créateur ouvert pendant un changement de file garde son formulaire.

## C33 — Armes trop lourdes en mémoire

- **Constat** (mesuré le 2 décembre 2026, 1 872 fichiers de `gf_weapons/stream`, avant
  #204 qui retire 62 armes ; après : 1 268 modèles, 10,4 Gio en mémoire, 2,5 Go sur le
  disque, 243 fichiers > 16 Mio, 65 > 32, 10 > 64, armes et véhicules compris) :
  - 16,1 Gio en mémoire, pour 3,9 Go sur le disque ;
  - 369 fichiers dépassent 16 Mio, 128 dépassent 32, 22 dépassent 64 ; le pire
    prend 199 Mio ;
  - une arme (modèle, textures, un chargeur) pèse 35 Mio en moyenne. Voir 30 armes
    différentes demande 1 061 Mio ;
  - le calcul est sûr : chaque `.ydr` et `.ytd`, une fois décompressé, a exactement
    la taille annoncée au début du fichier.
- **D'où vient le poids** :
  - 12,3 Gio en mémoire graphique, pour l'essentiel des textures, et 3,9 Gio en
    mémoire système (la forme 3D) ;
  - 830 textures ne sont **pas compressées** (A8R8G8B8). Elles font 3,8 Gio à elles
    seules, 4 fois plus qu'en DXT5 ;
  - 3 575 textures de 256 px ou plus n'ont pas de versions réduites (mipmaps) :
    elles scintillent de loin.
- **Livré** : aucun nouveau fichier au-dessus de 32 Mio (scripts d'ajout et CI) ;
  65 exceptions pour l'existant (64 fichiers d'armes, 1 de voiture) ; rapport
  `scripts/poids_modeles.py` ([guide](ajouter-un-modele.md)). Aucun modèle n'a
  changé. Le seuil de 32 Mio est une décision à formaliser en ADR.
- **Faire** : alléger l'existant par étapes. Chiffres calculés texture par texture
  (le même calcul sur les fichiers actuels donne 2 % de moins que la réalité). La
  dernière colonne est un avis, à confirmer en jeu :

  | Étape | Textures à refaire | Mémoire totale | Fichiers > 16 / > 32 Mio | 30 armes | Ce qui se perd à l'image |
  |---|---|---|---|---|---|
  | Aujourd'hui | — | 16,1 Gio | 369 / 128 | 1 061 Mio | — |
  | 1. Compresser les textures brutes des 128 fichiers > 32 Mio | 214 (77 fichiers) | 14,2 Gio | 335 / 69 | 951 Mio | presque rien : dégradés un peu moins fins de très près |
  | 2. Pareil pour tous les fichiers | 830 (314 fichiers) | 12,8 Gio | 261 / 69 | 875 Mio | pareil |
  | 3. Puis 2048 px au plus, 1024 pour un chargeur | 1 307 (563 fichiers) | 10,5 Gio | 176 / 31 | 718 Mio | petites gravures moins nettes dans le casier |
  | 4. Puis 1024 px au plus, 512 pour un chargeur | 2 548 (870 fichiers) | 7,4 Gio | 81 / 18 | 494 Mio | gravures et logos flous en visée et dans le casier |

  Ordre conseillé : étape 1, essai en jeu, puis 2 et 3. L'étape 4 se voit : elle
  demande l'accord de l'utilisateur, avec des captures avant/après. Pour n'alléger
  que les 128 fichiers > 32 Mio à 1024 / 512 px : 460 textures, 12,0 Gio, 805 Mio
  pour 30 armes.
- **Ce que les textures ne régleront pas** : 18 fichiers restent au-dessus de
  32 Mio après l'étape 4, dont 12 à cause de la seule forme 3D (`rcm4.ydr` : 60 Mio).
  Il faut un modèle plus simple, ou retirer ces armes.
- **Outils** : rien de prêt n'est installé sur le poste (ni OpenIV, ni CodeWalker,
  ni texconv ; Blender 5.1 sans Sollumz). Deux chemins, durées estimées :
  - **OpenIV ou CodeWalker**, à installer par l'utilisateur. Le plus sûr, mais à la
    main : environ 5 minutes par fichier, donc 6 heures et demie pour l'étape 1
    (77 fichiers) et 26 heures pour l'étape 2 (314 fichiers) ;
  - **un script du dépôt**, deux à trois jours de travail. Lire un `.ytd` marche déjà
    en Python (7 198 textures lues sans erreur). Pillow 13, déjà installé, lit et
    écrit DXT1 et DXT5 (pas BC7) ; la qualité de sa compression n'est pas mesurée.
    Reste à coder l'**écriture** du `.ytd` et du `.ydr` (pages et adresses), environ
    300 lignes plus les tests. Risque : un fichier mal écrit fait planter le jeu,
    comme en #66. Chaque arme du premier lot se vérifie donc en jeu.
- **À savoir avant** : chaque fichier réécrit grossit l'historique Git (les 128 plus
  lourds font 1,2 Go aujourd'hui). Retirer d'abord les fichiers en double évite du
  travail inutile.
- **Matière brute** : `py scripts/poids_modeles.py --limite 0`.
- **Preuve** : le rapport avant/après ; `poids_modeles.json` qui rétrécit ; aucun
  `Asset gf_weapons/… uses … MiB` au-dessus de 32 au démarrage de FXServer ; chaque
  arme modifiée vue en jeu (en main, en visée, chargeur, casier).
- **Voir aussi** : `scripts/installer_carspack.py` juge encore les fichiers lourds
  d'après leur taille sur le disque (C27).

## C34 — Modèles d'armes en double

- **Constat** (après #204, qui retire 62 armes) : 314 fichiers en trop dans
  `gf_weapons` (358,3 Mo) avant la livraison ci-dessous, 292 après (339,4 Mo).
  Surtout des chargeurs copiés pour chaque coloris (177 fichiers, 275,9 Mo).
  Mesure : `py scripts/doublons_modeles.py`.
- **Livré** : 22 fichiers `_hi.ydr` identiques au modèle normal retirés
  (18,9 Mo), dont l'arme n'a plus aucune haute qualité (les `+hi.ytd` étaient
  déjà retirés par #201). Contrôle qui refuse tout nouveau doublon et toute haute
  qualité inutile.
- **Faire**, un essai à la fois, chacun dans sa PR :
  1. **Haute qualité restante** : 4 `_hi.ydr` identiques dont le `+hi.ytd`
     diffère (6,2 Mo). Pas les véhicules ([pièges § 10](pieges-fivem.md)).
  2. **Textures de chargeurs partagées** : plusieurs `txdName` vers une seule
     `.ytd` (162 Mo au plus). Le dépôt le fait déjà pour 23 fichiers, dont
     `silencerpaj.ytd` partagé par trois accessoires.
  3. **Modèles de chargeurs partagés** : plusieurs composants avec le même
     `<Model>` (93,3 Mo au plus). À évaluer seulement après les textures.
- **Essai en jeu** (humain, T6), avant et après, sur une copie locale :
  1. noter `strmem` et la taille de `server-cache-priv` avant le changement ;
  2. changer **une** famille : dans `WEAPON_DEAGLEDRUMBLUE`, mettre
     `<txdName>w_pi_deagledrum_mag1</txdName>` pour le modèle
     `w_pi_deagledrumblue_mag1`, puis supprimer
     `w_pi_deagledrumblue_mag1.ytd` (3,5 Mo) ;
  3. recréer le serveur, quitter FiveM complètement, se reconnecter ;
  4. avec cette arme **seule** (sans avoir sorti l'arme `DEAGLEDRUM`) : vue à la
     première personne, vue épaule, rechargement, arme au sol, inspection de
     près. Le chargeur doit être texturé, ni blanc, ni noir, ni damier ;
  5. sortir et ranger dix fois les deux armes, puis revenir au lobby et
     repartir : même résultat, aucun message rouge en F8 ;
  6. un second joueur regarde l'arme dans les mains du premier, à 1 m, 10 m et
     50 m ;
  7. seulement si tout passe : étendre à la famille (10 coloris, 35,5 Mo), puis
     aux 10 autres copies identiques d'autres pistolets (35,5 Mo), en refaisant 3 à 6
     sur trois armes tirées au hasard.
  Pour la haute qualité : même essai sur `w_ar_blackflagar`, dont le `+hi.ytd`
  identique au normal a été retiré par #201 alors que son `_hi.ydr` diffère (cas
  non prouvé, [pièges § 10](pieges-fivem.md)).
- **Matière brute** : `scripts/doublons_modeles.txt`.
- **Outils** : `scripts/doublons_modeles.py`, `scripts/journal_client.py`.
- **Preuve** : captures avant et après identiques, aucun avertissement dans le
  journal client, baisse mesurée de `strmem`.

## C35 — Contrôle de position et plafond de pause (SEC-07, SEC-10)

- **Constat** : aucun contrôle de déplacement côté serveur. `gf_attack` et
  `gf_redzone` ne comparent jamais la position d'un joueur à la précédente ; les
  règles de zone d'Attaque (dégâts hors zone, zone fermée pendant le placement)
  sont dans `gf_attack/client.lua`. En Attaque, le chrono se met en pause sans
  limite tant qu'un attaquant est dans la zone (`gf_attack/rules.lua`).
- **Fait** : `gf_audit/position.lua`, module pur à réserve de mètres, et une seule
  boucle de `gf_audit` par seconde pour les joueurs en Attaque et en Redzone
  (`Config.Audit.position` dans `gf_audit/config.lua`). Une anomalie
  `deplacement-impossible` va à `gf:anomalie`, donc au journal, au plus une fois
  toutes les 10 s par joueur. Aucune sanction. Exceptions : apparition, téléportation
  admin, spectateur, mort (killcam comprise), sortie de véhicule (4 s), chute
  (seules les montées à pied sont contrôlées en altitude), relevé en retard et coupure réseau. Plafond de pause de manche :
  `Config.MaxPauseEnabled`, désactivé par défaut.
- **Coût compté hors jeu (harnais Lua, natifs non exécutés)** : 9 appels natifs par joueur et par seconde à pied, 11 en
  véhicule (`tests/lua/audit_server_test.lua`) ; aucun export ni liste de joueurs
  dans la boucle.
- **Reste à faire** : (1) mesurer les fausses alertes en jeu avant toute sanction
  (C3) ; (2) décider du plafond de pause et de sa valeur (120 s proposées), décision
  de l'utilisateur ; (3) contrôle de zone côté serveur : sortie de zone, pose hors
  zone ; (4) SEC-10 : ne compter que les attaquants vivants, dans le monde de la
  manche et à une hauteur plausible.
- **Preuve** : `tests/lua/audit_position_test.lua` (cas honnêtes et triche),
  `tests/lua/audit_server_test.lua` et `tests/lua/attack_audit_position_test.lua` ;
  en jeu, pas encore fait : voir la PR.

## C36 — Débit latent de gf_screen

À 1 000 000 octets/s, le direct pouvait consommer 500 fragments/s. Avec
les 333,3 de la killcam, la demande dépassait les 600 de `server.cfg` et
exposait la cible à une déconnexion `latent event packet overflow`.

Le [direct VP8](adr/0024-ecran-admin-direct.md) espace désormais les lots,
limite les envois sans accusé et réserve au plus 200 fragments/s. La somme
nominale atteint 533,3 fragments/s avant retransmissions.
`tests/lua/screen_flux_test.lua` utilise le calcul de la killcam et la
configuration du serveur. Le test Windows à un client a permis de fermer
et rouvrir le direct pendant le transfert de 21 morceaux d'un clip factice
de 2,7 Mo sans déconnexion.

Le [lecteur du direct](adr/0027-fluidite-ecran-admin.md) peut demander une
nouvelle image clé en cas de perte. Le serveur limite cette demande à une
par seconde pour la vue active. La réponse vidéo utilise les mêmes crédits
que les autres lots. La cible complète les fins courtes des envois
fragmentés sans changer le nombre de fragments réservés. Pour chaque
qualité, relever les écarts entre images
successives et le nombre de pauses de 200 ms ou plus sur 30 secondes.

**À confirmer** avec le [scénario à deux joueurs](tests.md#direct-admin-à-deux-joueurs)
en conditions réseau réelles, avec une élimination, le clip du tireur et
la fermeture du direct pendant le transfert.

## C37 — Paramètres du jeu du menu Échap encore « BIENTÔT »

- **Constat** : l'entrée PARAMÈTRES DU JEU (`gameSettings`, rubrique SERVEUR du
  menu Échap) reste désactivée : `Config.Features.gameSettings = false` dans
  `gf_menu/config_serveur.lua`, et la page l'affiche avec le badge « BIENTÔT ». Les
  réglages existent désormais dans le panneau Paramètres du lobby (SON,
  AFFICHAGE, COMMANDES, VISEUR).
- **Faire** : décider de ce que l'entrée fait : ouvrir le panneau du lobby,
  renvoyer vers les réglages de FiveM, ou disparaître. Le choix revient à
  l'utilisateur ; s'il change l'accès aux réglages, il donne un ADR.
- **Matière brute** : `gf_menu/config_serveur.lua`, `gf_menu/html/index.html`,
  `gf_lobby/html/js/hub.js` (fenêtre Paramètres).
- **Preuve** : capture de la page avant et après, et `scripts/verifier_nui.py`
  pour l'ouverture de la page.

## C38 — Killcam : la vidéo ignore les préférences d'affichage du tueur

- **Constat** : `gf_killcam` redessine le HUD de sa vidéo à partir des messages de
  `gf_ui` (`hud_dessin.js`, voir [`killcam.md`](killcam.md), « HUD dans
  l'image »). Le fil des éliminations et le marqueur de touche y restent donc,
  même si le tueur a coupé `killfeed` ou `hitmarker` dans AFFICHAGE. Seule la
  préférence `killcam` de la victime change le comportement (ADR 0020).
- **Faire** : décider si la vidéo suit les préférences du tueur. Si oui, le dessin
  les lit au moment du kill ; `gf_killcam` consomme déjà `gf_ui:GetPrefs`. Si non,
  la limite reste notée dans `killcam.md`. Décision de l'utilisateur.
- **Matière brute** : `gf_killcam/html/hud_dessin.js`, `gf_killcam/capture.lua`,
  `gf_ui/html/app.js` (`appliquerPrefs`) et `gf_ui/html/hudfmt.js` (`classesPrefs`,
  classes `sans-marqueur` et `sans-killfeed`).
- **Preuve** : un clip de tueur dont le fil est masqué, comparé à la page en jeu.

## C39 — Table des codes de touches `b_<n>` non documentée par Cfx.re

- **Constat** : `gf_lobby/touches.lua` traduit les codes `b_<n>` renvoyés par
  `GetControlInstructionalButton` (souris, F1 à F12, flèches, TAB, ESPACE…) à
  partir d'un relevé d'usage. Cfx.re ne documente pas ces codes. Un code absent de
  la table s'affiche « PERSONNALISÉE », sans erreur.
- **Faire** : compléter la table au fil des touches rencontrées en jeu, en notant
  la touche observée pour chaque code. Ne jamais deviner un code : un code faux
  affiche une fausse touche.
- **Matière brute** : `gf_lobby/touches.lua` (table `SPECIALES`), et le journal
  client pendant l'ouverture de COMMANDES (`scripts/journal_client.py`).
- **Preuve** : `tests/lua/lobby_parametres_test.lua` pour la forme de la table ;
  en jeu, une touche vérifiée par ligne ajoutée.

## C40 — Éditeur de personnage : le panneau couvre le ped sous 1732 px de large

- **Constat** : la caméra de création rend le ped au milieu de l'écran, et le
  panneau de l'éditeur va de 40 à 740 px (600 px sous 1180 px de large). À
  2560 × 1440, le ped occupe environ 314 px de large (lu sur une capture), soit
  environ 0,11 fois la hauteur de l'écran de chaque côté du milieu. Par calcul,
  non observé à ces tailles : à 1600 × 900, le panneau cacherait environ 40 px
  du ped ; à 1366 × 768, la plus grande partie.
  Sous 1732 px de large, le badge « APERÇU 3D » et les boutons d'angle ne
  tiennent plus sous le ped : le panneau les pousse à droite (66 px d'écart à
  1600 px, 183 px à 1366 px, mesurés dans un navigateur).
- **Faire** : décider comment montrer le ped entier sur ces écrans (panneau plus
  étroit, ou regard de la caméra décalé avec `creatorLookOffset` et fond décalé
  d'autant). Décision de l'utilisateur.
- **Matière brute** : `gf_lobby/html/css/creator.css` (`.creator-layout-editor`),
  `gf_lobby/client.lua` (`creatorCameraTargets`), `gf_lobby/backdrop.lua`.
- **Preuve** : une capture de l'éditeur à 1600 × 900 et à 1366 × 768, le ped
  entier visible et le badge sous lui.

## C41 — Sécurité opérationnelle : secrets, image et conteneur

- **Constat** : relevé pour [`anti-triche.md`](anti-triche.md), le 21 décembre
  2026. Le `chmod 600` de `secrets.cfg` n'est que tenté (`|| true` dans
  `docker/entrypoint.sh`). Le runbook
  [`rotation-secrets.md`](runbooks/rotation-secrets.md) génère le mot de passe
  de la base par `openssl rand -base64 32`, qui peut contenir `/`, alors que
  l'entrypoint ne fait qu'avertir quand ce caractère casse la chaîne
  `mysql://`. `.dockerignore` n'exclut ni `restauration/` ni `*.age`. Le
  service FXServer n'est pas en `read_only`. La CI ne signe pas l'image et
  `scripts/deployer.sh` ne fait qu'avertir sans cosign ; `.env.example` donne
  une image par tag, que `deployer.sh` refuse (digest exigé).
- **Faire** : un mot de passe sans caractère spécial dans le runbook (hex) et
  un arrêt de l'entrypoint sur un mot de passe invalide ; un `chmod` effectif ou
  un échec signalé ; `restauration/` et `*.age` dans `.dockerignore` ; essayer
  `read_only` sur FXServer avec les dossiers écrits en `tmpfs` ou en volume ;
  signer l'image en CI et rendre la vérification bloquante dans `deployer.sh` ;
  un exemple par digest dans `.env.example`. Une PR par sujet.
- **Matière brute** : `docker/entrypoint.sh`, `docker-compose.yml`,
  `.dockerignore`, `.env.example`, `scripts/deployer.sh`,
  `.github/workflows/docker.yml`, `docs/runbooks/rotation-secrets.md`.
- **Outils** : `tests/test_runtime.py` et `tests/test_ops.py` ; démarrage réel
  de la pile (AGENTS.md § 4.2).
- **Preuve** : la pile démarre avec chaque réglage ; un mot de passe contenant
  `/` arrête l'entrypoint avec un message clair ; `deployer.sh` refuse une image
  non signée.
- **Avancement** : mot de passe de la base fait. L'entrypoint s'arrête avant
  d'écrire `secrets.cfg` quand le mot de passe contient `:`, `/`, `?` ou `#`
  (relevé sur le `parseUri` d'oxmysql, qui ne décode pas les `%XX` ; `@` passe),
  sans afficher la valeur ; le runbook génère le mot de passe par
  `openssl rand -hex 32`. Test : `MotDePasseBase` de `tests/test_runtime.py`,
  qui lance l'entrypoint avec `sh`. Restent le `chmod`, `.dockerignore`,
  `read_only`, la signature d'image et `.env.example`.

## C42 — Réponses tardives du casier et du créateur

Trois parcours à reproduire indépendamment des économies de calcul du
[casier](performances.md) restent à contrôler.

- Dans le créateur, changer de modèle puis valider immédiatement avant
  l'application de l'aperçu différé. Vérifier dans `creator.js` et
  `gf_lobby/client.lua` que le modèle sauvegardé est celui du dernier choix.
- Dans le hub, laisser le casier ouvert pendant la prise d'une nouvelle
  photo par un administrateur. Vérifier son rafraîchissement sans reconnexion.
  Dans le menu, quitter l'onglet de `/armes` avant la fin des miniatures et
  vérifier que le panneau sélectionné garde le focus. Tester les deux ordres
  de réponse avec une lecture de photos suspendue.
- Dans `gf_inventory/server.lua`, simuler une déconnexion puis une réutilisation
  de l'identifiant de session pendant l'écriture SQL de rattrapage des coloris.
  Vérifier l'identité avant la mise en cache après la dernière attente et
  tester qu'aucun équipement de l'ancien joueur ne passe au nouveau.
