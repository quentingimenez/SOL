# ADR 0025 — Prise de service et instance staff

Statut accepté.

## Contexte

Les membres du staff ont besoin d’un lieu commun pour se retrouver et convoquer des joueurs sans perturber les parties.

## Décision

Le serveur distingue le mode privé `staff` de la liste des agents en service.
Seul `gf_admin` peut demander à `gf_core` de faire entrer un joueur dans ce mode.
La terrasse est un modèle local avec collisions, partagé visuellement par les occupants du même monde.
Les permissions des commandes existantes restent celles du rôle.

## Conséquences

Un invité ne reçoit aucun droit. La sortie ou la déconnexion du responsable libère ses invités.
La plateforme reste indépendante du catalogue des modes et des files de jeu.
