# Discord : bot et accès au serveur

Deux pièces, un seul jeton de bot :

| Pièce | Où | Rôle |
|---|---|---|
| Bot Discord | `discord-bot/` (Node.js, discord.js 14), service Compose `discord-bot` | message de bienvenue, tickets avec transcript, giveaways |
| `gf_discord` | ressource FiveM | refuse la connexion à qui n'est pas membre du serveur Discord |
| `gf_lobby` | ressource FiveM (`cfx_serveur.lua`) | photo Discord du joueur affichée en premier dans le lobby |

Décision : [ADR 0008](adr/0008-bot-discord.md).

## 1. Créer le bot (une seule fois)

1. <https://discord.com/developers/applications> > **New Application**, nom
   « SOL PVP ».
2. Onglet **Bot** : **Reset Token**, copier le jeton (c'est un secret : jamais
   dans Git, jamais dans un message).
3. Toujours dans **Bot**, section *Privileged Gateway Intents*, activer :
   - **Server Members Intent** (arrivées : message de bienvenue) ;
   - **Message Content Intent** (texte des messages dans les transcripts).
4. Onglet **OAuth2 > URL Generator** : scopes `bot` et `applications.commands`,
   permissions *Manage Channels*, *Manage Roles*, *View Channels*,
   *Send Messages*, *Embed Links*, *Attach Files*, *Read Message History*,
   *Manage Messages*. Ouvrir l'URL et inviter le bot sur le serveur.
5. Sur Discord, **rôle du bot au-dessus** du rôle d'arrivée (sinon il ne peut
   pas le donner).

## 2. Configuration

Activer le *mode développeur* de Discord (Paramètres > Avancés), puis clic
droit > **Copier l'identifiant** sur chaque élément.

