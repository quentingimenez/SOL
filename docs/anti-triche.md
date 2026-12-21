# Anti-triche — état réel

Ce document décrit l'état du dépôt au **21 décembre 2026**. C'est un
document d'état, **pas une certification** : il ne promet aucune sanction et
ne qualifie pas le serveur d'« anti-cheat ». Il dit ce que le serveur décide,
ce que le client applique encore et ce qui reste ouvert avant une ouverture
au grand public.

Il complète les règles S1 à S9 de [`regles-de-code.md`](regles-de-code.md)
§ 1 et les chantiers C1, C3, C5, C28, C35 et C41 de
[`chantiers-techniques.md`](chantiers-techniques.md). La surface réseau est
détaillée dans [`evenements-serveur.md`](evenements-serveur.md), le scénario
de mesure en jeu dans [`tests.md`](tests.md#acceptation-en-jeu-de-lanti-triche).

Chaque affirmation technique cite un fichier et un symbole (fonction,
réglage, événement) à chercher dans le dépôt. Les numéros de ligne ne sont
pas cités : ils se périment à chaque PR. Les chemins `gf_*` sont relatifs à
`server-data/resources/[sol]/`.

## En bref

- **Le serveur décide** du score, du crédit des kills, des équipes, de la
  protection des joueurs et des droits d'administration.
- **Le serveur annule** les tirs interdits, dont ceux d'une arme non
  attribuée contre un adversaire identifié, les dons d'armes et les projectiles
  réseau, les explosions, les actions sur le personnage d'un autre joueur,
  les entités réseau hors liste et toute écriture de state bag par un client.
- **Le client applique encore** la vie, l'armure, les munitions, les armes
  données, le véhicule de mode et une partie des dégâts.
- **Le serveur détecte sans sanctionner** : vie, armure, déplacements et
  indices de visée sont signalés au journal, jamais punis.
- **La sanction est humaine** : un modérateur peut expulser ou bannir. Aucun
  ban ni aucune expulsion automatique.

## Ce que le serveur décide

| Domaine | Mécanisme | Code |
|---|---|---|
| Score et fin de manche | Machine à états pure côté serveur : phases, score, victoire, forfait | `gf_attack/rules.lua` (`AttackRules`) |
| Crédit du kill | Le tueur ne vient jamais du client : c'est le dernier dégât autorisé (`lastDamager`), vieux de moins de `Config.KillCreditWindow` (10 s), dans le même mode, à moins de `Config.MaxKillDistance` (600 m). Le `killerId` de `baseevents` est ignoré | `gf_core/server.lua` (`tireurCreditable`, `traiterMort`), `gf_core/validation.lua` (`Validation.tueurValide`) |
| Mort | Avec `Config.ValidateDeathHealth`, une mort annoncée n'est retenue que si la vie vue par le serveur est à 0. `Config.DeathWatch` constate aussi les morts que le client n'annonce pas | `gf_core/server.lua` (`handleDeath`, boucle `DeathWatch`) |
| Départ en combat | Quitter un combat compte comme une mort, au crédit du dernier tireur ([ADR 0019](adr/0019-quitter-un-combat.md)) | `gf_core/server.lua` (`quitterCombat`), `Config.CombatLeaveIsDeath` |
| Tirs interdits | Tir sur un coéquipier, un joueur protégé, un joueur d'un autre mode ou d'une autre instance, depuis le lobby, ou refusé par la règle du mode (zone) : `CancelEvent()` et refus journalisé. Les tables du serveur `Modes`, `Proteges` et `Equipes` font foi | `gf_core/server.lua` (`raisonVictime`, gestionnaire `weaponDamageEvent`) |
| Arme hors loadout | Refusée et annulée (`arme-hors-loadout`) : 39 refus d'un même joueur relevés en production le 26/11/2026 | `gf_core/shot_validation.lua`, `Config.ShotValidation.actions` |
| Cibles multiples | Au plus 16 victimes par événement (`maxVictims`). Tir mêlé (une victime permise, une refusée) : tout est annulé, puis le serveur rend lui-même un dégât borné à `degatMax` (200) aux seules victimes permises | `gf_core/victimes.lua` (`Victimes.trier`, `Victimes.montant`), événement `gf_core:degat` |
| Explosions et chocs | Toute `explosionEvent` est annulée et journalisée. `WEAPON_EXPLOSION`, `WEAPON_RUN_OVER_BY_CAR` et `WEAPON_RAMMED_BY_CAR` sont refusés entre joueurs | `gf_core/server.lua` (gestionnaire `explosionEvent`), `Config.ShotValidation.forbidden` |
| Garde réseau (SEC-06) | Le serveur annule `giveWeaponEvent` et `startProjectileEvent` même sur soi ou sans cible reconnue. Il annule aussi `removeWeaponEvent`, `removeAllWeaponsEvent`, `clearPedTasksEvent`, `ptFxEvent` et `fireEvent` visant le personnage d'un autre joueur. `entityCreating` refuse les entités hors liste. Les rafales sont plafonnées par joueur ([ADR 0023](adr/0023-debit-reseau.md)) | `gf_core/server_net_guard.lua`, `gf_core/net_guard.lua`, `Config.NetGuard`, `Config.NetGuardAllowed` |
| State bags | `sv_stateBagStrictMode true` : FXServer jette tout state bag écrit par un client. Le garde de `gf_core` reste en second rideau : il rétablit la valeur du serveur et journalise. Aucune décision ne lit un state bag | `server-data/server.cfg`, `gf_core/state_guard.lua`, `gf_core/server.lua` (`AddStateBagChangeHandler`) |
| Droits d'administration | `Peut(src, action, cible)` est le seul point de décision. Les rôles en base sont relus à chaque appel ; le fondateur est reconnu par l'ACE `Config.AdminAce` ([ADR 0018](adr/0018-roles-et-bannissements.md)) | `gf_core/droits.lua`, `gf_core/roles.lua` |
| Verrous FXServer | La CI vérifie `sv_scriptHookAllowed 0`, `sv_pureLevel 1`, `sv_endpointPrivacy true`, `sv_stateBagStrictMode true`, `sv_enableNetworkedSounds false`, `sv_enableNetworkedPhoneExplosions false` et `sv_enableNetworkedScriptEntityStates false` | `server-data/server.cfg`, `tests/test_depot.py` (`ConfigurationServeur`) |

### Motifs de validation des tirs

Quand un tir vise un autre joueur identifié, le serveur vérifie l'arme du
tireur. Il annule le dégât si le mode n'a pas encore attribué l'équipement,
y compris pendant une transition. Les poings restent autorisés
([ADR 0028](adr/0028-protection-addons.md)).

Dans `gf_core/config_serveur.lua`, `Config.ShotValidation.actions` fixe
la réponse par motif. Le mode `journal` laisse passer la touche et inscrit
`journal-<motif>` dans le journal. Les seuils encore en observation
demandent des mesures en jeu avant tout refus (chantiers C1 et C6).

| Motif | Action par défaut |
|---|---|
| `arme-hors-loadout`, `loadout-inconnu` | refuser |
| `tireur-mort`, `distance` | journal |
| `degat-plafond`, `cadence` | journal |
| `poing-degat`, `poing-cadence` | journal |

## Ce qui reste ouvert

### Dégâts et cadence

`damageCaps` et `fireIntervals` ne contiennent que les poings
(`WEAPON_UNARMED`), en journal : les armes à feu n'ont ni plafond de dégât ni
cadence (`Config.ShotValidation`, `gf_core/config_serveur.lua`). Un one-shot ou une
cadence anormale ne sont donc pas bloqués. Une touche mortelle annonce 484 à
730 de dégât, sans rapport stable avec l'arme, et `willKill` vient du client
du tireur : exempter ces touches ouvrirait une faille. La cadence lit
`damageTime`, fourni par le tireur, avec une tolérance `networkToleranceMs`
de 50 ms. La distance reste en journal et n'est pas limitée arme par arme.

### Vie, armure, munitions, armes

Le client applique encore lui-même :

- les soins et le kevlar acceptés par le serveur (`SetEntityHealth`,
  `SetPedArmour` dans `gf_attack/client.lua`) ;
- les armes et leurs munitions illimitées (`GiveWeaponToPed`,
  `SetPedInfiniteAmmo` dans `gf_core/client.lua`) ;
- l'armure de départ (`gf_core/client.lua`), et la vie et l'armure
  d'apparition en Redzone (`gf_redzone/client.lua`) ;
- le dégât d'un tir mêlé, reçu par `gf_core:degat` et appliqué par
  `ApplyDamageToPed` dans `gf_core/client.lua`.

Le serveur ne fait qu'observer ces valeurs (voir plus bas, chantier C3). La
vie qu'il lit suit celle du client avec plusieurs secondes de retard
(preuve du 27/11 dans [`chantiers-techniques.md`](chantiers-techniques.md)).

### Véhicule de mode

Le client crée le véhicule de mode en réseau (`CreateVehicle(…, true,
false)` dans `gf_core/client.lua`) et le rend invincible lui-même
(`SetEntityInvincible`, `SetVehicleCanBreak`). Aucun
`CreateVehicleServerSetter` n'existe dans le dépôt. C'est ce qui empêche de
poser `sv_entityLockdown` (C5).

### Règles de mode et zone d'Attaque

- Pendant un `restart gf_redzone`, la règle de zone n'existe plus et
  `Config.ModeRuleErrorAction` vaut `'accepter'` : les tirs redeviennent
  libres (C28).
- Les dégâts hors zone d'Attaque sont appliqués par le client
  (`gf_attack/client.lua`). Le serveur ne contrôle ni la sortie de zone ni
  la pose hors zone (C35).
- Le chrono d'Attaque se met en pause sans limite tant qu'un attaquant est
  dans la zone : `Config.MaxPauseEnabled = false` dans
  `gf_attack/config_serveur.lua`, plafond à décider (C35, SEC-10).

### Contrôle des fichiers et verrous FXServer

Le réglage `sv_pureLevel 1` tolère les sons et les modifications graphiques
reconnues. Il ne chiffre aucun fichier transmis au joueur. Le guide de
[protection des ajouts](protection-addons.md) décrit les limites pour les
scripts, modèles et textures.

Les contrôles suivants restent ouverts dans `server-data/server.cfg` et
au chantier C5.

- `sv_enforceGameBuild` demande un essai avec un vrai client ;
- `sv_entityLockdown` refuserait la voiture des modes et l'aperçu du Casier,
  créés par le client ;
- `sv_filterRequestControl` refuserait toute prise de contrôle, car nos
  mondes n'ont pas de population.

### Économie

`openCrate` de `gf_stats/trefles.lua` garde des défauts que la boutique a
corrigés : verrou sans délai de garde et remboursement non contrôlé (C31).

## Détection, pas sanction

Toutes les anomalies passent par l'événement `gf:anomalie` et sont écrites
par `gf_journal`, avec une limite de débit par joueur. Les seuils de
`gf_audit/config.lua` sont des valeurs de départ, **non mesurées en jeu**.

| Anomalie | Source | Ce qui est signalé |
|---|---|---|
| `touche-mortelle-sans-mort`, `soin-sans-objet`, `vie-hors-limite`, `armure-hors-limite` | `gf_audit/audit.lua` (C3) | vie ou armure qui ne suit pas les touches et les objets utilisés |
| `deplacement-impossible`, `montee-impossible` | `gf_audit/position.lua` (C35) | déplacement ou montée à pied plus rapide que la réserve permise |
| `serie-tete`, `obstacle-signale` | `gf_audit/server.lua` ([ADR 0023](adr/0023-debit-reseau.md)) | indices de visée, pour orienter une revue humaine de la killcam |
| `state-bag` | `gf_core/server.lua` (C4) | state bag réécrit par un client, valeur rétablie |
| `refus-reseau` | `gf_core/server_net_guard.lua` (SEC-06) | action réseau refusée ou en surnombre |

Les refus de tir vont aussi au journal des touches (`gf:hit`) et en console,
limités par `Config.RefusLogRateLimit`.

Ces alertes ne prouvent ni une visée assistée ni un affichage à travers les
murs. **Aucune sanction n'est automatique** : c'est une décision écrite
([ADR 0023](adr/0023-debit-reseau.md)).

La modération est humaine ([ADR 0018](adr/0018-roles-et-bannissements.md)) :

- bannissement par un modérateur, vérifié à la connexion, sans retenir
  l'adresse IP (`gf_core/bans.lua`, table `gf_bans`) ;
- expulsion, observation et écran en direct
  ([ADR 0024](adr/0024-ecran-admin-direct.md)) ;
- vidéos de killcam, réservées au fondateur (`killcams` dans
  `gf_core/droits.lua`) ;
- journal des actions d'administration (`gf_admin_log`).

## Sécurité opérationnelle

En place :

- aucun secret suivi : gitleaks sur tout l'historique (`--log-opts=--all`
  dans `.github/workflows/qualite.yml`) ;
