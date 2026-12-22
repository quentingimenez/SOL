# ADR 0029 — Voir l'écran de jeu d'un autre fondateur

Statut proposé

## Contexte

Deux fondateurs ont le même rang. La règle de rang strict empêche donc
chacun de regarder l'écran de jeu de l'autre depuis F10.

## Décision

Autoriser `screen` entre deux fondateurs distincts dans `Droits.peutCibler`.
Le serveur applique cette règle à l'ouverture et pendant le direct.

## Conséquences

Chaque fondateur peut observer l'autre sans notification, comme pour les
autres directs. L'audit reste actif. Les autres grades, le mode spectateur,
les sanctions et l'interdiction de regarder son propre écran restent inchangés.
