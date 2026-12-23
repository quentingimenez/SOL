# ADR 0014 — Pass de combat v1

> L’[ADR 0033](0033-compte-cfx.md) remplace les dispositions relatives à la clé de compte et au règlement des achats et récompenses.

- **Statut** : accepté
- **Date** : 2026-12-03
- **Décideurs** : Warden696

## Contexte

`docs/must-have.md` §7 demande un pass de combat saisonnier à deux pistes
(gratuite et premium), avec saisons datées et un onglet « Pass » dans le menu
du lobby. Les missions quotidiennes (§6) n'existent pas encore, la seule
monnaie du serveur est le trèfle (gagné en jeu), et la vigilance §10 interdit
l'argent réel hors boutique Tebex — qui n'existe pas.

## Décision

Périmètre **v1**, confirmé en séance :

- **30 paliers**, seuil du palier *n* : 80 + (n−1) × 20 XP cumulés
  (11 100 XP au total).
- **XP** : élimination 10, partie jouée 25, victoire 100 — accordée sur les
  mêmes événements que les trèfles (`gf:modeKill`, `gf:matchEnded`, modes
  redzone et attaque de zone).
- **Deux pistes** : gratuite et premium. Le premium se débloque à
  **5 000 trèfles** pour la saison en cours (monnaie gagnée en jeu).
- **Récompenses** : trèfles, armes au casier, véhicules au garage, via les
  exports déjà en place (`gf_inventory:GiveWeaponToLocker`,
  `gf_inventory:GiveVehicleToLocker`).
- **Saison = mois civil** (identifiant « 2026-12 ») : une nouvelle saison
  crée de nouvelles lignes de progression (clé `(identifier, season_id)`),
  donc paliers et premium repartent à zéro sans rien supprimer.
- **Interface** : onglet « PASS DE COMBAT » du hub du lobby (gf_lobby) ;
  le menu pause (gf_menu) garde son rail « BIENTÔT ».
- **Hors v1** : missions propres au pass, affichage dans le menu pause —
  suivis dans `docs/chantiers-techniques.md`.

## Conséquences

- Nouvelle ressource `gf_pass` : module pur `regles.lua` (seuils, saisons,
  éligibilité des récompenses), `server.lua` (XP, achat premium,
  réclamations), tables `gf_pass_progress` et `gf_pass_grants`
  (migration 0011, réclamation idempotente par clé unique).
- `gf_stats` reste propriétaire du solde de trèfles : il gagne un export de
  débit et un export de crédit réutilisables (`DepenserTrefles`,
  `GagnerTrefles`), le pass ne touche jamais `gf_trefles` directement.
- L'XP est accordée côté serveur uniquement ; le client ne fait que
  demander et afficher.
- Ordre des écritures : une réclamation réserve sa ligne `gf_pass_grants`
  (`INSERT IGNORE`, lignes touchées) **avant** la remise, et annule la
  réservation si la remise est refusée ou échoue. Un achat réserve la piste
  premium (`premium = 1 WHERE premium = 0`) **avant** le débit, et la remet à 0
  si le débit est refusé ou échoue. Juste avant chaque remise ou débit, le
  joueur et son verrou sont revérifiés : une source réattribuée ne reçoit rien.
  Un verrou par joueur écarte les demandes en vol ; il est rendu à la réponse,
  après l'annulation, à la déconnexion, ou au bout de 10 s sans réponse (garde
  serveur ; le client abandonne à 12 s, `pass.js`).
- Risques résiduels acceptés en v1 :
  (1) si l'annulation d'une réservation ou le retour arrière de la piste premium
  échoue deux fois, la récompense reste réservée sans être remise (perdue pour la
  saison, jamais dupliquée) ou la piste premium reste acquise sans débit ; une
  ligne `[gf_pass] ALERTE` nomme alors le joueur et sa source ;
  (2) si `gf_stats` ou `gf_inventory` ne rappelle jamais (erreur levée côté
  export), le délai de garde rend le verrou au bout de 10 s, mais la récompense
  reste réservée sans remise ou la piste premium acquise sans débit, sans journal
  (seule la réponse « Demande expirée, réessaie. » le signale) ;
  (3) une remise ou un débit qui lèvent une erreur après avoir agi sont comptés
  comme refusés, donc annulés : une récompense peut être réclamée une seconde
  fois, et des trèfles peuvent être débités sans piste premium ;
  (4) une remise ou un débit confirmé après le délai de garde reste acquis, sans
  réponse au joueur, qui a pu voir « Demande expirée, réessaie. » ; les lignes
  `[gf_pass] remise tardive` et `achat confirmé après le délai de garde` le
  signalent. Les réponses n'ont pas d'identifiant de demande : une réponse
  arrivée après l'abandon côté client est traitée comme celle de la demande en
  cours.
