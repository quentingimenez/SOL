# ADR 0026 — Transfert binaire de la killcam

Statut proposé le 2026-12-21.

## Contexte

La demande est d'optimiser toute la killcam en conservant la fluidité de la
vidéo et les usages de l'[ADR 0012](0012-killcam-video-pov.md). Le direct
F10 utilise un encodeur indépendant. Les deux transferts partagent le budget
d'envoi du joueur. Sur un client Windows à 60 i/s, trois clips en mouvement
étaient déjà lus à 30 i/s. La préparation des fichiers WebM prenait entre
92 et 130 ms dans la page NUI. Le passage par du texte base64 augmentait de
près d'un tiers la taille du fichier sur chaque trajet.

## Options

1. Baisser le débit vidéo réduirait le volume au prix de détails perdus.
2. Augmenter le débit latent du tireur réduirait la marge qui protège la
   connexion pendant un direct simultané.
3. Garder les octets WebM de bout en bout économise 25 % de la charge utile
   sur les deux trajets et garde les images encodées à l'identique. Le pont
   binaire doit fonctionner dans le navigateur embarqué par FiveM.

## Décision

Adopter le transfert binaire. Le muxeur réserve le fichier à sa taille finale.
La NUI et le client Lua échangent des octets par `RegisterRawNuiCallback`.
La NUI dépose le WebM une fois par ticket et le retire une fois par lecture.
Le reste des messages de la page, dont les refus, reste en JSON.

Le client espace les morceaux de 128 Kio et réserve le temps d'envoi des
clips en attente. Un clip hors délai libère la victime. Le serveur relaie
les morceaux valides et garde les mêmes chaînes binaires pour les archives.
Le destinataire assemble le fichier une fois. Avant le décodage, le lecteur
vérifie la structure, les limites et les images clés VP8.

## Conséquences

- Mettre à jour toute la ressource ensemble, manifeste compris. Les anciens
  clients et serveurs n'utilisent pas le même format. Un redémarrage de la
  ressource vide les archives en RAM.
- Passer de 48 morceaux de texte à 36 morceaux binaires conserve le plafond
  de 4,5 Mio de WebM. Le plafond de 160 Mio s'applique aux vidéos archivées.
  Les transferts en cours et les objets Lua s'ajoutent à ce volume.
- Distinguer une liste, une demande de relecture et une lecture permet de
  rouvrir le même clip sans accepter les données ou commandes de la demande
  précédente. Le serveur vérifie le droit de lecture avant chaque morceau.
- Les limites de débit du [direct](0024-ecran-admin-direct.md) et les règles
  de réapparition restent inchangées. Le [scénario à deux joueurs](../tests.md#killcam-à-deux-joueurs)
  reste à effectuer en combat.

## Références

- [Formats, durées et estimation du débit](../killcam.md)
- [Événements et validation](../evenements-serveur.md)
- [Mesures de la page NUI](../pieges-fivem.md)
