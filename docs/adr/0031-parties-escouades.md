# ADR 0031 — Garder les escouades intactes et isoler les parties de test

Décision acceptée le 22 décembre 2026 par le responsable du projet.

## Contexte

Avec deux groupes de dix et un joueur seul entre eux, la première sélection
s'arrêtait à onze inscrits alors que les deux groupes pouvaient partir.
En Attaque, déplacer une seule escouade à la fois pouvait laisser 17 joueurs
contre 13 quand deux camps de 15 étaient possibles. En Domination, l'équilibre
exact scindait parfois une escouade. Une mort en essai comptait dans le profil.

## Options

Le découpage d'un groupe donnerait des équipes de même taille à une personne
près. Une recherche par effectif atteignable conserve les groupes et donne
le plus petit écart possible sous cette contrainte. Il reste à arbitrer
l'ancienneté en file, les changements de camp et les confirmations absentes.

## Décision

Le responsable a accepté de « garder les escouades intactes, d’optimiser
l’équilibrage et de ne compter aucune statistique en partie forcée de test ».

1. Prendre l'escouade la plus ancienne dès qu'il reste une solution valide
   avec elle. Continuer dans cet ordre jusqu'au plafond. Les groupes sautés
   conservent leur priorité. Si un membre manque la confirmation, le groupe
   quitte la file ensemble et son chef peut relancer. Les autres gardent
   leur rang.
2. Minimiser l'écart de taille des équipes parmi les groupes sélectionnés.
   En Attaque, minimiser ensuite le nombre de joueurs déplacés. L'ordre
   d'arrivée détermine les places des véhicules. Trois groupes de six
   peuvent donner six contre douze.
3. Chaque début de partie a une seule issue, un résultat ou un abandon.
   Le monde et la marque `forced` accompagnent les événements des modes
   en équipe. Une partie forcée affiche son score et reste traçable.
   Les quatre compteurs persistants, l'XP et les trèfles restent inchangés.
   Une partie publique simultanée conserve ses règles.
4. Le serveur rattache chaque attente à la visite Cfx et à la participation
   en cours. Un redémarrage de `gf_db` autorise la reprise d'un retour en
   jeu pour le même compte et la même vie après confirmation du nouveau
   jeton. Une réservation, un vote ou une autorisation ne se transmet pas.
   Les règles d’Attaque, les compteurs, les équipes et les effets ciblés
   utilisent l’UID. Les objets et le choix d’armes appartiennent à la place
   occupée dans cette partie. Le serveur retrouve l’adresse au moment
   d’appeler le moteur ou de livrer un effet. Une lecture suspendue vérifie
   aussi la phase et la vie avant de remettre son résultat.

## Conséquences

La file peut dépasser la capacité d'une partie. L'interface affiche les deux
bornes configurées et le nombre d'inscrits. En prolongation les points réels
restent visibles au-delà de la cible. Les positions d'apparition de Domination
s'adaptent au camp le plus nombreux.

La recherche en file conserve le parcours simple quand il suffit, puis
calcule les effectifs atteignables en cas de blocage. Son coût maximal
est proportionnel au nombre d'escouades multiplié par la capacité.
Les scénarios et les commandes figurent dans [les tests](../tests.md).
