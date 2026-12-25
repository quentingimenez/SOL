# ADR 0032 — Rattacher les événements à une partie et reprendre les lots interrompus

Décision technique du 22 décembre 2026.

## Contexte

À l'arrêt, 201 des 401 lignes d'un essai restaient dans le tampon après
l'écriture du premier lot. En fonctionnement normal, des retraits successifs
en tête du tableau déplaçaient tout le reste de la file. Deux mondes de
Domination pouvaient aussi partager des événements sans identifiant de partie.

## Options

Attendre le dernier appel SQL expose l'arrêt à un pilote sans réponse. Réécrire
les mêmes lignes sans tenir compte d'une confirmation perdue double le total.
Le journal doit pouvoir prouver qu'un lot entier a déjà été validé, y compris
après le redémarrage de la ressource.

## Décision

Le serveur distingue chaque partie d'Attaque ou de Domination par le mode et
le monde. Le début attribue un identifiant. Le résultat ou l'abandon ferme
le suivi de cette seule instance. Un arrêt isolé du journal produit un abandon
technique des suivis ouverts, sans interrompre le jeu. Les événements ultérieurs
restent sans identifiant jusqu'au prochain début. Aucun joueur n'est rattaché
à un monde réutilisé à partir d'une ancienne adresse de connexion.

La participation commence avec le compte Cfx vérifié et se termine au départ.
Le compte et l'UID figurent dans les données privées. Les équipes transférées,
les compteurs à la sélection en Attaque et le caractère forcé du match sont
enregistrés. Le recalcul conserve chaque passage en Attaque. Les modes Redzone
et Domination classent les joueurs présents à la fin.

Les indices de début et de fin de la file évitent de décaler son contenu.
La capacité totale est de 20 000 lignes. Les lots déjà formés restent intacts.
En cas de saturation, le journal écarte la plus ancienne ligne encore libre,
ou la nouvelle si tout le tampon est réservé. Il compte et signale les pertes.

Une transaction enregistre au plus 200 lignes et une clé unique dans
`gf_journal_lots` (migration 0020). Le serveur traite au plus cinq lots
par passage, toutes les deux secondes, puis toutes les 250 ms en rattrapage.
Le même lot repart en cas d'échec ou après 35 secondes sans réponse.
La confirmation en base permet de le reconnaître indépendamment du processus.

## Conséquences

À l'arrêt, le serveur copie les lignes en attente avant tout essai SQL.
Le dernier essai ne démarre plus de lot après une seconde. Il peut être
interrompu dès la première attente. En panne, les copies sont espacées
de 30 secondes. Un arrêt brutal du processus peut donc perdre des événements
récents. Si le disque et SQL refusent ensemble, le bilan indique le nombre
de lignes dont la récupération est incertaine.

Le volume privé `journal` contient deux générations en alternance.
Le serveur relit chaque écriture et reprend la plus récente qui soit valide.
Il refuse d'écraser une copie illisible s'il n'en existe aucune autre valide.
En cas d'alerte, préserver les fichiers, vérifier les droits et la place libre,
puis récupérer une copie saine. Restaurer ensemble les lots, leurs confirmations
et les événements. Conserver les confirmations aussi longtemps qu'une copie
de reprise associée peut encore être chargée. Les fichiers contiennent des
identifiants privés et restent exclus de Git, de l'image et du téléchargement
client. Voir [les essais de reprise](../tests.md).
