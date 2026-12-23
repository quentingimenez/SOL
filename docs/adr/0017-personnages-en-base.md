# ADR 0017 — Personnages du lobby en base

> L’[ADR 0033](0033-compte-cfx.md) remplace les dispositions relatives à la clé de compte et à l’admission pendant l’import des personnages.

- **Statut** : proposé
- **Date** : 2026-12-02
- **Décideurs** : à valider par Warden696

## Contexte

Tous les personnages tiennent dans un seul fichier,
`gf_lobby/data/characters.json`. À chaque création, retouche ou `/resetchar`,
le serveur réécrivait le fichier **entier** et attendait le disque (constat PS-05
de l'audit du serveur). Le coût monte avec le nombre de joueurs jamais vus, pas
avec le nombre de joueurs présents, et tout le serveur attend. Un arrêt pendant
l'écriture pouvait abîmer tous les personnages.

La base MariaDB existe déjà, avec `gf_db` pour le schéma et `oxmysql` pour les
requêtes asynchrones.

## Options

1. **Garder le fichier, l'écrire moins souvent** : simple, mais l'écriture
   reste entière et bloquante, et une coupure perd plusieurs retouches.
2. **Un fichier par joueur** : petites écritures, mais toujours bloquantes, et
   des milliers de fichiers à sauvegarder.
3. **Une ligne SQL par joueur** : petite écriture, asynchrone, sauvegardée avec
   le reste de la base. Demande un import et des règles pour la base en panne.

## Décision

Option 3 : table `gf_characters` (migration `0013`), une ligne par joueur. La
table `gf_character_imports` note l'import terminé.

**Lecture.** La ligne est lue quand le joueur arrive. Ni le joueur ni sa NUI ne
reçoivent d'état du lobby avant la réponse : un état « sans personnage » ouvrirait
le créateur à tort.

**Écriture.** Seule la ligne du joueur est écrite, sans bloquer le serveur. Une
seule écriture à la fois par joueur. **Le personnage n'est affiché et la réponse
envoyée qu'après la relecture de la révision et de son contenu.** Le délai
`Config.CharacterStore.queryTimeoutMs` (5 s) vaut pour chaque requête. En cas
d'erreur ou de dépassement, la demande est annoncée « non enregistrée » et
n'est pas rejouée.

**Révision.** Chaque ligne porte un numéro : 0 = venue du fichier, 1 et plus =
écrite en jeu. Une ligne n'est jamais remplacée par un numéro plus petit ou égal :
une réponse en retard ne peut rien écraser. Le serveur distingue la dernière
révision demandée de la dernière révision effectivement lue. La requête SQL
ne peut modifier une ligne qui a avancé depuis cette lecture. Cette protection
vaut aussi quand des refus ont laissé des trous dans les numéros.

Une requête acceptée peut avoir laissé la ligne intacte. Si la relecture montre
qu'une autre écriture a occupé le numéro demandé ou un numéro intermédiaire,
seul le lobby actif peut soumettre le choix courant une fois de plus, en
tenant compte de la valeur relue. Une seconde collision ou une révision déjà
plus récente provoque un refus. Le lobby en cours d'arrêt ne relance rien.

**Import.** Au premier démarrage, le fichier est lu une fois, écrit par lots de
100, et chaque lot est relu pour vérification. La marque n'est posée qu'à la fin ;
une coupure reprend tout, sans effet sur ce qui est déjà là. Une ligne écrite en
jeu n'est jamais touchée. Le fichier n'est ni modifié ni supprimé.

- Fichier absent : rien à importer.
- Fichier **illisible** (JSON cassé, par exemple tronqué par un arrêt brutal) :
  rien n'est marqué, l'import est retenté au démarrage suivant, et **les joueurs
  sans ligne sont bloqués** : ils entrent avec un personnage provisoire et ne
  peuvent pas créer le leur, car un personnage se trouve peut-être dans le
  fichier. Une fois le fichier réparé ou restauré, redémarrer `gf_lobby`.
- Fichier lisible sans aucun personnage valable : import non marqué, aucun
  blocage (ces entrées étaient déjà inutilisables).

**`/resetchar`.** La ligne reste, vide : l'import ne peut pas la ressusciter.
Permis dès que la ligne a été lue, même illisible (un admin peut la réparer),
refusé tant qu'elle ne l'a pas été.

**Base en panne.** Après 5 s sans réponse à la lecture, le joueur entre avec un
personnage **provisoire**, jamais enregistré. Création et retouche sont refusées
avec un message. Le vrai personnage revient tout seul quand la base répond.

## Conséquences

- `gf_lobby` dépend de `oxmysql` et de `gf_db` (`dependencies` du manifeste,
  `ensure` après eux dans `server.cfg`). Un `restart` de l'une des deux arrête
  aussi `gf_lobby`.
- Une suppression de données d'un joueur se fait à **deux** endroits : sa ligne
  SQL et l'ancien fichier.
- Le volume `gf_lobby/data` reste monté : source de l'import, puis secours.
- Retour à l'ancienne version du serveur : elle relit l'ancien fichier, donc les
  personnages créés ou changés depuis l'import n'y sont pas. Ils restent en base
  et reviennent avec la nouvelle version.
- Pour relancer l'import après un tel retour : supprimer la ligne
  `characters.json` de `gf_character_imports` et redémarrer `gf_lobby`. Les
  lignes écrites en jeu gagnent toujours.
- Reste possible, et visible pour le joueur :
  - une écriture sans réponse dans les 5 s a pu être enregistrée quand même : le
    joueur a vu « non enregistré », et le personnage affiché à sa reconnexion est
    celui de la base ;
  - un arrêt de `gf_lobby` pendant une écriture en cours : même cas.
  Une écriture **confirmée** n'est jamais perdue, et une version plus ancienne
  n'écrase jamais une plus récente.
- Les délais (5 s de réponse, 5 s entre deux essais de lecture, 60 s entre deux
  essais d'import) sont choisis, pas mesurés : `Config.CharacterStore`.

## Références

- Audit du serveur, constat PS-05
- [`docs/lobby.md`](../lobby.md) § 9, [`docs/pieges-fivem.md`](../pieges-fivem.md) § 8
