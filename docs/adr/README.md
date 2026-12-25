# Décisions d'architecture (ADR)

Un ADR consigne **une décision qui engage la suite** : ce qu'on a choisi,
contre quoi, et pourquoi. Il évite qu'une décision prise dans une PR soit
défaite trois PR plus loin faute d'avoir été écrite (le chat retiré, remis
puis retiré, #89, #94, #114).

## Quand en écrire un

Un ADR est exigé quand la PR :

- **retire ou remplace une fonctionnalité** visible par les joueurs ou les
  admins (chat, mode, commande, touche) ;
- **change une règle de jeu ou un équilibre** au-delà d'un réglage de
  valeur ;
- **change une frontière entre ressources** : nouvelle ressource, export ou
  événement partagé qui change de propriétaire, dépendance nouvelle entre
  couches ([architecture cible](../methode/architecture-cible.md)) ;
- **adopte, remplace ou abandonne un outil, une dépendance ou un format**
  (base de données, bibliothèque, format de fichier, service externe) ;
- **change le processus** (CI, protection de branche, méthode).

En cas de doute, la [fiche d'impact](../methode/fiche-impact.md) le dit :
une ligne « Décision produit ou d'architecture » non vide appelle un ADR.

L'ADR est écrit **dans la PR qui applique la décision**, pas après. Une
décision prise avec l'utilisateur en conversation y est rapportée avec ses
mots.

## Cycle de vie

- **Statuts** : `proposé` → `accepté` → éventuellement `remplacé par
  ADR nnnn` ou `abandonné`. Un ADR accepté ne se réécrit pas : une décision
  nouvelle est un nouvel ADR, et l'ancien reçoit seulement une ligne
  « Remplacé par … ».
- **Numérotation** : quatre chiffres, sans trou, dans l'ordre de fusion.
- Chaque ADR est listé ci-dessous, dans [`docs/README.md`](../README.md) et
  dans le [`README.md`](../../README.md) racine (vérifié par
  `tests/test_ops.py`).

## Modèle

```markdown
# ADR nnnn — <Titre court>

- **Statut** : proposé | accepté le AAAA-MM-JJ | remplacé par ADR nnnn
- **Date** : AAAA-MM-JJ
- **Décideurs** : <comptes>

## Contexte

<Le problème, mesuré si possible ; ce qui oblige à décider maintenant.>

## Options

1. **<Option>** : <avantages, inconvénients>
2. …

## Décision

<L'option retenue, en une phrase, puis ses règles d'application.>

## Conséquences

- <Ce qui devient vrai, ce qui devient interdit, ce qu'il faut faire ensuite.>

## Références

- <PR, documents, mesures>
```

## Index

| ADR | Sujet | Statut |
|---|---|---|
| [0001](0001-protection-branche.md) | protection de `main` : dépôt public et ruleset | accepté |
| [0002](0002-fxserver-epingle.md) | FXServer épinglé par URL et SHA256 | accepté et appliqué |
| [0003](0003-methode-de-developpement.md) | méthode de développement en phases et portes | accepté |
| [0004](0004-architecture-cible.md) | couches, propriétaires et frontières entre ressources | accepté |
| [0005](0005-charte-graphique-nui.md) | charte graphique des interfaces NUI | accepté |
| [0006](0006-killcam-video.md) | killcam vidéo : capture de l'écran du tueur et repli sur le rejeu de données | remplacé par 0012 |
| [0007](0007-genre-modifiable.md) | genre du personnage modifiable en édition | accepté |
| [0008](0008-bot-discord.md) | bot Discord dans le dépôt et accès au jeu réservé aux membres du serveur Discord | accepté |
| [0009](0009-pack-voitures-hors-git.md) | gros pack de voitures hors du dépôt Git, monté en production | accepté |
| [0010](0010-hud-combat-jauges-et-trefle.md) | HUD de combat : kevlar en bleu, bandeau de score aux couleurs des côtés, logo du trèfle | accepté |
| [0011](0011-sans-degats-de-chute.md) | pas de dégâts de chute dans les modes (`Config.FallDamage`) | accepté |
| [0012](0012-killcam-video-pov.md) | killcam : vraie vidéo du joueur, HUD et heure dans l'image | accepté (étapes 1 à 4) |
| [0013](0013-classement-touche-tab.md) | classement sur TAB au lieu de Z/W | accepté |
| [0014](0014-pass-de-combat-v1.md) | pass de combat v1 : 30 paliers saisonniers, XP de kills et de parties, piste premium à 5 000 trèfles | accepté |
| [0015](0015-boutique-v1-sans-paiement-reel.md) | boutique v1 sans paiement réel : coins crédités par commande admin, aucun Tebex, aucune conversion avec les trèfles | accepté |
| [0016](0016-redzone-100-places.md) | redzone à 100 places, une seule redzone (`Config.MaxPlayers`) | accepté |
| [0017](0017-personnages-en-base.md) | personnages du lobby en base, une ligne par joueur | proposé |
| [0018](0018-roles-et-bannissements.md) | rôles d'administration (helper, modérateur, admin) donnés par le fondateur, droits en une table, bannissements, journal sans identifiant | accepté |
| [0019](0019-quitter-un-combat.md) | quitter un combat compte comme une mort, le dernier tireur gagne le kill (`Config.CombatLeaveIsDeath`) | accepté |
| [0020](0020-preferences-affichage-sur-le-poste.md) | préférences d'affichage gardées sur le poste (KVP), possédées par gf_ui ; le serveur ne connaît que la killcam coupée | accepté |
| [0021](0021-renommage-sol.md) | le projet s'appelle SOL, « SOL PVP » pour les joueurs ; noms techniques en `sol`, préfixe `gf_` renommé dans un second temps | accepté |
| [0022](0022-espace-coder.md) | espace Coder construit depuis l'image de vérification, sans modèle propre ni Docker ; T0 à T3 dans l'espace | accepté |
| [0023](0023-debit-reseau.md) | plafonner les rafales réseau par joueur sans expulsion automatique | accepté |
| [0024](0024-ecran-admin-direct.md) | encoder le direct admin en VP8 et borner les transferts simultanés avec la killcam | proposé |
| [0025](0025-zone-staff.md) | réserver le panneau à la prise de service dans une instance dédiée | accepté |
| [0026](0026-killcam-binaire.md) | transférer la killcam en WebM binaire et isoler les lectures successives | proposé |
| [0027](0027-fluidite-ecran-admin.md) | récupérer les images du direct après une perte et fermer la vue avec Quitter | proposé |
| [0028](0028-protection-addons.md) | limiter les fichiers transmis et refuser les armes sans attribution, sans bannissement automatique | accepté |
| [0029](0029-ecran-fondateurs.md) | autoriser le direct entre deux fondateurs distincts | proposé |
| [0030](0030-ecriture-ressources.md) | Vérifier les écritures des cartes, du véhicule et des photos | accepté |
| [0031](0031-parties-escouades.md) | escouades intactes, équilibrage des équipes et parties de test | accepté |
| [0032](0032-reprise-journal.md) | rattachement des parties et reprise du journal | accepté |
| [0033](0033-compte-cfx.md) | compte Cfx.re unique, UID public et vérification de session | accepté |
