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

## Sauvegarde des cartes et du véhicule de base

La suite de Coder inclut les contrôles ci-dessous. On peut les isoler avec
`lua5.4 tests/lua/<nom>_test.lua` ou lancer le test d'interface avec
`node --test tests/js/maps_editeur.test.js`.

| Tests | Ce qu'ils vérifient |
|---|---|
| `stockage_editeur` | Création, modification, suppression, état actif, changement du véhicule de base. Erreurs de lecture, encodage, écriture, troncature et renommage, relecture après redémarrage, modification extérieure. |
| `maps_validation`, `maps_editeur` en JavaScript | Noms ASCII et multioctets, contours convexes et concaves parcourus dans les deux sens, refus des croisements et des aires nulles, compatibilité du catalogue livré et attente de confirmation. |

Sur une pile jetable, charger une copie des données de test, enregistrer une
carte avec un nom terminé par un émoji, puis refuser l'écriture et vérifier
les cartes actives et les notifications. Recharger le module pour contrôler
la persistance. Recommencer en changeant le véhicule de base.
