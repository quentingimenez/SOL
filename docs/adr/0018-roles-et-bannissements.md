# ADR 0018 — Rôles d'administration et bannissements

- **Statut** : accepté
- **Date** : 2026-12-02
- **Décideurs** : l'utilisateur du projet (décisions de rôles et de bans
  transmises à l'agent de correction)

## Contexte

L'audit de sécurité relève trois constats liés :

- **SEC-15** : le droit admin est « tout ou rien ». `add_ace group.admin command
  allow` donne toute la console à chaque admin, y compris `mysql` d'oxmysql ; un
  admin peut expulser un autre admin et nommer d'autres admins.
- **SEC-16** : le journal d'administration est incomplet. `/trefles` n'écrit
  rien, une ligne est perdue quand la base n'est pas prête, les photos ne sont
  pas journalisées.
- **SEC-08 (partie ban)** : le dépôt n'a aucune commande de bannissement. Le
  seul ban passe par txAdmin, coupé sur Unraid.

## Décision

### Rôles

Quatre niveaux, chacun ayant les droits des niveaux inférieurs :

| Rôle | Stockage | Droits ajoutés |
|---|---|---|
| helper | table `gf_admin_roles` | voir les bans, la liste des joueurs, le journal |
| modérateur | idem | expulser, bannir (durée libre, définitif possible), débannir un ban posé par un modérateur, observer, écran en direct, `goto`, `bring`, geler, message privé |
| admin | idem | lever tout ban, `resetchar`. Aucun don |
| fondateur | **ACE uniquement** (`Config.AdminAce`, défini sur la machine hôte) | gérer les parties (`startround`, `endmatch`, `nextzone`, `endgame`, `nextmap`), faire des dons (arme, voiture, trèfles, coins), donner et retirer un rôle, effacer le journal, et les actions non attribuées (annonce, soin, `setmode`, `setteam`, éditeur de cartes, photos, personnalisation de véhicule) |

- Le fondateur n'est **jamais stocké** en base et ne reçoit jamais de rôle.
- La console du serveur (`src 0`) est traitée comme le fondateur.
- Un rôle en base **ne donne jamais d'ACE** : `add_ace group.admin command allow`
  et `add_ace group.admin sol.admin allow` restent dans `server.cfg` pour le
  fondateur seul.

### Une seule décision de droits

`gf_core` exporte `Peut(src, action, cible)`, seul point de décision du dépôt.
La table rôle → actions est dans `gf_core/droits.lua`, un module pur testé par
un tableau complet rôle × action écrit à la main. Une action absente de la table
est refusée. Le rôle est **relu à chaque appel** : un retrait prend effet
immédiatement. Base indisponible : aucun rôle en base, le fondateur reste admis.

Une action qui vise un joueur (`Droits.CIBLES`) n'est permise que sur un rôle
**strictement inférieur**, et jamais sur soi-même. Le fondateur ne peut donc ni
être expulsé, ni banni, ni recevoir de rôle depuis le jeu.

### Bannissements

- Table `gf_bans` : raison nettoyée (80 caractères), auteur et rôle de l'auteur,
  début, fin ou définitif (`expire_ts` nul), levée par qui et quand. Les
  identifiants sont des colonnes indexées : `license`, `license2`, `fivem`,
  `discord`, `steam`. **L'adresse IP n'est jamais retenue.**
- Le filtre de bannissement attend jusqu’à `Config.BanDelaiConnexionMs`
  (4 s) dans `playerConnecting`. Un échec de lecture ou un dépassement
  du délai reporte ce filtre. La [validation du compte Cfx](0033-compte-cfx.md)
  reste obligatoire, y compris pour le fondateur.
- Une fois la visite confirmée, le serveur réessaie toutes les
  `Config.BanReverificationMs` (20 s). Un joueur banni encore présent
  est alors expulsé, sauf exemption du fondateur.
- Ban d'un joueur connecté : expulsion immédiate. Ban d'un joueur absent :
  par son nom exact dans `gf_stats_players` ; refusé si le nom est ambigu.
- Lever un ban : un modérateur ne lève que les bans posés par un modérateur ;
  l'admin et le fondateur lèvent tout.

### Journal

- `gf_admin_log` (migration 0005) reste la table. Chaque action **réussie** y
  est écrite : dons, `trefles` (y compris la commande), `coins`, `ban`, `unban`,
  `role`, `mp` (avec le texte), `photo` (prise manuelle), et les actions de partie.
- Pendant une panne de base, les lignes attendent en mémoire (200 lignes au
  plus) et partent au retour de la base.
- Lecture paginée, sans identifiant, pour les helpers et plus.
- Effacement réservé au fondateur. L'effacement écrit lui-même une ligne
  `journal_efface` avec le nombre de lignes effacées.

## Conséquences

- `IsAdmin` disparaît de `gf_core` : tous ses appelants passent par `Peut` avec
  le droit précis. Le contrat et `docs/contrats.md` sont à jour.
- `gf_core` reçoit une dépendance à `oxmysql` et une dépendance optionnelle à
  `gf_db`. Les migrations `0014_gf_roles_bans.sql` créent `gf_admin_roles` et
  `gf_bans`.
- Un admin qui n'est pas fondateur perd la console et `mysql`. Les admins
  existants doivent recevoir leur rôle depuis le fondateur.
- Le contournement Discord (`gf_discord`) reste réservé au fondateur (ACE),
  comme avant. Un changement de ce point serait une décision séparée.

