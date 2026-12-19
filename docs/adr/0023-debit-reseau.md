# ADR 0023 — Limiter les rafales réseau

Statut accepté.

## Contexte

Une action permise peut devenir gênante à haute fréquence. Une période de
latence peut aussi regrouper des actions légitimes à la réception.

## Décision

Le serveur annule uniquement les actions interdites ou en surnombre et
regroupe les refus dans le journal. Aucune expulsion ni aucun bannissement
automatique. Les anomalies de position et de vie restent en observation.

Dans `gf_core/net_guard.lua`, chaque joueur dispose d'une réserve indépendante
par événement et par catégorie de création. Elle se recharge en continu.
Les seuils sont des valeurs initiales à confronter aux journaux en jeu.
Le départ efface les réserves. Les créations sans propriétaire identifiable
restent soumises aux listes existantes, sans plafond individuel.

## Conséquences

Surveiller les mentions « débit dépassé » pendant les apparitions, les tirs,
les aperçus du Casier et les séances de photos. En cas de faux positif,
ajuster la réserve ou le débit de la catégorie dans `plafonds` puis redémarrer.
Retirer sa ligne suspend seulement cette limite et conserve les autres contrôles.

Deux réserves communes empêchent les rafales combinées. Un joueur dispose
de 40 créations de mission ou de script puis récupère 10 crédits par seconde.
Les sept événements du garde disposent ensemble de 192 crédits puis en
récupèrent 96 par seconde. Une action en surnombre ne débite aucune réserve.
Le serveur décompte les événements avant de vérifier la cible et l'échelle,
afin de plafonner aussi le travail de validation. Il vérifie en revanche les
listes de modèles et de scripts avant de compter une création.
Le serveur consigne les refus dans `gf_journal` via `gf:anomalie` avec le type
`refus-reseau`, une fois par minute, par joueur et par événement. Le champ
`ignores` compte les refus du même événement depuis la dernière alerte,
tous motifs confondus. Le motif affiché concerne le refus courant.

## Vie, armure et altitude

Après la grâce, l'audit compare aussi les niveaux stables à 200 points de vie
et 100 d'armure, avec deux points de tolérance. Les soins, les dépassements
et les touches mortelles sans mort ont chacun leur limite de journalisation.
Les hausses de vie et d'armure sont comptées séparément.

À pied, la montée dispose de 40 mètres de réserve et récupère 8 mètres par
seconde. Le serveur ignore les descentes et les altitudes manquantes. Les
véhicules, apparitions, téléportations autorisées et spectateurs conservent
leurs exceptions. Les seuils restent à mesurer en jeu.

## Anti-triches examinés

| Dépôt et version | Usage dans SOL |
|---|---|
| [Warden](https://github.com/1amZach/warden/tree/a6de5805f154b45fabf901814cc8bfd4747e89c5) | Deux contrôles de `server/events.lua` adaptés dans gf_core avec les seuils de `config.lua`. Voir la [licence MIT](warden-LICENSE.txt). |
| [AntiCheese](https://github.com/Blumlaut/anticheese-anticheat/tree/10f038c89ee433721f1242ef467794f30beee5a8) | Écarté en raison de la dépendance à EasyAdmin et des bannissements cumulés. |
| [FiveM-AntiCheat-Fixed](https://github.com/andripwn/FiveM-AntiCheat-Fixed/tree/9bd2b04c5ef574cb40ba57d324dd052135bf90d8) | Écarté car conçu pour bannir automatiquement. |

Le garde réseau refuse un effet dont l'échelle fournie est invalide ou
hors de l'intervalle de 0 à 5. Une échelle absente conserve le comportement
du moteur. Le contrôle de portée utilise les positions du serveur et
signale les coups de poing au-delà de 10 m dans `gf:hit`. Il suit le réglage
`Config.ShotValidation.actions.distance`, en observation avant mesure à deux
joueurs. Les armes à feu conservent leur portée habituelle.

Les contrôles sont intégrés aux gestionnaires existants. Aucun autre
composant de Warden, aucune capture d'écran, aucun service externe ni
système de sanctions supplémentaire ne sont activés.

## Indices de visée à examiner

En Attaque et Redzone, gf_audit transmet deux indices à gf_journal par
`gf:anomalie`, au plus une fois par minute par tireur et par motif.

- `serie-tete` examine les huit dernières touches consécutives à la tête
  acceptées en vingt secondes sur au moins trois adversaires. Les impacts
  espacés de moins de 100 ms ne gonflent pas le compte. Une touche au corps
  interrompt la série. Ce calcul ne connaît ni les tirs manqués ni la visée.
- `obstacle-signale` rapproche une mort attribuée par le serveur et le
  relevé ponctuel du client de la victime, dans les deux ordres, à deux
  secondes près. Le test de visibilité du tireur vers la victime a lieu
  à la mort. Un déplacement, une surface traversable ou la latence peuvent
  expliquer le signal. Le serveur ne vérifie pas ce que voit le tireur.

Ces alertes servent à orienter une revue humaine de la killcam. Elles ne
prouvent ni visée assistée ni affichage à travers les murs.
