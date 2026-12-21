# Tests du dépôt

La [stratégie de test](methode/strategie-de-test.md) précise les niveaux requis.
Dans Coder, la commande complète est `projet run "bash scripts/verifier-docker.sh"`.
Dans le tableau, « suite » désigne cette commande. Les essais FiveM se font
sur le poste de développement avec Docker.

| Pratique | État et commande |
|---|---|
| Unitaires | En place dans la suite, modules Lua, JavaScript et Python |
| Fonctionnels | En place dans la suite, handlers Lua avec le harnais FiveM et visionneuse avec `node --test tests/js/screen_direct.test.js` |
| Propriétés | En place dans la suite, suites à graine fixe dans `tests/lua/apparition_test.lua` |
| Fuzz | En place dans la suite, `lua5.4 tests/lua/screen_flux_test.lua` génère des octets arbitraires et altère les entrées avec une graine fixe |
| Mutation | Manuelle, retirer une directive `server_only` ou inverser le contrôle de session dans une copie et relancer la suite |
| Couverture | En place pour le périmètre de distribution, parcours des ressources SOL par `DistributionClient` dans la suite. Pour les pages du direct, `node --test --experimental-test-coverage tests/js/screen_direct.test.js` mesure les lignes, fonctions et branches |
| Contrat | En place dans la suite, `tests/test_contrats.py` et `tests/test_evenements.py` |
| Lint | En place dans la suite, Luacheck, Ruff et ShellCheck |
| Analyse statique | En place dans la suite, syntaxe Lua et JavaScript, Actionlint et Hadolint |
| Acceptation | Sur serveur de développement, `python scripts/scenario.py scripts/scenarios/manche-attaque.json`, puis essais en jeu selon la matrice et [direct à deux joueurs](#direct-admin-à-deux-joueurs) |
| Smoke | En place, `docker compose -f docker-compose.yml -f docker-compose.dev.yml up -d --force-recreate fxserver` avec TXADMIN=false et MAX_PLAYERS=48, puis lecture des journaux |
| Configuration | En place dans la suite, contrôles de server.cfg et des manifestes par `tests/test_depot.py` |
| Sécurité et modèle de menaces | En place dans la suite, Gitleaks et `DistributionClient`. Tout fichier fourni au joueur est considéré comme copiable. `lua5.4 tests/lua/screen_server_test.lua` vérifie les droits, la cible et les paquets tardifs ou mal formés |
| Performance et charge | `lua5.4 tests/lua/net_guard_test.lua` simule 20 000 demandes de création réparties entre huit joueurs et contrôle les plafonds et la reprise. `lua5.4 tests/lua/screen_flux_test.lua` vérifie le budget du direct avec le débit de la killcam sur 1 991 limites de réception. La capacité du serveur réel reste à mesurer |
| Intégration | En place dans la suite, `lua5.4 tests/lua/screen_client_test.lua` relie deux clients Lua et le serveur pendant 60 secondes simulées. Sur le serveur du smoke, `docker compose logs fxserver` doit confirmer que gf_db a mis le schéma à jour |
| Régression visuelle | Sur Windows avec FiveM, `python scripts/verifier_nui.py` |

Les migrations restent sur le disque du serveur. Le registre de gf_db les
référence et le serveur les lit avec `LoadResourceFile`. Ne pas les ajouter
à `files`. Après démarrage, vérifier que les index `resource.rpf.db` du
cache des ressources ne mentionnent aucun fichier SQL.

## Direct admin à deux joueurs

Sur le serveur de développement, vérifier le démarrage de `gf_screen` et
`gf_admin` dans le journal. Prévoir un admin et une cible de rang inférieur.
Le plafond de 60 i/s appliqué au jeu pendant les mesures est distinct de la
cadence du direct.

1. En Redzone, l'admin ouvre **F10 → Voir son écran** en Haute. La cible
   court et tourne la caméra pendant trente secondes. Relever dans le bandeau
   la résolution, la cadence stabilisée (objectif 1 280 × 720 et 30 i/s en
   16/9 sur une liaison suffisante), les pauses éventuelles et la lisibilité
   en mouvement. Vérifier la correspondance de la vie, de l'arme et du chargeur.
2. Passer par Basse, Moyenne, Ultra puis Haute sur la même cible. Vérifier
   le changement dans le bandeau et l'absence de retour à un ancien réglage.
   Arrêter puis reprendre cinq fois, dont une fermeture dès l'ouverture.
   L'image doit disparaître à chaque arrêt et le joueur doit rester en jeu.
3. En laissant le direct ouvert, la cible élimine l'admin. L'admin arrête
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