- MariaDB sur le seul réseau interne `backend`, sans port publié
  (`docker-compose.yml`) ;
- txAdmin publié sur `127.0.0.1` seulement (`docker-compose.yml`) ;
- FXServer sans root (`USER 10001:10001` dans `Dockerfile`), avec
  `cap_drop: ALL`, `no-new-privileges` et `pids_limit` ;
- secrets exclus de l'image (`.env`, `secrets/`, `server-data/secrets.cfg`
  dans `.dockerignore`) ;
- déploiement par digest seulement : `verifier_reference` de
  `scripts/deployer.sh` refuse une image sans `@sha256:`.

Points ouverts, regroupés au chantier C41 :

- le `chmod 600` de `secrets.cfg` n'est que tenté (`|| true` dans
  `docker/entrypoint.sh`) ;
- le runbook [`rotation-secrets.md`](runbooks/rotation-secrets.md) génère le
  mot de passe par `openssl rand -base64 32`, qui peut contenir `/`. Or
  `docker/entrypoint.sh` ne fait qu'avertir quand le mot de passe casse la
  chaîne `mysql://`, et oxmysql ne se connecte plus ;
- `.dockerignore` n'exclut ni `restauration/` ni `*.age`, que `.gitignore`
  exclut pourtant ;
- le service FXServer n'est pas en `read_only`, contrairement au bot
  Discord ;