## Alternatives écartées

- **Un ACE par rôle** (`group.moderateur`…) : le rôle deviendrait un fichier de
  configuration de l'hôte, et un retrait demanderait un redémarrage.
- **Cache des rôles en mémoire** : un rôle retiré en base resterait actif tant
  que le cache n'est pas rafraîchi. La relecture à chaque appel coûte une
  requête indexée, rare pour une action d'administration.
- **Ban par adresse IP** : une IP partagée (foyer, opérateur mobile) bannirait
  des joueurs honnêtes.

## Risques et points à vérifier

- **Fondateur hors ligne** : sa détection repose sur le natif
  `IsPrincipalAceAllowed('identifier.<identifiant>', 'sol.admin')`, qui n'a pas
  été vérifié sur un serveur réel. Un test T4 doit le confirmer avant de
  compter sur le refus de banir un fondateur absent. L'ACE accordée pendant
  `playerConnecting` n'est pas vérifiée non plus ; le contrôle par identifiant
  ne dépend pas de cet ordre, mais il reste à confirmer en jeu.
- **Compatibilité avec `gf_discord`** : les deux ressources posent leurs
  `deferrals` dans des handlers distincts. Leur ordre et leur comportement
  quand les deux conclusions arrivent est à vérifier sur un serveur réel.
- **Migration `0014`** : elle suit `0013_gf_characters` (ADR 0017), le planificateur
  de `gf_db` exige une numérotation sans trou.

## Mise à jour après revue (SEC-15)

- **Cache des rôles** (`gf_core/roles.lua`) : un rôle en base est gardé 5 secondes
  (`Config.RoleCacheMs`) par licence. Une seule lecture SQL est en vol par licence ;
  les appels simultanés attendent sa réponse. `definirRole` invalide l'entrée
  après l'écriture ; une lecture partie avant l'invalidation n'écrit pas l'ancien
  rôle dans le cache. Une lecture en erreur n'est jamais gardée. Le départ d'un
  joueur purge son entrée. Un retrait fait directement en base prend effet à
  l'expiration du cache (5 s au plus).
- **Cible** : `Droits.peutCibler` remplace la règle simple. Pour `setmode`,
  `setteam`, `soin`, `resetchar` et `freeze`, le fondateur ou le modérateur peut
  se viser lui-même. `kick`, `ban`, `spectate`, `screen`, `bring` gardent le rang
  strictement inférieur et refusent le soi-même. `mp` et `goto` n'ont pas de
  condition de rang, mais refusent le soi-même.
- Le filtre attend un tick après `defer()`. L’attente suit le compte
  vérifié à `playerJoining` puis le jeton de la visite. Lors d’un départ,
  le registre vérifie que le signal concerne bien cette visite. Après
  `Config.BanAttenteTempMaxMs` (15 minutes), il abandonne les demandes
  sans jonction ou dont le joueur n’est plus présent.
- **Panneau** : fiche joueur, onglets SANCTIONS et JOURNAL, huit événements
  `gf_admin:panel*` (voir [les événements serveur](../evenements-serveur.md)).
  Chaque événement contrôle type, plage, taille et débit, puis demande son droit
  à gf_core. Aucun identifiant ne part vers l'interface.
- **Textes** : troncature par caractères UTF-8 (les colonnes VARCHAR comptent des
  caractères). Un seul identifiant par type dans un ban (une colonne ne se remplit
  qu'une fois).
- **Lecture groupée** : l'export `Roles(ids)` de gf_core rend { [id] = rôle } pour
  toute une liste, avec au plus une requête SQL (la table gf_admin_roles ne
  contient que l'équipe), une seule lecture en vol, le cache par licence et la
  même invalidation. L'ouverture du panneau ne l'appelle qu'une fois. Les
  identifiants de session sont des entiers de 1 à 65535 (FXServer ne les réutilise
  pas) ; au plus 1024 entrées valides sont traitées par appel.
- **Ban hors ligne** : un joueur connecté sous le nom demandé est expulsé, et son
  ban garde tous ses identifiants. La hiérarchie reste vérifiée avant l'écriture.
  Le rang de la cible est le plus haut entre l'identifiant trouvé dans
  `gf_stats_players` et le joueur connecté (son identifiant enregistré peut ne pas
  être sa licence).
- **Fondateur protégé** (`gf_core/roles.lua`, `gf_core/bans.lua`) : est fondateur
  le joueur dont l'ACE `Config.AdminAce` est accordée (`IsPlayerAceAllowed`), ou
  dont un de ses identifiants complets (`license:`, `discord:`, `steam:`...) porte
  cette ACE (`IsPrincipalAceAllowed('identifier.<identifiant>')`). Une seule
  définition sert aux droits, à la hiérarchie, aux rôles et aux bans. Une erreur
  de natif compte comme « pas fondateur ».
  - Un fondateur ne reçoit jamais de rôle, et on ne le bannit ni par id ni par nom
    tant qu'il est connecté.
  - À la connexion et à la revérification, un fondateur n'est jamais refusé ni
    expulsé pour un ban : il entre, et la console écrit « ban n°X ignoré :
    fondateur », sans aucun identifiant. Un joueur ordinaire banni reste refusé.
  - Limite : hors ligne, seul l'identifiant enregistré dans `gf_stats_players` est
    connu. Un ban par nom posé sur un fondateur absent est donc accepté ; il ne
    l'empêche pas d'entrer à sa connexion.
