# Tests du dépôt

La [stratégie de test](methode/strategie-de-test.md) précise les niveaux requis.
Dans Coder, la commande complète est `projet run "bash scripts/verifier-docker.sh"`.
Dans le tableau, « suite » désigne cette commande. Les essais FiveM se font
sur le poste de développement avec Docker.

| Pratique | État et commande |
|---|---|
| Unitaires | En place dans la suite, modules Lua, JavaScript et Python |
| Fonctionnels | En place dans la suite, handlers Lua avec le harnais FiveM |
| Propriétés | En place dans la suite, suites à graine fixe dans `tests/lua/apparition_test.lua` |
| Fuzz | Sans objet pour les déclarations statiques des manifestes, sans entrée joueur |
| Mutation | Manuelle, retirer une directive `server_only` dans une copie et relancer la suite |
| Couverture | En place pour le périmètre de distribution, parcours des ressources SOL par `DistributionClient` dans la suite. Aucun taux de lignes mesuré |
| Contrat | En place dans la suite, `tests/test_contrats.py` et `tests/test_evenements.py` |
| Lint | En place dans la suite, Luacheck, Ruff et ShellCheck |
| Analyse statique | En place dans la suite, syntaxe Lua et JavaScript, Actionlint et Hadolint |
| Acceptation | Sur serveur de développement, `python scripts/scenario.py scripts/scenarios/manche-attaque.json`, puis essais en jeu selon la matrice |
| Smoke | En place, `docker compose -f docker-compose.yml -f docker-compose.dev.yml up -d --force-recreate fxserver` avec TXADMIN=false et MAX_PLAYERS=48, puis lecture des journaux |
| Configuration | En place dans la suite, contrôles de server.cfg et des manifestes par `tests/test_depot.py` |
| Sécurité et modèle de menaces | En place dans la suite, Gitleaks et `DistributionClient`. Tout fichier fourni au joueur est considéré comme copiable |
| Performance et charge | `lua5.4 tests/lua/net_guard_test.lua` simule 20 000 demandes de création réparties entre huit joueurs et contrôle les plafonds et la reprise. La capacité du serveur réel reste à mesurer |
| Intégration | Sur le serveur du smoke, `docker compose logs fxserver` doit confirmer que gf_db a mis le schéma à jour |
| Régression visuelle | Sur Windows avec FiveM, `python scripts/verifier_nui.py` |

Les migrations restent sur le disque du serveur. Le registre de gf_db les
référence et le serveur les lit avec `LoadResourceFile`. Ne pas les ajouter
à `files`. Après démarrage, vérifier que les index `resource.rpf.db` du
cache des ressources ne mentionnent aucun fichier SQL.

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