- la signature d'image n'est pas exigée : la CI publie des attestations de
  provenance mais ne signe pas, et `scripts/deployer.sh` ne fait qu'avertir
  quand cosign est absent ou sans clé ;
- `.env.example` donne en exemple une image par tag, que
  `scripts/deployer.sh` refuse.

MariaDB n'a pas `cap_drop: ALL`, et c'est voulu : son entrypoint officiel
utilise setuid, setgid et chown pour passer de root à l'utilisateur mysql
(`docker-compose.yml`).

## Avant une ouverture au grand public

Checklist par priorité :

1. Jouer le scénario d'[acceptation en jeu](tests.md#acceptation-en-jeu-de-lanti-triche),
   mesurer les fausses alertes de `gf_audit` et les motifs en journal, puis
   passer en `refuser` ceux qui ne touchent aucun joueur honnête (C1, C3,
   C35).
2. Remplir les plafonds et les cadences des armes à feu à partir de la mesure
   de C6, sans jamais exempter une touche dont `willKill` vient du client.
3. Passer la vie, les soins et les munitions sous contrôle du serveur (C3).
4. Créer le véhicule de mode côté serveur, puis poser `sv_entityLockdown`.
   Tester `sv_enforceGameBuild` avec un vrai client (C5).
5. Refuser les dégâts d'un mode retiré pendant un redémarrage (C28) ; porter
   la zone d'Attaque et le plafond de pause côté serveur (C35).
6. Corriger les points ouverts de sécurité opérationnelle (C41).
7. Écrire, dans un ADR, la politique de sanction humaine appuyée sur les
   alertes une fois mesurées.

## Ce que la documentation ne doit pas affirmer

- Que le serveur a un « anti-cheat » : toujours dire ce qui est décidé par le
  serveur, ce qui reste ouvert, et citer le fichier.
- Qu'une alerte de `gf_audit` prouve une triche : elle oriente une revue
  humaine.
- Que la règle S1 est atteinte : c'est la cible. Le client applique encore
  la vie, l'armure, les munitions, les armes et une partie des dégâts.
- Que `weaponDamageEvent` ne vient pas du client : FXServer l'émet quand un
  client annonce un dégât, et seuls ses champs sont validés (S4).
