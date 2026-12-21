# ADR 0027 — Reprise du direct admin et fermeture de la visionneuse

Statut proposé le 2026-12-21.

## Contexte

Dans **F10 → Voir son écran**, le signalement concerne de nombreux gels en
Haute et Ultra et demande « un bouton quitter ». Le compteur moyen masque
les arrêts. Le test de référence sur FiveM à 60 i/s, caméra en mouvement
pendant 31 secondes par qualité, a donné 7 intervalles de 200 ms ou plus
en Haute et 4 en Ultra. Les maxima atteignaient 537 et 475 ms.

La capture produit une image toutes les 33 ms environ. Une clé VP8 forcée
chaque seconde alourdit le lot qui la contient. Lorsqu'il est en retard,
les images qui en dépendent doivent attendre. En outre, l'arrivée d'une
clé devant un lot manquant vidait les images déjà prêtes à l'écran.

La [mesure des temps de montée](../pieges-fivem.md) révèle aussi un lien
entre la taille de la fin des gros lots et les retards de réception du
serveur. Espacer les clés ne résout donc pas à lui seul ces gels.

## Options

1. Ralentir les gros lots a diminué la cadence à 26,1 i/s en Ultra lors de
   l'essai local. Les fractionner en plusieurs événements latents a laissé
   cinq pauses en 31 secondes dans chaque qualité.
2. Ajouter un long délai fixe avant l'affichage masquerait une partie de
   ces retards au prix d'un décalage permanent pour l'observateur.
3. Garder les lots VP8 de [l'ADR 0024](0024-ecran-admin-direct.md), espacer
   les clés de secours, ajuster la taille du dernier fragment dans la place
   déjà réservée et demander une clé dès que le lecteur ne peut plus
   progresser. Conserver les images utilisables pendant le réordonnancement.

## Décision

Retenir la troisième option. En régime stable, l'encodeur demande une clé au
démarrage puis toutes les dix secondes. Une définition réduite conserve
l'intervalle d'une seconde pour retrouver rapidement la définition demandée.
Une perte locale ou un redimensionnement impose aussi une nouvelle référence.

Deux images qui atteignent ensemble 16 Kio en base64 partent sans attendre
la troisième. Sur le même trajet local en Ultra, le délai médian de la
capture à l'affichage est passé de 396 à 343 ms lors de cet essai.

Dès qu'un envoi réserve plusieurs fragments, la cible complète au besoin
le dernier jusqu'à 1 280 octets de données, avec une chaîne séparée.
Ce minimum se trouve dans la plage sans retard observé et garde la
place pour les 512 octets d'enveloppe sur 2 047. Le complément occupe
au plus 1 791 octets, même quand les en-têtes seuls justifient le dernier
fragment. Le serveur vérifie la longueur et retire le champ avant le
relais. Les octets de VP8 restent intacts.

Le lecteur présente les images prêtes avant de sauter un trou. La marge de
départ de 210 ms ne s'applique qu'au démarrage d'une révision. La marge
s'adapte ensuite aux retards avec un plafond de 560 ms d'avance sur le
décodage. Le délai de transport s'y ajoute. Une fois la lecture commencée,
le lecteur attend deux lots bloqués s'il a des images en réserve. Dès que
la file est vide, un seul lot bloqué suffit. La clé de reprise est affichée
au prochain rendu. Les images suivantes rétablissent ensuite la marge à
raison de 2 ms au plus par image. Le serveur vérifie la session,
la révision et la durée de la vue avant de demander une nouvelle clé à la
cible. Il limite les demandes à une par seconde par vue. La file d'attente
accepte douze lots, ou jusqu'à dix-huit petits lots et 36 images avant
la première clé. Le décodeur garde au plus 39 références en attente et
le lecteur vingt images prêtes.

Seule la visionneuse prend la souris. Son calque dans `gf_ui` masque le
lobby. F10 reste accessible. Le bouton **Quitter** et **Échap** rendent les commandes
immédiatement et transmettent au serveur le seul numéro de vue. L’export
`FermerVue` conserve son résultat booléen pour le menu de pause. Le menu
traite l'appui, la visionneuse garde le focus jusqu'au relâchement et vérifie
qu'elle affiche encore la même session avant de fermer. La commande
`screen` peut attendre la lecture des droits. À la reprise, elle ne doit
jamais rouvrir une vue fermée entre-temps. Seule la dernière commande
de réglage encore en attente peut changer la qualité. Le lobby relit la
pile au retour d'une partie et reste utilisable si `gf_ui` redémarre.

## Mesures locales

Sur un seul client FiveM à 60 i/s qui sert de cible et de visionneuse,
une sonde temporaire a chronométré les dessins du canevas pendant une
rotation de caméra de 31 secondes par qualité. Comparaison avec la même
scène au départ de la branche, sur une boucle réseau locale.

| Qualité | Avant, pauses ≥ 200 ms | Après, pauses ≥ 200 ms | Écart maximal avant puis après | Cadence après |
| --- | --- | --- | --- | --- |
| Haute | 7 | 0 | 537 puis 40 ms | 30,1 i/s |
| Ultra | 4 | 0 | 475 puis 51 ms | 30,0 i/s |

Les deux flux ont conservé 1 280 × 720. Le complément moyen de la montée
a représenté 8,2 ko/s en Haute et 12,3 ko/s en Ultra, respectivement
4,7 % et 4,9 % du volume VP8. Ce calcul exclut les en-têtes et les
retransmissions. Les essais ne prédisent ni la gigue d'une autre connexion
ni les performances à 300 joueurs.

Sur la terrasse staff, un relais de test a écarté volontairement les lots
48 et 127 après accusé. En 22 secondes par qualité, les quatre demandes
de clé ont abouti. La plus longue pause était de 299 ms en Haute et
308 ms en Ultra. Une perte réelle peut donc rester perceptible.

## Conséquences

- Les [messages de contrôle](../evenements-serveur.md) ne transportent aucune
  image. Le budget partagé avec la killcam et les préréglages sont conservés.
- Déployer ensemble les scripts et la page de `gf_screen`, avec `gf_lobby`.
  Un retour arrière restaure les deux ressources. La passerelle de rendu
  utilise une vue locale sans flux et reste réservée au développement.
- Les mesures à un client isolent la cadence et les défauts de lecture.
  Le [scénario à deux joueurs](../tests.md#direct-admin-à-deux-joueurs)
  couvre les connexions distinctes et le transfert simultané de la killcam.

## Références

- [Mode d'emploi du direct](../panneau-admin.md#écran-en-direct)
- [Limite de débit partagée](../chantiers-techniques.md#c36--débit-latent-de-gf_screen)
- [Essais du lecteur](../../tests/js/screen_direct.test.js)
