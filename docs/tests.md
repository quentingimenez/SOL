# Tests du dépôt

La [stratégie de test](methode/strategie-de-test.md) précise les niveaux requis.
Dans Coder, la commande complète est `projet run "bash scripts/verifier-docker.sh"`.
Dans le tableau, « suite » désigne cette commande. Les essais FiveM se font
sur le poste de développement avec Docker.

| Pratique | État et commande |
|---|---|
| Unitaires | En place dans la suite, modules Lua, JavaScript et Python. Pour les lots privés, `python3 -m unittest discover -s tests -p 'test_*escrow.py'` dans Coder |
| Fonctionnels | `lua5.4 tests/lua/core_identites_test.lua` change le titulaire d’une adresse ou le jeton d’un même compte pendant une partie, un tir et la lecture du casier. La suite couvre aussi les gestionnaires Lua avec le harnais FiveM, la visionneuse avec `node --test tests/js/screen_direct.test.js` et la lecture avec `node --test tests/js/killcam_app.test.js` |
| Propriétés | En place dans la suite, suites à graine fixe dans `tests/lua/apparition_test.lua` et budgets pour les limites de 10 à 5 000 fragments/s dans `lua5.4 tests/lua/killcam_debit_test.lua` |
| Fuzz | En place dans la suite, `lua5.4 tests/lua/screen_flux_test.lua` génère des octets arbitraires et altère les entrées avec une graine fixe. `lua5.4 tests/lua/killcam_parts_test.lua` vérifie la restitution de morceaux binaires et les doublons |
| Mutation | Manuelle, retirer une directive `server_only`, faire passer une configuration en script partagé ou inverser le contrôle de session ou des armes dans une copie et relancer la suite. Pour les transferts, inverser dans une copie le contrôle de ticket, de délai ou de session puis lancer `lua5.4 tests/lua/killcam_video_test.lua` et `node --test tests/js/killcam_app.test.js`. Dans le direct, enlever le contrôle de session de Quitter ou celui de révision de la clé, puis lancer `lua5.4 tests/lua/screen_server_test.lua` |
| Couverture | En place pour le périmètre de distribution, parcours des ressources SOL par `DistributionClient` dans la suite. Pour les pages du direct, `node --test --experimental-test-coverage tests/js/screen_direct.test.js` mesure les lignes, fonctions et branches. Même mesure avec `node --test --experimental-test-coverage tests/js/killcam*.test.js` pour la killcam |
| Contrat | `lua5.4 tests/lua/participants_test.lua` contrôle les comptes, UID et changements de visite. `python -m unittest tests.test_contrats tests.test_evenements` vérifie les exports, les alias Lua locaux, les scripts importés par les manifestes SOL et les événements. La suite contrôle aussi le registre généré. |
| Lint | En place dans la suite, Luacheck, Ruff et ShellCheck |
| Analyse statique | En place dans la suite, syntaxe Lua et JavaScript, Actionlint et Hadolint |
| Acceptation | Sur serveur de développement vide, [scénarios console d'Attaque](#scénarios-console-dattaque), puis [parcours des modes](performances.md#essai-en-jeu), [direct à deux joueurs](#direct-admin-à-deux-joueurs) et [killcam à deux joueurs](#killcam-à-deux-joueurs) |
| Smoke | En place, `docker compose -f docker-compose.yml -f docker-compose.dev.yml up -d --force-recreate fxserver` avec TXADMIN=false et MAX_PLAYERS=48, puis lecture des journaux |
| Configuration | En place dans la suite, contrôles de server.cfg et des manifestes par `tests/test_depot.py` et des ports de développement par `tests/test_runtime.py`. Le [lanceur Docker](qualite.md#lancer-les-contrôles-en-local) est couvert par `python3 -B -m unittest discover -s tests -p test_verifier_desktop.py` et `test_espace_coder.py` |
| Sécurité et modèle de menaces | En place dans la suite, Gitleaks, `DistributionClient`, essais de préparation et de [comparaison avec un export privé](protection-addons.md), y compris les fichiers de travail présents dans les deux copies et les données de jeu manquantes ou modifiées. Tout fichier fourni au joueur est considéré comme copiable. `lua5.4 tests/lua/screen_server_test.lua` vérifie les droits, la cible et les paquets tardifs ou mal formés. Pour les clips, `lua5.4 tests/lua/killcam_server_test.lua` couvre les droits et les changements de connexion, `node --test tests/js/killcam_lecteur.test.js` vérifie les limites vidéo avant décodage |
| Performance et charge | `lua5.4 tests/lua/net_guard_test.lua` simule 20 000 demandes de création réparties entre huit joueurs et contrôle les plafonds et la reprise. `lua5.4 tests/lua/screen_flux_test.lua` vérifie le budget du direct avec le débit de la killcam sur 1 991 limites de réception et le coût inchangé en fragments des 130 496 tailles de lots possibles. Le test `node --test tests/js/screen_direct.test.js` rejoue les arrivées de lots en désordre et mesure les pauses. La suite exécute aussi `node --test tests/js/killcam_performance.test.js` sur un WebM de 2 Mo et `lua5.4 tests/lua/killcam_server_test.lua` avec 300 identifiants, 150 tickets et un fichier partagé. La capacité du serveur réel reste à mesurer |
| Intégration | En place dans la suite, `lua5.4 tests/lua/screen_client_test.lua` relie deux clients Lua et le serveur pendant 60 secondes simulées. La pile d'interfaces est couverte par `lua5.4 tests/lua/screen_calque_test.lua` et les transitions du lobby par `lua5.4 tests/lua/lobby_scene_test.lua`. Sur le serveur du smoke, `docker compose logs fxserver` doit confirmer que gf_db a mis le schéma à jour |
| Régression visuelle | Sur Windows avec FiveM, `python scripts/verifier_nui.py`. Avec un client de test déjà ouvert, `python scripts/verifier_nui.py --sans-client` prend aussi des captures. Les captures peuvent produire un clignotement noir sur le poste. Le test `python3 -B -m unittest tests.test_verifier_nui` simule le client. Sur Windows, `pwsh -NoProfile -File tests/windows/lancement-nui.ps1` vérifie le raccourci temporaire avec un lanceur simulé. |

## Import des modèles et contrôles de développement

La suite `python3 -B -m unittest discover -s tests` couvre les cas suivants.

- `test_imports_modeles.py` et `test_installer_carspack.py` font échouer
  la préparation, le renommage ou la relecture. L’ancien modèle doit rester
  utilisable même si une source change ou si un fichier installé disparaît.
- `test_contrats.py` vérifie les alias locaux, les affectations groupées et
  les champs de tableaux utilisés avec des exports dans un même fichier Lua.
- `test_scenario.py` et `test_verifier_nui.py` simulent des réponses
  tardives, un journal tronqué et une rotation des journaux. Le pilote
  exige la réponse complète à sa propre commande. Les commandes libres
  sans identifiant restent tributaires de la chronologie du journal.

`lua5.4 tests/lua/testbridge_protocol_test.lua` et
`lua5.4 tests/lua/testbridge_server_test.lua` vérifient le format des
rapports et la restriction à un seul client. Le test Windows du tableau
emploie un lanceur simulé. Les captures en jeu restent un essai distinct.

## Sauvegarde, restauration et déploiement

Dans l'environnement de vérification, exécuter les contrôles suivants.

```bash
PYTHONPATH=tests GF_OUTILS_OBLIGATOIRES=1 python3 -B -m unittest test_reprise_ops test_deploiement_ops test_ops
lua5.4 tests/lua/migration_plan_test.lua
lua5.4 tests/lua/db_sante_test.lua
```

La suite compare les cartes archivées au validateur Lua. Elle couvre les
personnalisations, les lots incomplets, la conservation de la dernière
copie renseignée de Discord et la reprise d'un ancien serveur sans txAdmin.
L'inventaire de l'extraction doit correspondre aux volumes avant toute
recopie. Un changement de dépôt d'image ou la perte d'une ligne de
migration bloque le retour automatique. La sonde de démarrage attend que
le schéma soit prêt et cesse de répondre avec succès à l'arrêt de la ressource.

Les scripts utilisent ici des archives de test avec des services simulés.
Le [guide de restauration](runbooks/restauration.md) décrit un essai
séparé sur des volumes jetables avec import SQL et contrôle de santé.
L'essai de chiffrement réel demande une paire de clés de test dédiée.

## Guides du jeu

`PYTHONPATH=tests python3 -B -m unittest test_depot.Documentation` vérifie les
seuils des files, la taille des escouades, les droits de gestion des parties et
les exemples de commandes avec UID dans les guides.

## Tests de performance inclus dans la suite

La [fiche de mesures par ressource](performances.md) distingue les opérations
comptées des temps de calcul. La suite exécute les fichiers Lua de
`tests/lua` et les `*.test.js` de `tests/js`. Les plafonds portent sur des
opérations reproductibles pour que la charge du runner ne décide pas du résultat.
Quelques commandes ciblées depuis la racine du projet suivent.

| Pratique | Commande | Propriété vérifiée |
|---|---|---|
| Charge | `projet run "lua5.4 tests/lua/domination_server_test.lua"` | 40 joueurs, deux matchs, changements de zone, contestation et expiration des réservations |
| Charge et intégration | `projet run "lua5.4 tests/lua/performance_modes_test.lua"` | 48 joueurs sur trois modes, deux instances de Domination, une minute de HUD, règles de tir, attribution des morts et destinataires |
| Régression | `projet run "lua5.4 tests/lua/core_tirs_test.lua && lua5.4 tests/lua/core_weapon_damage_test.lua"` | Ordre des deux identifiants dans l'export, refus sélectif des cibles et changement d'arme sans réapparition |
| Mémoire et propriétés | `projet run "lua5.4 tests/lua/victimes_test.lua"` | Allocations Lua sur 4 096 impacts simples, dédoublonnage, refus et ordre des résultats sur les listes générées |
| Charge | `projet run "lua5.4 tests/lua/performance_services_journal_test.lua"` | Saturation, reprises après erreur et ordre des lots |
| Mémoire | `projet run "lua5.4 tests/lua/discord_cache_test.lua && lua5.4 tests/lua/lobby_cache_profils_test.lua"` | Libération des profils expirés, sans perte de la photo d'un joueur présent |
| Intégration | `projet run "lua5.4 tests/lua/core_tirs_test.lua && lua5.4 tests/lua/performance_services_inventaire_test.lua"` | Filtre facultatif du casier, sélection, accessoires, droits et séparation des instances |
| Propriétés et fuzz | `projet run "lua5.4 tests/lua/screen_base64_test.lua && node --test tests/js/killcam_webm.test.js"` | Octets, bourrage, groupes incomplets et ordre des images |
| Fonctionnel | `projet run "node --test tests/js/lobby_inventaire.test.js tests/js/menu_casier.test.js tests/js/discord_reactions.test.js"` | Recherche, couleurs, changements de page et réactions Discord sans connexion réelle |
| Couverture | `projet run "node --test --experimental-test-coverage tests/js/performance*.test.js tests/js/killcam_photos.test.js"` | Chemins des interfaces exercés, sans prétendre couvrir les natives graphiques |
| Mutation | Dans une copie de test, inverser le filtre d'instance ou le contrôle de zone, puis lancer `projet run "lua5.4 tests/lua/core_tirs_test.lua && lua5.4 tests/lua/domination_server_test.lua"` | Une diffusion à une autre instance ou un changement de capture perdu fait échouer le test |

## Scénarios console d'Attaque

Sur un serveur de développement vide, avec txAdmin désactivé et la limite
de 48 joueurs, lancer `python scripts/scenario.py scripts/scenarios/redemarrage-attack.json`.
Vérifier ensuite le refus de `startround` avec le scénario qui correspond à
`Config.Matchmaking.readySeconds` dans `gf_lobby/config_serveur.lua`.

| Confirmation des matchs | Commande | Refus attendu |
|---|---|---|
| Activée, 10 s par défaut | `python scripts/scenario.py scripts/scenarios/manche-attaque-confirmation.json` | Rejoins le lobby avec ton escouade pour lancer le vote. |
| Désactivée, 0 s | `python scripts/scenario.py scripts/scenarios/manche-attaque.json` | Aucun joueur dans le mode Attaque. |

Chaque scénario vérifie le texte complet et l'absence de `SCRIPT ERROR`.
Le délai de 30 secondes expire si le scénario ne correspond pas au réglage.

## Comptes et sessions

Dans Coder, la suite exécute aussi les essais suivants.

- `lua5.4 tests/lua/db_comptes_test.lua` vérifie les conflits, l'UID public,
  le changement de titulaire pendant le rattachement, l’annulation de la
  transaction, les délais de réservation et le départ tardif. Il charge
  aussi le registre de visites avec les véritables exports de comptes.
- `lua5.4 tests/lua/bans_connexion_test.lua` reporte le contrôle d’une
  sanction, réaffecte les adresses provisoires et définitives, puis
  vérifie la décision en cas de reconnexion ou de réouverture du registre.
- `lua5.4 tests/lua/character_store_test.lua` simule une déconnexion pendant
  une création, une modification et un effacement. `lobby_characters_test.lua`
  fait revenir une écriture du lobby précédent après un refus, pendant une
  nouvelle retouche et après une réinitialisation.
- `lua5.4 tests/lua/stats_confirmation_test.lua` rejoue une réponse de
  transaction perdue sans doubler les compteurs. `menu_session_test.lua`
  et `social_sessions_test.lua` contrôlent les réponses périmées, la limite
  d'amis et la révision utilisée pour retirer un ami.
- `lua5.4 tests/lua/economie_visites_test.lua` diffère le départ et le résultat
  d’un don, d’une caisse et d’un achat. Il vérifie la durée, le solde relu,
  les reçus et la cadence. `stats_trefles_exports_test.lua` remplace le
  titulaire pendant une notification ou le rappel d’une dépense.
  `roles_cache_test.lua` suspend les lectures de droits, individuelles et
  groupées, pendant un départ.
- `lua5.4 tests/lua/garage_test.lua` suspend la lecture des personnalisations
  pendant un changement de session ou de voiture. `garage_clic_test.lua`
  vérifie un clic à 200 ms et pendant une lecture en cours. `garage_visites_test.lua`
  et `custom_monde_test.lua` interrompent le verrouillage, l’écriture et la
  relecture pour confronter la base, le modèle et la peinture publiés.
- `lua5.4 tests/lua/reglements_test.lua` interrompt les étapes des transactions,
  simule les reconnexions et les confirmations perdues. `boutique_server_test.lua`
  et `pass_server_test.lua` contrôlent les soldes et les remises.
- `lua5.4 tests/lua/admin_transactions_test.lua` couvre les reprises et la
  purge, y compris si une nouvelle action arrive pendant le rattrapage.
  `python3 -m unittest discover -s tests -p test_historique_admin.py`
  exécute les requêtes d'historique dans SQLite sur des comptes liés et distincts.
- `lua5.4 tests/lua/screen_server_test.lua` et `screen_client_test.lua`
  utilisent des UID distincts des adresses de livraison. `admin_commands_test.lua`
  reproduit une arrivée pendant la lecture du rôle dans `/whoami`.
- `lua5.4 tests/lua/db_visites_test.lua` suspend le retrait d’une visite
  pendant une seconde arrivée ou un départ. `admin_visites_test.lua`,
  `admin_sanctions_test.lua`, `screen_server_test.lua` et
  `killcam_server_test.lua` distinguent un départ de l’ancien titulaire,
  la vraie déconnexion, le retour au lobby et la réouverture du registre.

## Distribution des fichiers du serveur

Les migrations restent sur le disque du serveur. Le registre de gf_db les
référence et le serveur les lit avec `LoadResourceFile`. Ne pas les ajouter
à `files`. Après démarrage, vérifier que les index `resource.rpf.db` du
cache des ressources ne mentionnent aucun fichier SQL.

Les [essais avec deux joueurs et deux serveurs de test](protection-addons.md#recette)
distinguent le filtrage des dégâts, la distribution réelle, le rendu des
armes et le droit d'exécuter une ressource.

## Killcam à deux joueurs

Sur un serveur de développement, prévoir comme victime un joueur de rôle
`fondateur`, seul habilité à lire les archives, et un tireur de rang inférieur.
Contrôler le journal des deux clients et du serveur après chaque essai.
Relever le délai entre la mort et la première image.

1. En Redzone, après dix secondes de mouvement, faire éliminer le fondateur
   par le tireur. Vérifier l'attente, le HUD, l'heure et une séquence de
   mouvement fluide, puis la pause, le ralenti, le pas image par image
   et le retour au jeu par Échap. Refaire en attaque en échangeant les rôles.
2. De retour en Redzone, le fondateur ouvre le direct dans F8 avec
   `screen <uid du tireur> haute`, puis refait l'essai avec `ultra`.
   Fermer le direct avec `screen` pendant l'envoi du clip. Vérifier que les
   deux joueurs restent connectés et qu'aucun `packet overflow` n'apparaît.
3. Ouvrir les archives avec `killcams` dans F8 ou, depuis l'accueil, dans
   F10 [en service](zone-staff.md). Lire deux fois le même clip, changer
   de clip pendant le chargement, puis fermer avant le premier affichage.
   Vérifier que le lecteur reste fermé et que le jeu récupère les commandes.
   Si le fondateur a pris son service, le quitter et rejoindre la Redzone.
4. Refaire après une réapparition et un nouveau décès rapproché. Le clip, le
   nom et l'attente doivent correspondre à la dernière mort. Une réapparition
   forcée ferme la vidéo. Un échange de tirs où les deux joueurs meurent doit
   préserver les dernières images disponibles de chacun.
5. Couper la killcam de la victime, vérifier la réapparition sans attente et
   la présence du clip dans la liste admin. Réactiver la préférence. Comparer
   les scores et les journaux de mort aux éliminations réalisées.

## Direct admin à deux joueurs

Sur le serveur de développement, vérifier le démarrage de `gf_screen` et
`gf_admin` dans le journal. Prévoir un admin et une cible de rang inférieur.
Le plafond de 60 i/s appliqué au jeu pendant les mesures est distinct de la
cadence du direct.

1. La cible rejoint la Redzone. L'admin [prend son service](zone-staff.md)
   et ouvre **F10 → Voir son écran** en Haute. La cible
   court et tourne la caméra pendant trente secondes. Relever dans le bandeau
   la résolution, la cadence stabilisée (objectif 1 280 × 720 et 30 i/s en
   16/9 sur une liaison suffisante), les pauses éventuelles et la lisibilité
   en mouvement. Compter les pauses de 200 ms ou plus et relever la plus
   longue. Vérifier la correspondance de la vie, de l'arme et du chargeur.
2. Rouvrir F10 depuis la vue, passer par Basse, Moyenne, Ultra puis Haute
   sur la même cible. Observer trente secondes en Ultra. Vérifier dans le
   bandeau la prise en compte de chaque réglage sans retour à l’ancien.
   Cliquer sur **Quitter** en haut à droite et reprendre cinq fois, dont une
   fermeture avant la première image et une juste après un réglage.
   En partie, fermer aussi par Échap et vérifier que seul le deuxième
   appui ouvre le menu de pause.
   À chaque arrêt, vérifier la disparition du direct, la reprise des commandes
   et la présence de la cible. La cible doit rester maître de son clavier et
   de sa souris. Si le mode change pendant la vue, vérifier au retour que le
   lobby réapparaît quand le dernier calque se ferme.
3. L'admin ferme le direct, quitte le service et rejoint la cible en Redzone.
   Dans F8, il relance le direct avec `screen <id de la cible> haute`.
   La cible élimine l'admin pendant le direct. L'admin arrête
   le direct avec `screen` dans F8 dès l'élimination, pendant l'envoi du clip.
   Vérifier la lecture normale de la killcam et la présence de la cible dans
   la liste des joueurs.
   Refaire l'essai avec de la latence et en quittant la session admin.
4. Dans le journal des actions, contrôler l'entrée `screen` et le détail
   `qualite=haute`. Rechercher `packet overflow`, `SCRIPT ERROR` et les erreurs
   de capture ou de décodage `gf_screen` dans les journaux du test. Aucun
   de ces messages ne doit apparaître. Noter les cadences et la durée du plus
   long gel, sans joindre d'identifiants ni de vidéo de joueur.

## Acceptation en jeu de l'anti-triche

1. Deux joueurs en Redzone s'équipent et font apparaître leur véhicule.
   Vérifier les apparitions normales et l'absence de refus de débit.
2. À découvert, effectuer un tir puis une élimination. Vérifier la killcam,
   les dégâts et l'absence de signalement d'obstacle sur ce cas témoin.
3. Refaire le scénario près d'une couverture traversable. Comparer les
   éventuels journaux `obstacle-signale` à la vidéo, sans sanction ni
   changement du score. Mesurer aussi la distance des coups de poing.
4. Avec trois adversaires, contrôler `serie-tete` après huit impacts à
   la tête en vingt secondes sans touche au corps, sur les trois joueurs.
5. Vérifier les escaliers, une chute, une téléportation administrateur et
   une sortie de véhicule. Aucun de ces cas normaux ne doit déclencher
   `montee-impossible`. Vérifier les soins et l'armure du mode sans alerte.

## Escouades et cycle des parties

La suite lance `lua5.4 tests/lua/escouades_test.lua`. Elle énumère 11 110
files de une à quatre escouades et les 120 permutations des groupes de 8, 7,
6, 5 et 4 joueurs. Un calcul exhaustif indépendant vérifie la priorité et
l'écart minimal dans la limite de chaque mode. Les scénarios
`attack_cycle_test.lua`, `domination_server_test.lua`, `lobby_queue_test.lua`
et `redzone_scoreboard_test.lua` couvrent aussi les interruptions, les
anciens rappels et le retour de la même visite après redémarrage de la base.
Les suites `participants_test.lua`, `attack_radio_test.lua` et
`journal_participations_test.lua` distinguent un départ ancien, une
déconnexion effective et un changement de titulaire pendant le rappel.
Elles vérifient aussi la présence pendant une panne, le canal de la nouvelle
équipe et les arrivées en attente de confirmation du compte.
Le journal rejoue une rotation après relance et les deux ordres de fermeture
du registre. Les essais de Domination, de `db_visites_test.lua` et de
`core_identites_test.lua` font disparaître le nom avant les identifiants
et vérifient la libération de la place sans reprise sur la visite suivante.
Le lobby croise les UID publics de deux joueurs avec leurs adresses réseau.
`lobby_queue_test.lua` vérifie les invitations, les votes, la réponse différée
d’un profil et la durée de présence. `lobby_characters_test.lua` remplace
l’auteur ou la cible de `/resetchar` avant la suppression. Les suites
`lobby_diffusion_test.lua` et `lobby_cache_profils_test.lua` vérifient les
envois groupés et le profil actif lors d’un départ tardif.

En Attaque, `attack_reservations_test.lua` examine les places de deux
joueurs dont les UID et les adresses sont inversés. Il change le titulaire
pendant la lecture de la carte, le contrôle du mode et la réponse de la
file. `attack_visites_test.lua` retarde le transfert de 0 à 5 100 ms et
vérifie l’instance qui consigne la première mort. Il suspend la lecture
des armes, du casier ou des accessoires, puis change de vie, de participation
ou de visite avant la remise. Un retour technique du registre doit permettre
une nouvelle lecture pour la place déjà occupée. Une ancienne sélection
ne doit pas supplanter le choix de la manche suivante.

En Redzone, `redzone_visites_test.lua` croise les UID et les adresses
pendant une entrée, une rotation et un retour en jeu. Le test retarde
chaque lecture du casier, déplace le joueur dans la zone, change sa
visite, sa vie ou sa partie et enchaîne deux sélections. Une annonce
de mort différée peut être confirmée ou rejetée pendant l’entrée.
Après une rotation, le test retarde l’actualisation de la santé et tente
un tir dans chaque sens avant le retour du casier. Le podium ne doit garder
aucun score de la carte précédente, même après une coupure du registre.
Il couvre aussi deux points identiques ou proches, une position initiale
illisible et un départ rapide du nouveau point avec ou sans surveillance.
Un rappel du lobby ne remplace jamais une apparition en jeu et le retour
au lobby autorise sa propre réapparition. `core_ready_test.lua` vérifie
qu’une santé nulle, non finie ou inaccessible n’autorise pas de rejeu.
`redzone_reprise_casier_test.lua` charge les trois ressources du cœur,
de l’inventaire et du mode. Il retarde la requête SQL de 0 à 14 001 ms
à l’entrée, au changement de carte et lors du retour après une mort.
`redzone_scoreboard_test.lua` contrôle les ouvertures hors du mode
pendant une réouverture et les commandes interrompues par une rotation.
Les trois modes et `participants_test.lua` couvrent aussi le retour
d’un UID à une nouvelle adresse avant le signal du départ précédent.

Le test `domination_visites_test.lua` croise les adresses et les UID. Il
refuse les escouades incomplètes, les doublons et les remplacements sans
confirmation. Il suspend la lecture du casier et des accessoires pendant
l’entrée et la réapparition. La partie doit jeter le résultat ancien.
Une réouverture technique permet à une place déjà occupée de redemander
l’équipement. Un transfert encore en attente exige une nouvelle réservation.
Le test `armes_visites_test.lua` utilise le noyau, Domination et le vrai
casier avec une base simulée. Il retarde la lecture, l’écriture et le choix
mis en file, puis vérifie séparément la sauvegarde et la remise immédiate.
Il couvre aussi une seconde sélection plus rapide, une nouvelle vie et le
refus du mode pendant la lecture des accessoires.

Le test de Domination suspend la vérification des comptes au point décisif,
recrée la ressource pendant la panne et contrôle tous les emplacements en
six contre douze. Le test `admin_commands_test.lua` annule un transfert
entre son annonce et sa confirmation et fait partir le chef juste après.
`node --test tests/js/lobby_file.test.js tests/js/menu_nav.test.js`
vérifie les compteurs, les seuils et le texte du menu. Les tests de la file
et du relais `lobby_nui_callbacks_test.lua` couvrent aussi deux invitations
du même groupe, un clic sur une carte remplacée et un refus en retard.

### Essai multijoueur de développement

1. Deux joueurs dans la même escouade lancent une recherche Domination.
   Un administrateur force le départ. Laisser expirer une confirmation.
   Vérifier que les deux restent ensemble, puis accepter sans voter.
2. Avec un adversaire dans un autre groupe, tester les tirs et le retour
   après une mort. À la fin, les scores doivent être visibles et les quatre
   compteurs personnels, l'XP et les trèfles identiques à leur valeur initiale.
   Répéter en quittant la partie pendant le chargement du casier. Au lobby,
   contrôler la protection du personnage et l’absence d’armes ou de tableau
   de l’ancienne partie, y compris après reconnexion.
3. En Attaque, contrôler que la radio atteint son seul camp, y compris avec
   un deuxième match en parallèle. Vérifier les UID des clips dans la liste
   admin et les places des véhicules à l'inversion des camps.
   Pendant le choix des armes, revenir au lobby puis rejoindre un autre
   essai. Vérifier l’absence du premier menu, des objets et des annonces
   de la partie quittée. Une élimination avant le début d’un essai doit
   garder la même instance et la marque de test dans le journal.
4. En Redzone, quitter puis revenir pendant les trois secondes après un décès.
   Refaire avec une vidéo en cours et avec `nextmap`. Une nouvelle apparition
   ne doit jamais être suivie du rappel de la précédente.

## Journal des matchs et reprise

`lua5.4 tests/lua/journal_reprise_test.lua` couvre les tailles 0, 1, 200,
201 et 401, la copie tronquée, la perte de confirmation, la requête suspendue,
les limites de l'arrêt et l'ordre après reprise. `journal_test.lua` exerce
la saturation. `journal_modes_test.lua` et `journal_participations_test.lua`
produisent deux mondes de Domination et un transfert en Attaque.
`python3 -B -m unittest discover -s tests -p test_recalculer_match.py`
compare les exports Lua et le classement effectivement émis, vérifie le
retour en Redzone, puis distingue un écart de score d'un fichier illisible.
En Attaque et Domination, le test permute les homonymes à égalité et vérifie
les effectifs de chaque équipe. Il refuse les compteurs manquants ou booléens.

Pour la mesure de file, remplir un tampon avec 200, 2 000 puis 20 000 lignes,
collecter les objets inutiles, chronométrer avec `os.clock()` uniquement
`Journal.extraireLot(tampon, 200)` et prendre la médiane de sept essais.
En Lua 5.4 sous Coder, les temps observés le 22 décembre 2026 sont passés
respectivement de 0,355 à 0,052 ms, de 5,126 à 0,187 ms et de 69,075 à
0,492 ms. Ces mesures excluent SQL et le réseau.

Pour l'essai sur une pile de développement dédiée, émettre des phases
numérotées avec un nom de série unique, arrêter le journal, constater le
nombre de lignes en base et dans la dernière copie, puis le relancer deux
fois. Vérifier la série en ordre de clé primaire, le nombre de valeurs
distinctes et leur somme. Avec 20 000 lignes sur disque et aucune en base,
l'essai FXServer et MariaDB du 22 décembre a récupéré les 20 000 dans
l'ordre en 9,13 s, arrêt compris, sans doublon à la seconde lecture.
Les temps observés servent de repère local.

## Éditeur, photos et personnalisation

La suite de Coder inclut les contrôles ci-dessous. On peut les isoler avec
`lua5.4 tests/lua/<nom>_test.lua` ou lancer le test d'interface avec
`node --test tests/js/maps_editeur.test.js`.

| Tests | Ce qu'ils vérifient |
|---|---|
| `stockage_editeur` | Création, modification, suppression, état actif, changement du véhicule de base. Erreurs de lecture, encodage, écriture, troncature et renommage, relecture après redémarrage, modification extérieure. |
| `maps_validation`, `maps_editeur` en JavaScript | Noms ASCII et multioctets, contours convexes et concaves parcourus dans les deux sens, refus des croisements et des aires nulles, compatibilité du catalogue livré et attente de confirmation. |
| `custom_monde`, `custom_client`, `accessories_inventory` | Recyclage d'une adresse, collisions de mondes, 150 suites de transitions, changement de compte, réouverture et révocation pendant les photos, le chargement de la scène, le modèle ou l'édition. |
| `thumbs_stockage`, `thumbs_batches`, `thumbs_no_overwrite` | Fichiers livrés, troncatures, CRC, captures répétées, changement de visite pendant la lecture des droits et réponse tardive lors du remplacement d'une photo. |
| `audit_server`, `obstacle_client` | Mesures sur 300 joueurs, réattribution d’adresse, vérification du personnage observé et rapprochement avec une mort confirmée. |

Sur une pile jetable, charger une copie des données de test, enregistrer une
carte avec un nom terminé par un émoji, puis refuser l'écriture et vérifier
les cartes actives et les notifications. Recharger le module pour contrôler
le disque. Refaire le même essai sur le choix du modèle de base. Remplacer
un PNG de taille nulle et vérifier que la seconde capture automatique laisse
la première intacte. Utiliser uniquement des fichiers de test pour ces essais.