| Variable (`.env`) | Obligatoire | Contenu |
|---|---|---|
| `DISCORD_BOT_TOKEN` | oui | jeton du bot (production : fichier `secrets/discord_bot_token`) |
| `DISCORD_GUILD_ID` | oui | identifiant du serveur Discord |
| `DISCORD_WELCOME_CHANNEL_ID` | bot | salon des messages de bienvenue |
| `DISCORD_TICKET_CATEGORY_ID` | bot | catégorie où les salons de tickets sont créés |
| `DISCORD_TICKET_LOG_CHANNEL_ID` | bot | salon staff qui reçoit chaque transcript |
| `DISCORD_STAFF_ROLE_ID` | bot | rôle qui voit et gère les tickets |
| `DISCORD_WELCOME_ROLE_ID` | non | rôle donné à chaque arrivée |
| `DISCORD_RULES_CHANNEL_ID` | non | salon du règlement cité par la bienvenue |
| `DISCORD_MEMBER_ROLE_ID` | non | rôle donné par la coche ✅ du règlement (jamais à l'arrivée) |
| `DISCORD_INVITE` | non | `https://discord.gg/…`, montré au joueur refusé en jeu |
| `FIVEM_CONNECT_URL` | non | `cfx.re/join/…`, bouton « Rejoindre le serveur » de la bienvenue |
| `DISCORD_COLOR` | non | couleur des messages, `#3DFF57` (vert trèfle) par défaut |
| `DISCORD_REQUIRED` | non | `false` coupe le contrôle d'accès en jeu (défaut `true`) |
| `COMPOSE_PROFILES` | — | `discord` pour démarrer le conteneur du bot avec le reste |

Il manque une valeur obligatoire : le bot s'arrête au démarrage et liste ce
qui manque dans ses journaux.

## 3. Démarrage

```powershell
docker compose -f docker-compose.yml -f docker-compose.dev.yml --profile discord up -d --build discord-bot
```

```powershell
docker compose -f docker-compose.yml -f docker-compose.dev.yml logs -f discord-bot
```

Le journal doit indiquer « connecté en tant que … » puis « 8 commandes
enregistrées sur … ». Une seule instance du bot utilise le volume
`discordbot` (`sol-prod-discordbot` en production).

### État et récupération

`/app/data/etat.json` contient le compteur de tickets, la référence du
règlement et les concours, y compris les résultats en attente de publication.
Lorsqu'il remplace un état existant, le bot vérifie son contenu et conserve
la version valide précédente dans `etat.json.bak`. La première écriture sur un
volume vide crée uniquement `etat.json`. Le bot écrit chaque fichier dans le
même dossier puis le renomme après synchronisation. Une modification externe
détectée depuis la lecture bloque la sauvegarde suivante.

Au premier démarrage, l'absence de tout fichier `etat.json` et de ses copies
permet de partir de zéro. Un fichier illisible ou incompatible, ou une copie
présente sans original, provoque l'arrêt du bot avant la connexion à Discord.

En cas d'incident, arrêter le bot, mettre les fichiers du volume à l'abri et
vérifier les droits ainsi que la place disponible. Examiner le dernier état
valide et la sauvegarde du volume. Restaurer une copie vérifiée sous le nom
`etat.json` avec les droits de l'utilisateur du bot (UID 1000), puis relancer.
Avant de restaurer un état antérieur à un tirage, vérifier les annonces déjà
publiées pour éviter de tirer à nouveau un concours oublié par cette copie.

Production : créer `secrets/discord_bot_token` (même vide) **avant** le
`up`, sinon Compose refuse de démarrer (voir
[`docker/secrets.exemple/README.md`](../docker/secrets.exemple/README.md)).
La préproduction (`docker-compose.staging.yml`) ne reçoit pas le jeton : le
contrôle d'accès et la photo Discord y restent coupés, volontairement.
En développement, le conteneur du bot se construit depuis `discord-bot/`. La
CI publie son image (`ghcr.io/quentingimenez/sol-discord-bot`, job
`bot` de `docker.yml`) : la production la tire sans rien construire
(`DISCORD_BOT_IMAGE_REF` pour épingler un digest).

**Serveur Unraid** : le gérant ajoute le bot lui-même avec le gabarit
`deploy/unraid/SOL-DiscordBot.xml`, sans le dépôt. Pas à pas, volet jeu
compris : [runbook Unraid, section « Bot Discord »](runbooks/deploiement-unraid.md#bot-discord).

## 4. Fonctions du bot

### Bienvenue

À chaque arrivée : embed dans le salon de bienvenue (mention, photo du membre,
lien vers le règlement, rappel « garde Discord ouvert pour jouer », compteur de
membres) et bouton **Rejoindre le serveur** si `FIVEM_CONNECT_URL` est rempli.
Seule une arrivée donne le rôle configuré. `/bienvenue-test` publie un aperçu
pour soi-même et laisse les rôles inchangés.

### Tickets

- `/tickets-panneau` (permission *Gérer le serveur*) publie le panneau dans le
  salon courant : un embed et un menu déroulant à quatre catégories (Support,
  Signalement joueur, Remboursement, Candidature staff). Catégories et textes :
  `discord-bot/src/lib/tickets.js`.
- Choisir une catégorie crée `ticket-0042-pseudo` dans la catégorie Discord des
  tickets : seuls le joueur, le rôle staff et le bot le voient. Un seul ticket
  ouvert par joueur et par catégorie.
- Boutons du ticket : **Prendre en charge** (staff) et **Fermer** (auteur ou
  staff, avec confirmation).
- `/ticket ajouter @membre`, `/ticket retirer @membre`, `/ticket fermer`.
- Le bot traite une seule action à la fois par ticket. Si la prise en charge,
  une commande ou la fermeture est en cours, le second intervenant reçoit
  une réponse visible de lui seul qui l’invite à réessayer. Les autres salons restent disponibles.
- À la fermeture, le bot lit tout l'historique (5 000 messages au plus) et
  prépare une page HTML (`transcript-ticket-0042-pseudo.html`, texte échappé,
  liens vers les pièces jointes). Il tente l'envoi en message privé à l'auteur
  et dans le salon de logs du staff. Réserver ce salon aux membres du staff.
  Le bot refuse un ticket, un fil de ticket et les salons visibles par
  `@everyone`. Pour un fil, il contrôle aussi le salon parent. Vérifier
  séparément les droits des autres rôles. Il faut au moins une livraison
  confirmée avec le nom et la taille du fichier.
- Cinq secondes après la livraison, le bot bloque temporairement l'écriture et
  relit l'historique. Il supprime le salon si les messages sont inchangés et
  s'il retrouve chez au moins un destinataire le message et la pièce jointe
  d'origine en vérifiant leurs identifiants auprès de Discord.
  Si la vérification ou la suppression échoue, il tente de rétablir les droits
  d'écriture. Le staff garde l'accès en lecture.
- Si le salon reste ouvert, vérifier le journal du bot, les permissions et la
  limite de taille des fichiers avant de réessayer avec **Fermer**. Au-delà de
  5 000 messages, conserver le salon et archiver l'historique intégral à part.
  Après une interruption pendant le verrouillage, vérifier le droit d'écriture
  des participants avant de reprendre une discussion.

### Modération

- `/tempmute membre:<@…> duree:<10m|2h|1j> [raison]` : exclusion temporaire
  Discord (28 jours au plus), réservée à la permission *Exclure temporairement
  des membres* ; `/unmute membre:<@…>` l'annule.
- `/clear nombre:<1-100>`, réservé aux **administrateurs**, supprime les
  derniers messages du salon en ignorant ceux de plus de 14 jours. La réponse
  indique le nombre effectivement supprimé.
- Chaque action est journalisée dans le salon de logs.
- Le rôle du bot doit être **au-dessus** des rôles des membres à mute
  (Paramètres du serveur > Rôles, glisser « SOLPVP Bot »).

### Règlement

`/reglement-publier` (administrateurs) poste dans le salon courant un résumé
des Conditions d'utilisation et des Règles de la communauté de Discord, avec
les liens officiels, et ajoute la réaction ✅. Cocher donne le rôle **Membre**
(`DISCORD_MEMBER_ROLE_ID`), décocher le retire. Le rôle n'est jamais donné à
l'arrivée. L'identifiant du message est gardé dans l'état du bot : republier
le règlement remplace l'ancien message valide.

### Giveaways

- `/giveaway lancer prix:<texte> duree:<30m|2h|1j|1h30m> [gagnants:1-20] [salon]`
- Le bouton **Participer** inscrit au premier clic et retire au second. Dès
  l'échéance, les deux actions sont refusées, même si le compteur reste visible.
- Le bot vérifie les échéances au démarrage puis toutes les 10 s.
  `/giveaway terminer message:<id>` permet d'anticiper la fin. La commande et le
  minuteur partagent le même tirage, enregistré avant toute annonce.
- L'annonce et la mise à jour du message initial sont suivies séparément.
  En cas d'échec, consulter les journaux et rétablir les droits de lecture de
  l'historique, d'envoi et d'édition du bot. Il reprend les opérations en
  attente, y compris après un redémarrage. Si Discord a pu recevoir le message
  avant la coupure, le bot recherche sa propre référence de tirage dans le
  salon avant de réessayer.
- `/giveaway reroll message:<id> [gagnants]` tire d'autres gagnants parmi les
  participants restants une fois la publication précédente terminée. Si la
  liste dépasse la place disponible, le message initial affiche les gagnants
  les plus récents et le nombre des autres. Chaque annonce conserve les noms
  du tirage concerné et le bot garde la liste complète sur disque. Les
  résultats en attente sont conservés au-delà de la purge habituelle de 30 jours.

## 5. Accès au serveur FiveM (`gf_discord`)

À la connexion, `gf_discord` lit l'identifiant `discord:` du joueur (FiveM le
fournit quand l'application Discord tourne sur le PC) et interroge
`GET /guilds/{serveur}/members/{id}` avec le jeton du bot.

| Cas | Résultat |
|---|---|
| Discord non lié à FiveM | refus : « ouvre Discord, puis relance FiveM », lien d'invitation |
| membre (HTTP 200) | accepté, profil vérifié mémorisé 5 min |
| membre inconnu (HTTP 404, code Discord 10007) | refus avec le lien d'invitation |
| Discord en panne, jeton refusé, pas de réponse en 8 s | **accepté**, ligne au journal |
| admin (`sol.admin`) | toujours accepté |
| jeton ou serveur non configuré, ou `DISCORD_REQUIRED=false` | contrôle coupé (dev, CI) |

Le refus en cas de panne serait plus strict, mais fermerait le serveur à tout
le monde à chaque incident Discord : le choix est dans l'ADR 0008.
Le serveur lit le compte Discord et le droit admin avant la première attente.
Les étapes `defer`, `update` et `done` ont chacune leur tick. Seule la première
réponse entre Discord et le délai de 8 s clôt la vérification.

L'accès et le profil fourni au lobby par `ProfilMembre` expirent ensemble
300 secondes après la réponse réelle du serveur Discord configuré. Une
reconnexion ne prolonge pas ce délai. Le serveur vérifie la date à chaque lecture.
Tant que le cache contient des profils, il retire aussi les entrées expirées
toutes les cinq minutes. Au plafond de 4 096 comptes, le contrôle reste actif
et les nouvelles réponses ne sont pas mémorisées.

Les tests hors ligne utilisent `npm --prefix discord-bot test`
(ou `node --test tests/js/discord*.test.js` sous Linux),
`lua5.4 tests/lua/discord_acces_test.lua` et
`lua5.4 tests/lua/discord_connexion_test.lua`.

## 6. Photo Discord dans le lobby

Avec un jeton configuré, la photo du joueur vient d'abord de Discord, puis du
forum Cfx.re, puis de Steam : [`lobby.md`](lobby.md) § Profil Cfx.re.
