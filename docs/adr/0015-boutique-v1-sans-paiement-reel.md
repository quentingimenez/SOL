# ADR 0015 — Boutique v1 sans paiement réel

> L’[ADR 0033](0033-compte-cfx.md) remplace les dispositions relatives à la clé de compte et au règlement des achats et récompenses.

- **Statut** : accepté
- **Date** : 2026-12-03
- **Décideurs** : Warden696

## Contexte

`docs/must-have.md` § 2 prévoit deux monnaies : les trèfles, gagnés en jeu et
dépensés dans les caisses ; les coins, achetés à l'argent réel via Tebex et
dépensés dans la boutique. § 10 impose de relire le Platform License
Agreement Cfx.re et les règles Tebex **avant** de brancher un seul paiement
réel. La boutique du lobby doit exister côté serveur et côté NUI sans
attendre cette relecture.

## Décision

- La v1 de la boutique livre la vitrine et les achats **sans aucun paiement
  réel** : pas de Tebex, pas de webhook, pas de lien store actif. Le bouton
  « OBTENIR DES COINS » est désactivé, sous-titré « LIEN BOUTIQUE EN LIGNE —
  BIENTÔT ».
- Les coins sont crédités par la commande `coins <uid> <montant>`
  (console serveur ou fondateur en jeu)
  ou l'export `gf_stats:OffrirCoins` (don d'admin), calqués sur les trèfles.
- **Aucune conversion entre coins et trèfles**, dans aucun sens : un pont
  vendrait des loot-boxes (les caisses) contre de l'argent réel.
- Le catalogue est **déterministe** : chaque pack affiche son contenu intégral
  avant achat, aucun tirage au sort. C'est la frontière loot-box / non-loot-box.
- Tables : `gf_coins` (solde) et `gf_shop_purchases` (journal des achats),
  migration 0012 de gf_db.

## Conséquences

- La porte G1 du v2 (paiement réel) commence par la relecture du Platform
  License Agreement Cfx.re et des règles Tebex, puis par la décision produit
  sur les armes à avantage en jeu (§ 10.3 de must-have).
- Le journal `gf_shop_purchases` et l'origine `boutique` dans
  `gf_player_weapons` / `gf_player_vehicles` permettent d'auditer les packs
  livrés dès maintenant, avant l'arrivée de l'argent réel. Un achat dont
  l'écriture du journal échoue n'est plus tracé que par une ligne
  `[gf_stats] ALERTE` dans la console (voir « Risques résiduels »).
- L'échelle de prix (armes 600–1 500, véhicules 1 000–3 000) est un réglage
  de dev : elle sera recalibrée au branchement Tebex.

## Risques résiduels

- **Débit à issue inconnue.** Si la base ne répond pas dans le délai de garde
  (10 s) après un débit, le joueur reçoit `error` alors que le débit a pu
  avoir lieu. La ligne `[gf_stats] ALERTE` donne le nom, le numéro de source
  et le montant : le solde est à vérifier à la main. La v1 n'a aucune
  réconciliation automatique.
- **Remboursement en échec.** Une remise échouée dont le remboursement ne
  revient pas laisse le prix débité sans objet remis. La ligne
  `[gf_stats] ALERTE` demande une régularisation (nom et numéro de source,
  jamais l'identifiant) ; le joueur reçoit `refund`.
- **Journal en échec.** Un pack livré dont l'écriture dans
  `gf_shop_purchases` échoue reste livré et la réponse est `ok` ; la ligne
  `[gf_stats] ALERTE` donne le nom, la source, le pack et le prix.
- **Don à issue inconnue.** Un don de coins dont la réponse de la base
  n'arrive pas est signalé par une ligne `[gf_stats] ALERTE` (nom, source,
  montant) : le solde du joueur est à vérifier à la main.
- **Traces SQL d'oxmysql, hors de la ressource.** Pour une requête en erreur,
  oxmysql écrit dans la console du serveur la requête et la liste de ses
  paramètres (`logError`, `oxmysql/dist/build.js`, `console.error`) : cette
  liste contient l'identifiant du joueur. Une requête plus lente que
  `mysql_slow_query_warning` (200 ms par défaut), ou toute requête en mode
  `mysql_debug`, écrit aussi ses paramètres. L'événement local
  `oxmysql:error` les transporte. La boutique ne peut pas filtrer ces
  traces : la console du serveur reste réservée à l'exploitation.
- **Délai de garde.** Une requête qui répond après 10 s est traitée comme en
  panne, et son résultat tardif est ignoré. Les cas de débit ci-dessus en
  découlent.
