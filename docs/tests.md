# Tests du dépôt

La [stratégie de test](methode/strategie-de-test.md) précise les niveaux requis.
Dans Coder, la commande complète est `projet run "bash scripts/verifier-docker.sh"`.
Dans le tableau, « suite » désigne cette commande. Les essais FiveM se font
sur le poste de développement avec Docker.

| Pratique | État et commande |
|---|---|
| Unitaires | En place dans la suite, modules Lua, JavaScript et Python. Pour les lots privés, `python3 -m unittest discover -s tests -p 'test_*escrow.py'` dans Coder |
| Fonctionnels | En place dans la suite, handlers Lua avec le harnais FiveM et visionneuse avec `node --test tests/js/screen_direct.test.js` et lecture par `node --test tests/js/killcam_app.test.js` |
| Propriétés | En place dans la suite, suites à graine fixe dans `tests/lua/apparition_test.lua` et budgets pour les limites de 10 à 5 000 fragments/s dans `lua5.4 tests/lua/killcam_debit_test.lua` |
| Fuzz | En place dans la suite, `lua5.4 tests/lua/screen_flux_test.lua` génère des octets arbitraires et altère les entrées avec une graine fixe. `lua5.4 tests/lua/killcam_parts_test.lua` vérifie la restitution de morceaux binaires et les doublons |
| Mutation | Manuelle, retirer une directive `server_only`, faire passer une configuration en script partagé ou inverser le contrôle de session ou des armes dans une copie et relancer la suite. Pour les transferts, inverser dans une copie le contrôle de ticket, de délai ou de session puis lancer `lua5.4 tests/lua/killcam_video_test.lua` et `node --test tests/js/killcam_app.test.js`. Dans le direct, enlever le contrôle de session de Quitter ou celui de révision de la clé, puis lancer `lua5.4 tests/lua/screen_server_test.lua` |
| Couverture | En place pour le périmètre de distribution, parcours des ressources SOL par `DistributionClient` dans la suite. Pour les pages du direct, `node --test --experimental-test-coverage tests/js/screen_direct.test.js` mesure les lignes, fonctions et branches. Même mesure avec `node --test --experimental-test-coverage tests/js/killcam*.test.js` pour la killcam |
| Contrat | En place dans la suite, `tests/test_contrats.py` et `tests/test_evenements.py` |
| Lint | En place dans la suite, Luacheck, Ruff et ShellCheck |
| Analyse statique | En place dans la suite, syntaxe Lua et JavaScript, Actionlint et Hadolint |
| Acceptation | Sur serveur de développement, `python scripts/scenario.py scripts/scenarios/manche-attaque.json`, puis essais en jeu selon la matrice et [direct à deux joueurs](#direct-admin-à-deux-joueurs) et [killcam à deux joueurs](#killcam-à-deux-joueurs) |
| Smoke | En place, `docker compose -f docker-compose.yml -f docker-compose.dev.yml up -d --force-recreate fxserver` avec TXADMIN=false et MAX_PLAYERS=48, puis lecture des journaux |
| Configuration | En place dans la suite, contrôles de server.cfg et des manifestes par `tests/test_depot.py` et des ports de développement par `tests/test_runtime.py` |
| Sécurité et modèle de menaces | En place dans la suite, Gitleaks, `DistributionClient`, essais de préparation et de [comparaison avec un export privé](protection-addons.md), y compris les fichiers de travail présents dans les deux copies et les données de jeu manquantes ou modifiées. Tout fichier fourni au joueur est considéré comme copiable. `lua5.4 tests/lua/screen_server_test.lua` vérifie les droits, la cible et les paquets tardifs ou mal formés. Pour les clips, `lua5.4 tests/lua/killcam_server_test.lua` couvre les droits et les changements de connexion, `node --test tests/js/killcam_lecteur.test.js` vérifie les limites vidéo avant décodage |
| Performance et charge | `lua5.4 tests/lua/net_guard_test.lua` simule 20 000 demandes de création réparties entre huit joueurs et contrôle les plafonds et la reprise. `lua5.4 tests/lua/screen_flux_test.lua` vérifie le budget du direct avec le débit de la killcam sur 1 991 limites de réception et le coût inchangé en fragments des 130 496 tailles de lots possibles. Le test `node --test tests/js/screen_direct.test.js` rejoue les arrivées de lots en désordre et mesure les pauses. La suite exécute aussi `node --test tests/js/killcam_performance.test.js` sur un WebM de 2 Mo et `lua5.4 tests/lua/killcam_server_test.lua` avec 300 identifiants, 150 tickets et un fichier partagé. La capacité du serveur réel reste à mesurer |
| Intégration | En place dans la suite, `lua5.4 tests/lua/screen_client_test.lua` relie deux clients Lua et le serveur pendant 60 secondes simulées. La pile d'interfaces est couverte par `lua5.4 tests/lua/screen_calque_test.lua` et les transitions du lobby par `lua5.4 tests/lua/lobby_scene_test.lua`. Sur le serveur du smoke, `docker compose logs fxserver` doit confirmer que gf_db a mis le schéma à jour |
| Régression visuelle | Sur Windows avec FiveM, `python scripts/verifier_nui.py` |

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
   `screen <id du tireur> haute`, puis refait l'essai avec `ultra`.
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
