# ADR 0024 — Transport vidéo du direct admin

Statut proposé le 2026-12-21.

## Contexte

Dans F10, le direct `screen` saccade, l'image manque de détails et la cible
signale une déconnexion `packet overflow` à la fermeture. La killcam fonctionne.
Le direct encodait une capture WebP indépendante en JavaScript à chaque image.
La lecture des pixels et la compression bloquaient le rendu. Haute visait
8 i/s, Ultra 15 i/s. La page ignorait aussi un nouveau réglage en cours de vue.

La limite réseau concerne tous les envois latents du joueur. Avec une pause
de 2 ms entre fragments, un seul envoi à 1 000 000 octets/s pouvait mobiliser
500 fragments/s. La killcam peut en mobiliser 333,3. Leur somme dépassait les
600 de `server-data/server.cfg`, même sans deux images simultanées. Fermer la
page ne rappelle pas les transferts déjà confiés à FiveM. Ce cumul explique un
risque d'expulsion sans établir le détail de chaque déconnexion rapportée.

## Options

1. Baisser le poids des captures indépendantes dégrade encore les détails et
   conserve le coût d'une compression complète à chaque image.
2. Partager l'anneau vidéo de la killcam lierait le direct à son démarrage et
   à son format avec HUD. Les deux fonctions ont des durées et usages différents.
3. Encoder en VP8 temps réel dans `gf_screen` conserve le choix des qualités et
   les contrôles du serveur. L'encodeur et la texture consomment des ressources
   supplémentaires chez la cible pendant la vue.

## Décision

Retenir la troisième option. Le direct utilise WebCodecs et la texture de jeu
déjà disponible dans la page. Haute et Ultra visent 30 i/s à 1 280 px de
large, avec respectivement 1,4 et 2 Mbit/s de vidéo. Si l'accusé
revient plus de 200 ms après la fin théorique de l'envoi, Ultra réduit le
débit de 0,2 Mbit/s au plus toutes les deux secondes, jusqu'au débit de
Haute. Après dix secondes sans retard, il remonte d'un palier. Le budget
accordé par le serveur prime sur tous ces réglages. Si une seule image clé
dépasse la fenêtre entière, le client réduit la largeur par pas de 320 px
et revient à la largeur demandée après plusieurs clés légères. Le bandeau
indique la taille effective et compte les images dessinées.

- Le serveur attribue la cible, la vue et sa révision. Changer de qualité
  relance l'encodeur et conserve la limite de dix minutes. Le serveur
  revérifie le droit de regard pendant la vue.
- À la montée, `flux.lua` réserve au plus un tiers de la limite et au plus
  200 fragments/s. Pour une limite de 600, la pause de 5 ms donne 409 400
  octets/s. À 150, la pause de 20 ms donne 102 350 octets/s. Le calcul
  tient compte de la troncature de la pause par FiveM. Le cumul nominal
  avec un clip atteint 533,3 fragments/s sur 600 avant retransmissions.
- Chaque lot réunit au plus trois images. Le client décode le base64 de la
  page. Il compte les octets VP8 bruts, 512 octets pour l'enveloppe et
  le fragment final partiellement rempli. Il espace les départs et limite
  la fenêtre à 64 fragments sans accusé. Un lot local attend au plus 320 ms.
  Le serveur accuse réception indépendamment du relais, dans une limite dédiée.
- Les changements de qualité et les réouvertures conservent le coût des
  lots en vol. Si le serveur a déjà fermé la vue, il ignore les arrivées
  tardives. Faute d'accusé, le client garde alors les crédits réservés
  deux secondes après la fermeture ou la fin prévue du dernier envoi,
  selon la plus tardive des deux dates. Le moteur peut encore retransmettre
  des fragments après ce délai.
- Les deux pages ferment leurs codecs et libèrent les images à l'arrêt.
  Un paquet en retard ne peut ni rouvrir une vue ni changer de destinataire.
  La visionneuse réordonne au plus douze lots, revient à une image clé en
  cas de trou et recale son horloge après un retard de démarrage.

## Conséquences

Déployer ensemble les scripts et la page de `gf_screen`. Pour appliquer le
nouveau manifeste à chaud, exécuter `refresh` avant `restart gf_screen`
pour que le client reçoive aussi `base64.lua`. Le serveur ne stocke
aucune vidéo du direct. La commande `spectate`, la killcam, les droits et les
limites globales restent inchangés. Pour suspendre le direct, arrêter
`gf_screen`. Pour revenir à l'ancien format, restaurer toute la ressource et
son texte F10 ensemble. Cela réintroduit le risque de dépassement.

Les essais automatisés bornent le débit demandé. La qualité perçue et les
retransmissions sur une connexion réelle se contrôlent par le
[scénario à deux joueurs](../tests.md#direct-admin-à-deux-joueurs).

## Références

- [Messages de la ressource](../evenements-serveur.md), [panneau admin](../panneau-admin.md#écran-en-direct) et [chantier C36](../chantiers-techniques.md#c36--débit-latent-de-gf_screen).
- [Envoi des événements latents dans FiveM](https://github.com/citizenfx/fivem/blob/master/code/components/citizen-resources-core/src/EventReassemblyComponent.cpp) et [limiteur à la réception](https://github.com/citizenfx/fivem/blob/master/code/components/citizen-server-impl/src/packethandlers/ReassembledEventPacketHandler.cpp).
- [WebCodecs](https://www.w3.org/TR/webcodecs/) et [en-tête VP8, RFC 6386 § 9.1](https://www.rfc-editor.org/rfc/rfc6386#section-9.1).
