# ADR 0019 — Quitter un combat compte comme une mort

- **Statut** : accepté le 2026-12-02
- **Date** : 2026-12-02
- **Décideurs** : propriétaire du dépôt (décision prise en conversation)

## Contexte

Audit de sécurité, constat SEC-21 (faible) : `/lobby`, `/redzone`, `/attack`
et le bouton « retour au menu » (qui exécute `/lobby`) changeaient de mode sans
aucun contrôle de combat. Un joueur touché, presque mort, partait et perdait
sa mort : le tireur ne recevait aucun kill. `/redzone` ne passait même pas par
`canJoin`.

Décision demandée à l'utilisateur : quitter un combat reste possible, mais
compte comme une mort, et le dernier tireur gagne le kill.

## Options

1. **Interdire le départ en combat** : rejetée. Le joueur resterait coincé
   dans un combat qu'il ne peut pas quitter.
2. **Départ sans conséquence** (statu quo) : rejetée. Un joueur touché échappe
   au kill en changeant de mode.
3. **Départ compté comme une mort** : retenue. Le dernier tireur est crédité,
   avec l'arme vue par le serveur, et les suites normales du mode s'appliquent.

## Décision

- Un départ voulu par le joueur est transmis à `core:SetMode` avec la raison
  `volontaire` : commandes `lobby`, `redzone`, `attack`, bouton « retour au
  menu », ouverture de l’éditeur de cartes ou lancement par `startround` du
  fondateur qui entre en Attaque.
- Si le joueur est **en combat**, la mort est comptée une seule fois : dégât
  accepté reçu d'un autre joueur du même mode, dans `Config.KillCreditWindow`,
  avec les mêmes contrôles de crédit que pour une mort (`gf_core/server.lua`,
  `tireurCreditable` puis `Validation.tueurValide`). Le score, la série, la manche d'Attaque, les
  trèfles, le journal (ligne `depart`) et le fil des morts suivent le même
  chemin que pour une mort. Ni la redzone ni l'Attaque ne programment de
  réapparition ou d'élimination pour un départ.
- **Ne compte jamais** : fin de match ou de manche, retour au lobby décidé par
  le jeu, `/setmode` d'un admin, expulsion, joueur protégé ou spectateur, joueur
  dont la mort est déjà comptée, nouvelle partie (la preuve de la vie précédente est effacée à chaque
  apparition), déconnexion.
- Hors combat, rien ne change.
- `Config.CombatLeaveIsDeath` (`true`) coupe la règle si besoin.

## Décision à prendre (non tranchée)

- **Déconnexion volontaire** : le bouton QUITTER du menu (`gf_menu:quit`) et
  une déconnexion en combat ne comptent pas comme une mort, comme avant. Une
  panne ne se distingue pas d'une déconnexion volontaire sans une décision
  supplémentaire. Tant que la décision n'est pas prise, le joueur qui quitte la
  session échappe au kill.

## Conséquences

- `gf:playerKilled` reçoit un cinquième argument, `depart` : `true` seulement
  pour un départ compté. Les consommateurs sont adaptés : `gf_redzone` (pas de
  réapparition programmée), `gf_attack` (`AttackRules.mort` : pas d'élimination
  ni de spectateur), `gf_journal` (marque `depart` dans la ligne de mort) et
  `gf_killcam` (aucune demande de clip au tueur pour un départ).
- `gf_core:SetMode(src, mode, raison)` : la raison est optionnelle. Sans raison,
  le changement est décidé par le jeu et ne compte rien. Les appelants existants
  ne changent pas de comportement.
- Un joueur à 0 de vie dont la mort n'est pas encore traitée (SEC-03 la constate
  en une à deux secondes) ne l'efface pas en partant : le départ la compte.

## Vérification

- `tests/lua/depart_combat_test.lua` charge les vrais scripts serveur de
  `gf_core`, `gf_redzone`, `gf_attack`, `gf_maps`, `gf_menu` et `gf_journal`
  dans un faux serveur, et couvre les cas de la décision (en combat, hors combat,
  exclusions, double comptage, journal, fil des morts).
- Pas de vérification en jeu dans cet ADR : un scénario à deux joueurs reste à
  jouer (voir la pull request).
