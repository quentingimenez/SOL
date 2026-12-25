# Événements serveur (client → serveur)

Ce document décrit la surface réseau de SOL : les événements qu'un
client peut envoyer au serveur, ce que le serveur vérifie avant de les traiter,
et les rate-limits associés. Il est vérifié par
[`tests/test_evenements.py`](../tests/test_evenements.py) : tout
`TriggerServerEvent` d'un script client doit avoir un `RegisterNetEvent` côté
serveur, et tout événement serveur doit figurer dans le tableau ci-dessous.

FiveM fournit l'adresse de transport `source`. Le serveur retrouve le compte
et le jeton de visite selon l'[ADR 0033](adr/0033-compte-cfx.md).
Un UID public désigne un dossier. Les autorisations sont contrôlées
indépendamment de cet UID. Tout le reste (identifiants d'entité, positions, tueur, arme, map…) est à
considérer comme non fiable. Les événements `baseevents:*` viennent de la
ressource cfx-default `baseevents` : n'importe quel client peut les déclencher,
même s'ils sont normalement émis par son script.

## Tableau des événements

| Événement | Émetteur | Validation | Rate-limit | Admin requis | Notes |
|---|---|---|---|---|---|
| `gf_audit:obstacle` | `gf_core/obstacle_client.lua` à la mort | visite de la victime confirmée, objet réseau du personnage relié à son propriétaire, deux UID distincts en mode audité, tireur concordant avec `gf:playerKilled` à 2 s près, hors départ | 1 rapport / 2 s par victime, 1 alerte / min par tireur | non | Indice client non vérifié, aucune sanction. |
| `gf_core:ready` | `gf_core/client.lua` (fin de chargement, puis une fois 10 s plus tard si aucune apparition n'a été traitée) | adresse fournie par FiveM ; dans un mode : personnage jamais vu par le serveur à moins de `Config.SpawnConfirmDistance` (100 m) d'un point d'apparition ordonné, et aucun rejeu déjà accordé à cette connexion (`gf_core/apparition.lua`) | `Config.ReadyRateLimit` : 1 / 5 s | non | Sans mode ou au lobby : envoie le lobby. Dans un mode : rejoue l'apparition ratée avec la protection, le gel et les armes **actuels**, jamais ceux d'une ancienne phase ; sinon refus journalisé, sans soin, téléportation ni grâce `gf_audit`. |
| `gf_killcam:clipPart` | `gf_killcam/capture.lua` en réponse à `gf_killcam:clipRequest` | `source` est le tueur du ticket ouvert. `index` et `total` sont entiers, 1 ≤ `index` ≤ `total` ≤ `MaxParts` (36). `total` reste constant. `data` contient de 1 à `PartBytes` octets (128 Kio). Le premier morceau commence par `1A 45 DF A3`. Total ≤ `MaxClipBytes` (4,5 Mio). | Un ticket par mort, doublons valides ignorés, abandon sur refus du morceau | non | Envoi latent au débit fourni par le serveur (682 333 o/s pour 600 fragments/s). Relais immédiat au destinataire qui attend encore ce ticket. Voir [le calcul](killcam.md#débit-denvoi). |
| `gf_killcam:clipFailed` | `gf_killcam/capture.lua` (pas de clip : page en erreur, segment absent ou trop lourd) | `source` = tueur du ticket ; ticket encore ouvert | aucun : un ticket par mort | non | Abandonne le ticket : la victime n'a pas de killcam et réapparaît normalement (`gf_killcam:videoAbort`). |
| `gf_killcam:viewing` | `gf_killcam/capture.lua` (victime, pendant la lecture de son clip : `true` au début puis toutes les secondes, `false` à la fermeture) | `source` = victime dont le clip complet est gardé pour le visionnage ; `id` = identifiant de ce clip, texte `^[%w%-]+$` de 48 caractères au plus ; `ouvert` booléen ; sinon ignoré | `true` : un message par 400 ms et par joueur, les autres ignorés sans repousser l'échéance ; `false` : non limité | non | Repousse la fin de l'attente de réapparition de 2,5 s, sans dépasser 30 s de visionnage depuis le premier message ; `false` la lève aussitôt. Aucun identifiant de compte. |
| `gf_killcam:heure` | `gf_killcam/enregistrement.lua` (début de capture, puis toutes les `Config.Video.ClockMs`) | `source` joueur connecté, référence entière de 1 à 2 147 483 647, aucune réponse si `Config.Video.Enabled` n'est pas `true` | 1 réponse / 5 s par joueur | non | Renvoie l'heure du serveur en millisecondes (UTC), l'UID public et la référence au seul demandeur dont la visite Cfx est active. La vidéo attend cet UID pour l'afficher. |
| `gf_killcam:adminList` | `gf_killcam` côté client (commande `killcams`, bouton KILLCAMS de `gf_admin`) | `exports.gf_core:Peut(src, 'killcams')` sous `pcall` ; seule la demande courante de la même connexion reçoit une réponse si elle a ce droit | 1 demande / s par joueur | oui | Répond au seul demandeur par `gf_killcam:adminList` : liste des clips gardés (10 minutes, 100 au plus), du plus récent au plus ancien, sans identifiant de compte. |
| `gf_killcam:adminWatch` | `gf_killcam/capture.lua` après sélection NUI | `source` connecté, `id` de 1 à 48 caractères `^[%w%-]+$` présent dans les archives, numéro entier de 1 à 2 147 483 647. Droit `killcams` vérifié avant chaque morceau. | Un envoi à la fois par admin, espacement conservé entre deux demandes | oui | `gf_killcam:videoPart` porte le numéro de demande sur chaque morceau et `meta.admin = true` sur le premier. |
| `gf_killcam:adminCancel` | `gf_killcam/capture.lua` à la fermeture de la liste, au changement de clip ou après 20 s | Uniquement le transfert de `source` dont le numéro correspond à la demande en cours. | Seule la première annulation du transfert a un effet | non | Interrompt les prochains morceaux sans remettre à zéro le délai d’envoi. Ne donne aucun accès à la vidéo. |
| `gf_killcam:preference` | `gf_killcam/enregistrement.lua` (au chargement si la killcam est coupée, puis à chaque changement de `gf_ui:prefsChanged`) | `source` joueur connecté ; `active` booléen, sinon ignoré | aucune : un drapeau par joueur | non | Note que le joueur a coupé (`false`) ou remis (`true`) sa killcam. Une victime qui l'a coupée n'attend pas le clip et ne reçoit ni annonce ni relais ; le clip reste demandé au tueur et gardé pour les admins. Drapeau effacé à la déconnexion. |
| `gf_core:vehicle` | `gf_core/client.lua` (`giveVehicle`) | netId entier > 0, entité existante, type 2 (véhicule), propriétaire réseau = `src`, distance ≤ `Config.VehicleBindDistance` (50 m par défaut) | `Config.VehicleRateLimit` : 5 / 10 s | non | Le client crée le véhicule puis envoie son netId. L'ancien véhicule du joueur est supprimé si le netId change. Refus journalisé au plus 1 fois/min/joueur. |
| `gf_core:vehicleGone` | `gf_core/client.lua` (suppression du véhicule de mode) | `source` joueur ; efface uniquement l'entrée du joueur | `Config.VehicleGoneRateLimit` : 5 / 10 s | non | Ne supprime pas l'entité : le client s'en charge. Empêche un client de nettoyer l'entrée d'un autre joueur. |
| `gf:loadoutChosen` | `gf_ui/client.lua` (menu de choix des armes de l'Attaque de zone) | `source` dans une équipe d'Attaque et phase `select` ; `core:ResolveSelection` ne garde que des identifiants texte distincts d'armes possédées, au plus `Config.SelectionCount`, et complète avec `Config.DefaultSelection` | aucun (ignoré hors phase de choix) | non | Remplace le choix précédent du joueur ; les armes sont données au placement. |
| `gf_attack:radio` | `gf_attack/radio_client.lua` (Alt gauche) | booléen, visite Cfx active, équipe et instance d’Attaque attribuées par le serveur | une ouverture par 150 ms, arrêt toujours admis, rappel toutes les 2 s et expiration après 5 s | non | `gf_attack:radioState` envoie les membres et les émetteurs à la seule équipe concernée. Les adresses ne servent qu’au routage Mumble. Un changement d’équipe ou de visite coupe la transmission. À l’arrêt du registre, tous les micros se coupent par un message vide de données personnelles. Le mode confirme chaque réinscription avant de rétablir son canal. |
| `gf_attack:useItem` | `gf_attack/client.lua` (touches 3 et 4 : bandage, kevlar) | `item` est une clé de `Config.Items` ; `source` dans une équipe d'Attaque, en vie, phase `place` ou `live` ; il lui reste au moins un exemplaire (compté par le serveur) | une utilisation à la fois : refusé tant que la précédente dure (`Config.Items[item].duration`) | non | Décrémente l'objet puis renvoie `gf_attack:applyItem` : le client joue l'animation et applique +50 PV ou +50 kevlar. Les quantités sont remises à `Config.StartBandages` / `Config.StartKevlars` à chaque manche ; un kill ennemi rapporte `Config.KevlarPerKill` kevlar (max `Config.MaxKevlars`). |
| `gf_redzone:scoreboard` | `gf_redzone/client.lua` (touche du classement, `gf_ui:scoreboardOpen`) | `ouvert` booléen ; `source` dans la partie de Redzone, sinon ignoré | `Config.ScoreboardRateLimit` : 10 ouvertures / 5 s par joueur ; fermer n'est jamais refusé ; en cours de partie, tableau complet au plus toutes les `Config.Scoreboard.fullMs` (2 s) ; à l'ouverture, tout de suite | non | Ouvert : le joueur reçoit toutes les lignes (`gf_ui:scoreboard`). Fermé : les 10 premiers et sa ligne, au plus toutes les `Config.Scoreboard.lightMs` (3 s). Les deux formats incluent `total` (effectif complet) et `myRank` (rang du destinataire à partir de 1). Le podium utilise les trois premières lignes. Page précédente et Page suivante font défiler les autres lignes en maintenant la touche du classement. Rien ne part si le joueur a déjà le tableau à jour. Refus journalisé au plus 1 fois/min/joueur. |
| `gf_maps:save` | `gf_maps/client.lua` (éditeur de maps) | `core:Peut(src, 'maps.editer')`, `kind` dans `{redzone, attack}`, validation complète de la map, `id` limité à `[%w_]+` | aucun (réservé aux admins) | oui | Écrit `data/maps.json`, puis émet `gf_maps:updated` côté serveur. |
| `gf_maps:setEnabled` | `gf_maps/client.lua` (éditeur de maps) | `core:Peut(src, 'maps.editer')`, `kind` connu, `id` existant | aucun (réservé aux admins) | oui | Coche/décoche une map ; écrit `data/maps.json`. |
| `gf_maps:delete` | `gf_maps/client.lua` (éditeur de maps) | `core:Peut(src, 'maps.editer')`, `kind` connu, `id` existant | aucun (réservé aux admins) | oui | Supprime une map ; écrit `data/maps.json`. |
| `gf_vehicles:saveCustom` | `gf_vehicles/client.lua` (menu de custom, sans commande d'ouverture depuis le retrait de `/customveh`) | `core:Peut(src, 'vehicule.custom')` ; `model` est un modèle de `Config.Vehicles` ; `sanitize` ne garde que les propriétés connues, entiers bornés (peinture, couleurs GTA 0–160, types de jantes, vitres, xénon, style de plaque), couleurs RGB 0–255, mods limités aux types de `Config.ModSlots` + jantes (23), plaque `[A-Z0-9 ]` tronquée à `Config.PlateMaxLength` | aucun (réservé aux admins) | oui | Le véhicule devient le véhicule de base avec cette custom : écrit `custom/custom.json`, publie `GlobalState.gf_vehicle_base` et `GlobalState.gf_vehicle_customs` ; `gf_core` les applique aux véhicules de mode suivants. |
| `gf_thumbs:save` | `gf_thumbs/client.lua` (studio photo `/thumbs`) | `core:Peut(src, 'photos')` et même visite au retour, famille connue (`Config.Kinds`) ; id `[%w_]+` (1–64) ; data URL `data:image/png;base64,` décodée, signature PNG vérifiée, au plus `Config.MaxImageBytes` | aucun (réservé aux admins) | oui | Écrit `thumbs/<famille>/<id>.png` (volume `thumbs` en production), puis émet `gf_thumbs:updated` à tous (les clients vident leur cache). Envoyé en événement latent. |
| `gf_thumbs:request` | `gf_thumbs/client.lua` (export `Get`, ex. casier et don de voiture F10) | visite confirmée, `reqId` nombre, famille connue ; `ids` table, 100 au plus, chacun `[%w_]+` ; lecture seule ; une photo absente est simplement omise | 1 / 250 ms par joueur | non | Répond par `gf_thumbs:data` (événement latent) avec les data URL des photos existantes. Seulement pour les photos absentes au démarrage de la ressource ou refaites depuis : les autres sont des fichiers de `gf_thumbs` (`files { 'thumbs/**/*.png' }`), lus depuis le cache du jeu. |
| `gf_thumbs:lobbyReady` | `gf_thumbs/client.lua` (chaque arrivée au lobby, après `Config.AutoCaptureDelay`) | capture active et droit `core:Peut(src, 'photos')` confirmé pour cette visite | 1 / 3 s par joueur | non | Sans effet pour un non-admin. Répond `gf_thumbs:autoCapture` à un admin : son jeu photographie les modèles des familles `auto` qui n'ont pas encore de photo, puis les envoie par `gf_thumbs:save`. |
| `gf_thumbs:broken` | `gf_thumbs/client.lua` (au démarrage, si le marqueur de photo est resté posé après un plantage) | visite confirmée, `ref` texte `famille/id` (`[%w_]+/[%w_]+`, 80 caractères max) | 1 par joueur et par session | non | Alerte console seulement : le client a déjà mis ce modèle de côté (plus de photo automatique). |
| `gf_core:vehicleCrashed` | `gf_core/client.lua` (au démarrage, si le marqueur de chargement de véhicule est resté posé) | `model` texte `[%w_]+`, 64 caractères max | 1 par joueur et par session | non | Alerte console seulement : le client n'utilise plus ce modèle comme véhicule de base et reprend celui du mode. |
| `gf_lobby:createCharacter` | `gf_lobby` NUI (création de personnage) | visite confirmée dans le lobby, aucun personnage existant, payload normalisé (nom 3–20 caractères, genre, seed entier, carnation historique bornée), cadence 2 s | 1 / 2 s | non | Enregistre le personnage sous le compte Cfx de la visite. |
| `gf_lobby:updateAppearance` | `gf_lobby` NUI (onglet Personnage) | visite confirmée dans le lobby avec personnage ; apparence normalisée par `GFLobbyAppearanceSchema` (bornes, 24 tatouages, 4 par zone) ; carnation historique bornée ; ne touche qu'à `appearance`, `skin` et `gender` (`male` ou `female`, sinon inchangé) | 1 / 1 s | non | Nom et seed restent figés ; le genre peut changer (ADR 0007). Persiste et rediffuse l'état à l'escouade. |
| `gf_lobby:requestState` | `gf_lobby` NUI (ouverture/rafraîchissement) | visite confirmée ; lecture seule ; ne ferme la NUI que si `gf_core` confirme un autre mode | `Config.RequestCooldownMs` : 500 ms | non | Idempotent : peut rejoindre le lobby si `gf_core` y place déjà le joueur. |
| `gf_lobby:profile` | gf_lobby NUI | UID public de la cible, demandeur et cible dans le lobby, soi ou membre du même groupe, vérifiés aussi à la réponse | 150 ms | non | Statistiques publiques et durée de présence, sans clé Cfx.re. |
| `gf_lobby:requestPlayers` | `gf_lobby` NUI (modale d'invitation) | visite confirmée dans le lobby et une escouade ; lecture seule ; liste filtrée aux joueurs du lobby avec personnage | `Config.RequestCooldownMs` : 500 ms | non | Aucun effet de bord sur les autres joueurs (pas de resync ni de changement de bucket). |
| `gf_lobby:invite` | `gf_lobby` NUI | visite confirmée dans le lobby avec personnage et escouade ; UID public de la cible connectée, dans le lobby, avec personnage, hors escouade ; taille max ; cooldown | `Config.Party.inviteCooldown` : 2 s | non | L'invitation est liée aux visites et à l’escouade et expire après `Config.Party.inviteTimeout` (30 s). |
| `gf_lobby:respondInvite` | `gf_lobby` NUI | invitation existante pour cette visite, non expirée, `partyId` et `inviteId` identiques, `accept` booléen ; cible encore dans le lobby avec personnage ; escouade toujours disponible hors file et hors lancement | aucun | non | Accepter ou refuser ne peut viser que l'invitation reçue par l'émetteur. |
| `gf_lobby:leaveParty` | `gf_lobby` NUI | visite confirmée dans une escouade | aucun | non | Quitte l'escouade et en recrée une solo si le joueur reste dans le lobby. |
| `gf_lobby:kickMember` | `gf_lobby` NUI | visite confirmée du chef de l'escouade ; UID public d’un membre de cette même escouade ; pas soi-même | aucun | non | La cible exclue reçoit une notification ; son bucket est recréé si elle reste dans le lobby. |
| `gf_lobby:selectMode` | `gf_lobby` NUI | visite confirmée du chef d'escouade ; mode existant et disponible ; cooldown | `Config.Party.modeCooldown` : 1 s | non | Diffuse le nouvel état aux membres. |
| `gf_lobby:play` | `gf_lobby` NUI | visite confirmée du chef d'escouade ; mode disponible ; tous les membres dans le lobby avec personnage ; `minPlayers` ; cooldown | `Config.Party.modeCooldown` : 1 s | non | Lance via `gf_core:SetMode` ; en cas d'échec partiel, restaure l'état et prévient le chef. |
| `gf_lobby:acceptMatch` | `gf_lobby` NUI | Visite du participant sélectionné, numéro de confirmation actif et délai valide | Une fois par session | non | Confirme la place avec Espace. |
| `gf_lobby:voteMap` | `gf_lobby` NUI | Visite confirmée et prête pour la partie en cours, numéro valide et carte proposée ou false. En lancement direct, membre inscrit et carte active. | 500 ms par joueur | non | Un second clic retire la voix. Décompte actualisé pendant le vote. |
| `gf_inventory:requestLocker` | Menu Échap, lobby (Inventaire > Armes) | Joueur connecté, inventaire chargé et base disponible | 1 / 300 ms par joueur | non | Renvoie les armes possédées et les emplacements. |
| `gf_inventory:equipVehicle` | onglet VOITURES du casier (`gf_lobby/hub.lua`, callback `hubEquipVehicle`) | texte de 32 caractères max ; modèle déclaré par `gf_vehicles:GetVehicles()` et possédé (garage, ou voiture d'origine = véhicule de base) | 1 action / 300 ms (`withInventory`) | non | Enregistre la voiture dans `gf_player_vehicle_equipped`, publie `Player(src).state.gf_vehicle` (lu par `gf_core` pour la voiture des modes), prévient le joueur et renvoie `gf_inventory:locker`. Refus : voiture non possédée, inconnue ou garage indisponible. |
| `gf_inventory:customVehicle` | bouton CUSTOM de l'onglet VOITURES (`gf_lobby/hub.lua`, callback `hubCustomVehicle`) | texte de 32 caractères max ; voiture possédée (garage ou voiture d'origine) ; joueur au lobby, vérifié après les requêtes SQL, juste avant le changement de monde | 1 action / 300 ms (`withInventory`) ; refus au journal : 1 / min par joueur | non | Place le joueur dans un monde privé (attribué par le serveur, sans population) et envoie `gf_vehicles:openMenu` en mode joueur (la référence de fenêtre `edition`, cette voiture et sa custom enregistrée), affiché sur le toit de la Maze Bank. Hors du lobby : message au joueur, rien ne change. La session est oubliée à `gf:modeLeft`, `gf:modeJoined` et au départ du joueur. |
| `gf_inventory:saveVehicleCustom` | bouton Enregistrer du menu de custom (`gf_vehicles/client.lua`, mode joueur) | Menu ouvert pour ce modèle dans la même visite Cfx, argument final `edition` identique à la référence fournie à l'ouverture, table `props` nettoyée par `gf_vehicles:SanitizeCustom` | une par ouverture du menu | non | Écrit `gf_player_vehicle_customs` ; si c'est la voiture équipée, publie `Player(src).state.gf_vehicle_custom` (appliquée par `gf_core` dans les modes) et prévient le joueur. |
| `gf_inventory:customClosed` | fermeture du menu de custom en mode joueur (`gf_vehicles/client.lua`) | Session CUSTOM ouverte pour cette visite, référence `edition` obligatoire et remise dans le monde seulement au lobby | aucun (sans session, ignoré) | non | Remet le joueur dans le monde de son escouade actuelle (`gf_lobby:RestoreLobbyWorld`). Un joueur parti dans un match n'est pas touché. |
| `gf_inventory:equip` | Menu Échap, lobby (Inventaire > Armes) | Emplacement 1 ou 2, arme du catalogue possédée par le joueur | 1 / 300 ms par joueur | non | Enregistre le choix en base avant de confirmer. |
| `gf_stats:leaderboard` | Lobby (Leaderboard) | Aucune donnée reçue ; le joueur ne reçoit que son propre rang | 1 / 250 ms par joueur | non | Renvoie le top 50 par victoires en attaque de zone (`gf_stats:hub`). |
| `gf_stats:friends` | Lobby (Amis) | Lecture par compte Cfx.re de l'émetteur | 1 / 250 ms par joueur | non | Renvoie les pseudos et la présence avec une révision liée à cette visite. |
| `gf_stats:search` | Lobby (Amis) | Texte limité à 32 caractères, recherche littérale (pas de motif Lua) | 1 / 250 ms par joueur | non | Joueurs connectés dont le pseudo contient le texte, 20 au plus. |
| `gf_stats:addFriend` | Lobby (Amis) | UID public d'un autre joueur connecté, 100 amis au plus | 1 / 250 ms par joueur | non | Le verrou du compte protège la vérification du quota et l'ajout dans `gf_friends` pendant la transaction. |
| `gf_stats:removeFriend` | Lobby (Amis) | Index entier et révision de la dernière liste de la visite. La plage de révisions réservée par le serveur change au redémarrage de `gf_stats`. | 1 / 250 ms par joueur | non | Le serveur vérifie la suppression puis actualise la liste. |
| `gf_stats:economy` | Lobby (solde de trèfles, multiplicateur) | Session active de l'émetteur | 1 / 400 ms par joueur | non | Renvoie le solde de trèfles, le multiplicateur, le temps de jeu calculé côté serveur et les reçus encore à confirmer. |
| `gf_stats:confirmerRecu` | Lobby, après affichage du résultat | Numéro entier positif d’un reçu effectivement envoyé à ce compte et à cette visite | Une confirmation simultanée par reçu envoyé | non | Après l'affichage, le serveur retire ce reçu du compte. En cas de panne, la page peut acquitter de nouveau le même reçu. L'export serveur `gf_stats:EnregistrerRecu` refuse les anciens numéros déjà soldés ou dépassés dans la même famille. Aucun mouvement de solde. |
| `gf_stats:crates` | Lobby (Caisses) | Aucune donnée reçue | 1 / 400 ms par joueur | non | Renvoie les caisses Armes et Voitures de `GFEconomie.CAISSES` : prix, contenu tiré du catalogue (armes hors départ, véhicules `caisse = true`) avec leur rareté, `soon` si la caisse est vide. |
| `gf_stats:openCrate` | Lobby (Caisses) | Caisse non vide du catalogue, 1 ou 5 tirages, solde suffisant | 1 / 400 ms par joueur | non | Le serveur effectue les tirages. Le débit, les objets, les demi-remboursements des doublons, `gf_crate_openings` et le reçu sont validés ensemble. |
| `gf_pass:pass` | Lobby (Pass de combat, `gf_lobby/hub.lua`, callback `hubPass`) | Compte et visite actifs, saison connue | 1 / 400 ms par joueur | non | Renvoie le prix, les pistes, l'XP et les récompenses de la saison. Seule la dernière lecture confirmée répond à l'interface. |
| `gf_pass:claim` | Lobby (Pass de combat, callback `hubClaim`) | Palier entier atteint dans la saison, piste `free` ou `premium` disponible, récompense encore à prendre | 1 / 400 ms par joueur | non | Le serveur valide `gf_pass_grants`, le gain et le reçu en une transaction. Une reprise retrouve le reçu existant. |
| `gf_pass:buyPremium` | Lobby (Pass de combat, callback `hubBuyPremium`) | Piste premium disponible et solde suffisant pour le tarif de la saison | 1 / 400 ms par joueur | non | Le débit de trèfles, l'activation dans `gf_pass_progress` et le reçu sont indivisibles. |
| `gf_stats:boutique` | Lobby (Boutique) | Aucune donnée reçue | 1 / 400 ms par joueur | non | Renvoie le catalogue de `GFEconomie.BOUTIQUE` : solde de coins, packs avec `owned` (armes via `gf_inventory:GetObtained`, véhicules via `gf_inventory:GetOwnedVehicles`), `soon` pour les packs à venir ; les photos `gf_thumbs` sont ajoutées ensuite par `gf_lobby/hub.lua`. |
| `gf_stats:buyPack` | Lobby (Boutique) | Identifiant de 1 à 32 caractères, pack disponible du catalogue, solde suffisant et objet absent | 1 / 400 ms par joueur | non | Le serveur vérifie la propriété, débite les coins, livre l'objet et écrit `gf_shop_purchases` et le reçu dans une transaction. Tout échec avant validation annule ces écritures. |
| `gf_inventory:setAccessories` | Menu Échap | Arme possédée ; composants autorisés pour cette arme ; hors zone de combat en Redzone | 1 / 300 ms par joueur | non | Enregistre les choix par joueur et par arme, puis actualise l'équipement en Redzone. |
| `gf_inventory:adminGive` | Menu admin /armes | Permission admin vérifiée par le serveur, arme du catalogue | 1 / 300 ms par joueur | oui | Enregistre l'attribution personnelle en base. |
| `gf_menu:requestState` | `gf_menu/client.lua` (ouverture du menu pause) | `source` serveur, aucun argument, joueur connecté, rate-limit 500 ms | 1 / 500 ms | non | Envoie `gf_menu:state` au joueur. |
| `gf_menu:quit` | `gf_menu/client.lua` (bouton quitter du menu pause) | `source` serveur, aucun argument, joueur connecté | 1 / 1000 ms si le registre est disponible | non | Déconnecte uniquement l’émetteur (DropPlayer), y compris pendant une panne du registre. |
| `gf_domination:trace` | `gf_domination/survey.lua` | relevé local activé, partie active | 90 ms | non | Enregistre le tracé du périmètre sur le serveur de test. |
| `gf_admin:demandeIdentites` | `gf_admin/raccourcis.lua` | service actif, droit panneau, même instance | une demande par seconde | non | Renvoie au seul agent l’UID public, le pseudo et la photo de chaque personnage de son instance. La réponse porte le numéro de la demande et les références réseau des personnages. Elle expire après deux secondes. L’étiquette disparaît au départ du personnage ou après quatre secondes sans actualisation. |
| `gf_admin:give` | bouton DONNER ARME du panneau `gf_admin` (client) | `source` serveur, `core:Peut(src, 'don.arme')` ; UID public de la cible connectée ; arme présente dans `core:GetWeaponCatalog()` | non (admin seulement) | oui | Appelle `gf_inventory:GiveWeaponToLocker(uid, arme, 'admin', present)`, qui vérifie encore la présence de l’auteur avant de débloquer l'arme et tous les coloris de sa famille ; renvoie `gf_admin:giveResult` (réussite, déjà possédée, joueur absent, arme inconnue, inventaire indisponible) au panneau, prévient la cible et journalise `give`. |
| `gf_admin:giveVehicle` | section DONNER UNE VOITURE du panneau `gf_admin` (onglet OUTILS) | `source` serveur, `core:Peut(src, 'don.voiture')` ; UID public d'un joueur connecté ou `'moi'` (l'admin) ; modèle présent dans `gf_vehicles:GetVehicles()` | non (admin seulement) | oui | Appelle `gf_inventory:GiveVehicleToLocker(uid, modele, 'admin', present)`, qui vérifie encore la présence de l’auteur avant de ranger la voiture au garage ; renvoie `gf_admin:vehicleResult` (réussite, déjà possédée, joueur absent, voiture inconnue, garage indisponible) au panneau, prévient la cible et journalise `give_vehicle`. |
| `gf_admin:trefles` | section TRÈFLES du panneau `gf_admin` (fiche joueur, onglet OUTILS) | `source` serveur, `core:Peut(src, 'don.trefles')` ; UID public d'un joueur connecté ou `'tous'` ; montant entier de 1 à 1 000 000 (revalidé par `GFEconomie.montantOffert`) | 1 don collectif par seconde et par visite | oui | Appelle `gf_stats:OffrirTrefles(cibles, montant, suite)`, qui crédite et prévient chaque joueur ; renvoie `gf_admin:trefleResult` (nombre de joueurs crédités ou refus) au panneau et journalise `trefles`. |
| `gf_admin:service` | `gf_admin/client.lua` et terrasse | booléen, droit panneau, mode actif hors staff pour entrer, service actif ou invité pour sortir | une demande par seconde, sortie libre | non | Depuis le lobby, rejoint la terrasse et libère les invités à la sortie. En partie, conserve le mode et la position. |
| `gf_admin:dossier` | `gf_admin/client.lua` | service actif, consultation dès helper, avertissement dès modérateur avec hiérarchie | recherche 170 ms, fiche 50 ms, historique 150 ms, avertissement 1200 ms | non | Renvoie des profils publics, des sanctions ou le résultat de l’avertissement. |
| `gf_admin:libererInvite` | `gf_admin/client.lua` | service, permission bring, cible invitée et ID permanent vérifié | uniquement sur invité présent | non | Retour à l’accueil. |
| `gf_admin:requestData` | panneau `gf_admin` / son client | Un numéro de demande entier de 1 à 2 147 483 647 et `core:Peut(src, 'panneau')`, joueur connecté, lecture seule | `1 / 500 ms` par joueur à statut de service inchangé | oui | Chaque réponse reprend le numéro de la demande. Fermer F10 invalide les réponses et photos en attente. Propose la prise de service à l’accueil et en partie. En service, renvoie `gf_admin:data` avec la liste des joueurs (UID public, nom, mode, équipe, ping) et le catalogue d'armes, sans clé de compte. F10 reste silencieux pour les joueurs sans rôle staff. |
| `gf_admin:panelBan` | panneau `gf_admin` (fiche joueur, BANNIR) | `source` serveur ; UID public de 1 à 4 294 967 295 ; durée (nombre 1 à 99999, unité m, h ou j, ou perm) ; raison nettoyée ; `core:Bannir` revérifie le droit, le rang et l'auto-ciblage | 1 par seconde et par joueur | oui | expulse le joueur banni ; refus de rang égal ou supérieur ; aucun identifiant dans la réponse |
| `gf_admin:panelBanHors` | panneau `gf_admin` (onglet SANCTIONS, BANNIR UN JOUEUR ABSENT) | `#` suivi de l'UID public ou nom exact (1 à 64 caractères, sans caractère de contrôle, espaces permis), durée, raison ; `core:BannirHorsLigne` revérifie | 1 par seconde et par joueur | oui | Recherche par UID dans l'annuaire ou par nom dans `gf_stats_players`. Refus en cas d’homonymie ou de rang égal ou supérieur. |
| `gf_admin:panelUnban` | panneau `gf_admin` (onglet SANCTIONS, LEVER) | numéro de ban entier 1 à 1000000000 ; `core:Debannir` applique la règle de rôle | 1 par seconde et par joueur | oui | un modérateur ne lève que les bans posés par un modérateur |
| `gf_admin:panelMp` | panneau `gf_admin` (fiche joueur, MESSAGE PRIVÉ) | UID public de 1 à 4 294 967 295 ; texte de 400 octets au plus, nettoyé à 160 caractères ; `GfSanctions.envoyerMp` revérifie le droit, le délai de 3 s et le texte | 1 par seconde et par joueur | oui | le texte est journalisé ; le destinataire le reçoit en notification |
| `gf_admin:panelRole` | panneau `gf_admin` (fiche joueur, RÔLE, fondateur) | UID public de 1 à 4 294 967 295 ; rôle parmi helper, moderateur, admin, aucun ; `core:DefinirRole` revérifie | 1 par seconde et par joueur | oui | fondateur seul ; le fondateur ne reçoit jamais de rôle |
| `gf_admin:panelBans` | panneau `gf_admin` (onglet SANCTIONS, pages) | page entière 1 à 10000 ; `core:ListerBans` revérifie le droit `bans.voir` | 500 ms par joueur | oui | réponse `gf_admin:panelBansData` sans aucun identifiant ; drapeau « peutLever » par ligne |
| `gf_admin:panelJournal` | panneau `gf_admin` (onglet JOURNAL, pages) | page entière 1 à 10000 ; droit `journal.voir` vérifié côté serveur | 500 ms par joueur | oui | réponse `gf_admin:panelJournalData` sans identifiant d'administrateur ni de cible |
| `gf_admin:panelErase` | panneau `gf_admin` (onglet JOURNAL, EFFACER LE JOURNAL, deux clics) | aucun argument ; droit `journal.effacer` vérifié côté serveur | 1 par seconde et par joueur | oui | fondateur seul ; une ligne de trace `journal_efface` reste après l'effacement |
| `gf_admin:spectateEnded` | `gf_admin/client.lua` après réapparition ou absence de personnage | Une seule référence numérique correspondant à la vue active de la visite de l’auteur | 1 arrêt par 500 ms et par visite | non | Le serveur restaure le monde et réactive le contrôle des déplacements. Si la limite est atteinte, un seul rappel revérifie la même vue à l’échéance. |
| `gf_screen:cle` | admin dans la visionneuse | `session` et `revision` de la vue active de `source`, durée non expirée | une par seconde et par vue | oui | Le serveur transmet les deux numéros à la cible déjà autorisée pour demander une nouvelle référence VP8. |
| `gf_screen:frame` | joueur regardé (client `gf_screen`) | `{ session, revision, seq, frames, meta }` et `complement` facultatif, vue et révision actives pour `source`, 1 à 3 images VP8 horodatées, au plus `Config.MaxFrameBytes` octets au total, méta validée | réserves par cible pour les images, les fragments et les accusés | non | Le serveur accuse réception auprès de la cible et relaie le lot accepté au seul admin de cette vue, sans le stocker. |
| `gf_screen:quitter` | admin dans la visionneuse | numéro de `session` de la vue appartenant à `source` | une fermeture par session | oui | Le serveur ferme les deux côtés de la vue. Une demande tardive ne peut pas fermer la suivante. |
| `gf_testbridge:clientPret` | `gf_testbridge/client.lua` (boucle de disponibilité) | Aucun argument. Le serveur confirme la présence du client unique sans publier son numéro de connexion. | aucun | non | La passerelle de développement reste absente des `ensure` de `server.cfg` et s'arrête si `gf_dev_testbridge` diffère de `"true"`. |
| `gf_testbridge:rapport` | `gf_testbridge/client.lua` (après `gf_bridge open`, `close` ou `status`) | Le serveur accepte uniquement le client unique et valide page, action, état, calques, sommet, requête et détail avec `GfTestbridge.ligne`. Le champ `requete` reprend les 32 chiffres hexadécimaux minuscules transmis par `gf_testbridge:demande`. Il reste facultatif en console manuelle. | aucun | non | Le [pilote NUI](debug-test.md#passerelle-de-test-nui-t5-automatique) vérifie que le rapport correspond à sa commande. Aucune donnée de jeu modifiée. |
| `baseevents:onPlayerKilled` | `[cfx-default] baseevents/deathevents.lua` (client) | killerId client ignoré ; tueur dérivé de `lastDamager` (< `Config.KillCreditWindow` = 10 s, même mode), victime réellement morte si `Config.ValidateDeathHealth`, anti-doublon 1,5 s, distance max `Config.MaxKillDistance` | aucun dédié ; anti-doublon 1,5 s et refus journalisé au plus 1/min/joueur | non | Le tueur vient exclusivement de `weaponDamageEvent` côté serveur ; l'arme du client ne sert, à défaut, que si elle est connue du serveur. Sans dégât serveur récent, aucun kill n'est crédité. |
| `baseevents:onPlayerDied` | `[cfx-default] baseevents/deathevents.lua` (client) | mêmes règles que `onPlayerKilled`, sans arme fournie | aucun dédié ; anti-doublon 1,5 s | non | Mort sans tueur identifié : `killer = nil`, sauf dégât serveur récent. |
| `baseevents:onPlayerWasted` | `[cfx-default] baseevents/deathevents.lua` (client) | aucune (événement cfx-default, non traité par gf_core) | aucun | non | Enregistré par `baseevents/server.lua` ; aucun handler gf_core ne l'écoute. Tout client peut l'émettre, sans effet sur le jeu. |
| `baseevents:enteringVehicle` | `[cfx-default] baseevents/vehiclechecker.lua` (client) | aucune (événement cfx-default, non traité par gf_core) | aucun | non | Enregistré par `baseevents/server.lua`. Arguments à traiter comme non fiables si une ressource les écoute un jour. |
| `baseevents:enteringAborted` | `[cfx-default] baseevents/vehiclechecker.lua` (client) | aucune (événement cfx-default, non traité par gf_core) | aucun | non | Enregistré par `baseevents/server.lua`. |
| `baseevents:enteredVehicle` | `[cfx-default] baseevents/vehiclechecker.lua` (client) | aucune (événement cfx-default, non traité par gf_core) | aucun | non | Enregistré par `baseevents/server.lua`. |
| `baseevents:leftVehicle` | `[cfx-default] baseevents/vehiclechecker.lua` (client) | aucune (événement cfx-default, non traité par gf_core) | aucun | non | Enregistré par `baseevents/server.lua`. |

## Détail : payload de `gf_screen:frame`

Les échanges exigent deux visites valides. Une reconnexion invalide la vue,
y compris pour le même compte. À l'arrêt du registre, le serveur envoie
`gf_screen:fermerVues` sans données à tous les clients. Chaque client ferme
sa capture et sa vue. Seul l’aperçu local de `gf_testbridge` peut ouvrir
une visionneuse sans commande du serveur. Il ne lance aucune capture.

Le serveur attribue un numéro de vue `session` et une `revision` qui change à
chaque préréglage. Il transmet à la cible ces deux entiers, `preset` et
`bps` par `gf_screen:captureStart`. L'admin reçoit `gf_screen:viewStart`
avec `session`, `target`, `name` et `preset`. Seul le serveur choisit les deux
joueurs. Les arrêts `captureStop` et `viewStop` portent la session à fermer.

Le bouton **Quitter** et **Échap** rendent les commandes avant l'aller-retour réseau.
Le client envoie `gf_screen:quitter(session)`. Le serveur retrouve la cible
dans la vue de l'émetteur et permet toujours de fermer sa propre vue, même
si le rôle vient de changer.

Quand le décodage échoue ou que le flux ne peut plus avancer, l'admin envoie
`gf_screen:cle(session, revision)`. Le serveur transmet `{ session, revision }`
à la cible de cette vue par l'événement du même nom. L'encodeur vérifie les
deux numéros et produit une nouvelle clé sur la capture en cours. Les contrôles
de volume, de cadence et de durée continuent à s'appliquer.

Chaque envoi latent `gf_screen:frame` porte ces deux numéros, une séquence
`seq` croissante depuis 1 et une liste dense `frames` de 1 à 3 images. Chaque
entrée contient `ts` (ms depuis le début de la capture), `key` (booléen) et
`data` (octets VP8). Seules les pages NUI échangent du base64 avec le client
Lua. Les temps sont strictement croissants dans le lot. La somme des longueurs
est plafonnée à 130 496 octets. Le type et les dimensions de chaque image clé
sont contrôlés dans l'en-tête VP8 avant le relais et avant le décodage.
Les champs étrangers aux images sont écartés. Les images d'une vue fermée
ou d'un ancien réglage ne sont jamais relayées à un autre admin.

Sur le trajet de la cible au serveur, `complement` est une chaîne facultative
séparée des images. Sa longueur est calculée par `GFScreenFlux.complement`
sur la somme des octets VP8. Elle tient dans les fragments déjà comptés,
en gardant 512 octets pour l'enveloppe. Le serveur refuse une longueur ou
un type incorrect avant l'accusé. Il reconstruit le lot sans ce champ pour
l'admin. Les charges sans complément restent acceptées.

La table `meta` contient dix champs, validés un par un :

- `hp` : entier entre 0 et 100 ;
- `armour` : entier entre 0 et 100 ;
- `weapon` : chaîne de 32 octets au plus, vide si le joueur a les mains
  nues ;
- `clip` : entier entre 0 et 9999 ;
- `ammo` : entier entre 0 et 9999 ;
- `mode` : chaîne de 16 octets au plus ;
- `vehicle` : booléen ;
- `speed` : nombre entre 0 et 999, en km/h ;
- `w` : entier entre 1 et 4096 ;
- `h` : entier entre 1 et 4096.

Les chaînes `weapon` et `mode` sont tronquées respectivement à 32 et 16
octets. Si la méta est invalide, le serveur relaie les images avec
`meta = nil`. La visionneuse efface alors les données du joueur.

Le client espace les lots selon leur coût en fragments, avec une seule
attente locale et au plus 64 fragments sans accusé. L'accusé
`gf_screen:ack` revient à la cible avec `session`, `revision` et `seq`, sans
données vidéo. Il confirme l'arrivée d'un lot valide même si le serveur limite
le relais. À la fermeture ou au changement de qualité, les envois en vol
restent décomptés jusqu'à leur accusé ou la fin du délai de garde de deux
secondes prévu par `Config.DrainMs`. Le serveur limite les accusés à 64 par
seconde avec une réserve de 64. Il limite séparément les images (réserve
égale à la cadence + 1, rechargée à la cadence du préréglage) et le volume
en fragments.
Le débit de montée tient compte de `rateLimiter_latentEventFlood_rate`.
Il utilise au plus un tiers des fragments autorisés, à 409 400 octets/s au maximum.
Le détail du calcul figure dans [l'ADR 0024](adr/0024-ecran-admin-direct.md).

Le serveur relaie `gf_screen:frame` par `TriggerLatentClientEvent` à
`Config.ForwardBps` (1 500 000 octets/s), avec le préréglage qu'il a retenu.
Le client admin vérifie la session avant de transmettre le lot à sa page.

## Détail : validation du véhicule de mode

`gf_core:vehicle` reçoit un netId créé côté client (`CreateVehicle` dans
`gf_core/client.lua`) puis le transmet au serveur. `gf_core/server.lua` appelle
le module pur `gf_core/validation.lua` avec les natives en dépendances :

1. `Validation.normaliserNetId` refuse `nil`, `0`, les négatifs, les décimaux,
   les chaînes non numériques, les booléens, les tables, NaN et l'infini.
2. `NetworkGetEntityFromNetworkId` doit renvoyer une entité qui existe.
3. `GetEntityType` doit valoir `2` (véhicule).
4. `NetworkGetEntityOwner` doit être égal à `src` : un joueur ne peut pas
   revendiquer le véhicule d'un autre.
5. `Validation.distance` entre l'entité et le péd du joueur doit être
   inférieure ou égale à `Config.VehicleBindDistance` (50 m par défaut).

Ce n'est qu'après ces contrôles que `Vehicles[src]` est renseigné. Un refus ne
modifie pas l'ancien véhicule ; le message de log est limité par
`Config.RefusLogRateLimit` (1 par minute et par joueur) pour éviter le spam.

Le rate-limit de l'événement (`Config.VehicleRateLimit`, 5 tentatives par
10 secondes) est consommé avant la validation, pour qu'un client qui boucle ne
puisse pas saturer les natives.

**Véhicules créés côté serveur** : il n'y en a aucun aujourd'hui dans le dépôt
(le seul `CreateVehicle` est dans `gf_core/client.lua`). Si un mode en crée un
plus tard, son propriétaire réseau n'est pas le joueur : il ne doit pas passer
par `gf_core:vehicle`, mais être enregistré directement côté serveur dans un
registre séparé, puis supprimé par `deleteVehicle`.

## Détail : créditation des kills

Avant ce durcissement, `baseevents:onPlayerKilled` utilisait le `killerId`
fourni par le client : un client pouvait s'attribuer un kill, en attribuer un à
un autre ou fausser l'anti-teamkill.

Désormais :

1. `weaponDamageEvent` est émis par FXServer pour chaque dégât qu'un client
   annonce : ses champs viennent du client (S4). gf_core annule les dégâts
   interdits (coéquipier, joueur protégé, modes différents, lobby, règle
   `AllowDamage` du mode). Quand la règle du mode est consultée,
   `AllowDamage(tireur, victime)` reçoit les deux identifiants serveur
   dans cet ordre pour chaque cible distincte à vérifier. L'[appel Lua par
   son nom](pieges-fivem.md#7-exports-entre-ressources) doit fournir le
   receveur de l'export. **Après tous les
   `CancelEvent()`**, donc uniquement pour un dégât autorisé, il enregistre
   `lastDamager[victime] = { src = tireur, at = GetGameTimer(), weapon = ... }`
   si le tireur n'est pas la victime.
   Un seul événement peut viser plusieurs joueurs (`hitGlobalIds`) : ils sont
   **tous** vérifiés (`gf_core/victimes.lua`). `CancelEvent()` vaut pour toutes
   les cibles : un tir **mêlé** (une victime permise et une interdite) est donc
   annulé en entier, puis le serveur rend le dégât à chaque victime permise par
   `gf_core:degat` (une fois, avec crédit et marqueur). La victime interdite ne
   reçoit rien et n'est pas créditée ; le tireur n'est jamais une victime permise.
   Un refus du tir entier (tireur au lobby, sans mode ou protégé, arme, cadence,
   identifiant invalide, trop de victimes) annule tout sans rien rendre. Seul ce
   refus du tir s'écrit sur la console : les refus propres à une victime (mode,
   protégé, équipe, règle du mode) ne s'y écrivent jamais, `gf:hit` les garde.
   Le dégât rendu vaut `weaponDamage` quand il est positif : c'est le cas normal
   (une touche non mortelle annonce 31 à 50, une touche mortelle 484 à 730, relevé
   en production). Il est borné au plafond de l'arme (`damageCaps`) ou à
   `Config.ShotValidation.degatMax` (200, vie et gilet pleins). Seulement si
   `weaponDamage` vaut 0 (exception), le repli est rendu : `degatsMeles` pour un
   fusil à pompe (Damage x plombs x `partPlombs`, borné à `degatMax`), sinon
   `degatRepli`. La cadence compte un tir, pas une victime.
2. Le tueur fourni par le client est ignoré. Le serveur lit `lastDamager[victime]`
   au moment de la mort (annonce ou constat) et crédite le tireur seulement si
   le dégât a moins de `Config.KillCreditWindow` secondes (10 par défaut) et si
   le tireur est dans le même mode que la victime (`Modes[tireur] == mode`). La
   preuve n'est effacée qu'au traitement de la mort (`traiterMort`), jamais par
   une annonce seule. Pendant l'attente du point 4, le premier tireur vu est gardé.
3. L'arme affichée est celle du dégât vu par le serveur (`weaponDamageEvent`).
   Celle du client n'est prise qu'à défaut, si son hash figure dans le catalogue
   `Config.Weapons`, dans `Config.ShotValidation` ou parmi les morts du jeu
   (explosion, véhicule) ; sinon l'arme est `nil`.
4. La victime doit être réellement morte côté serveur : `GetPlayerPed(victime)`
   existe et `GetEntityHealth(ped) <= 0`. La vérification est contrôlée par
   `Config.ValidateDeathHealth` (activée par défaut). Le client ne signale la
   mort qu'une fois, parfois avant que la santé à 0 soit arrivée au serveur
   (joueur écrasé par un véhicule) : tant que la santé lue est celle d'un
   vivant, la vérification est refaite toutes les `Config.DeathConfirm.delayMs`
   (250 ms), au plus `Config.DeathConfirm.tries` fois (8, soit 2 s). Si un
   tireur vient de toucher la victime (point 2), l'attente va jusqu'à
   `Config.DeathConfirm.damagedWaitMs` (15 s) et le kill de ce tireur est gardé.
   Si la victime paraît encore vivante à la fin de l'attente, l'annonce est
   **refusée** : ni kill, ni soin, ni réapparition, avec la ligne
   `annonce de mort refusé … : non-vue (vivant)` dans les logs. La preuve de
   dégât reste en place. Un joueur dont la vie arrive en retard n'est pas perdu
   pour autant : le point 6 constate sa mort quand la santé passe à 0.
5. `lastDamager` est nettoyé à la déconnexion du joueur (`playerDropped`),
   y compris les entrées où il était le tireur.
6. Le serveur lit lui-même la vie des joueurs en partie (`Config.DeathWatch` :
   une lecture toutes les `intervalMs`, 500 ms, pour tous les modes sauf le
   lobby, joueurs vivants et non spectateurs seulement). Deux lectures à 0 de
   suite, sur le même personnage déjà vu vivant, hors de la grâce `graceMs`
   (8 s) après une apparition, constatent la mort : elle est traitée comme une
   annonce validée (même kill, même événement `gf:playerKilled`), sans attendre
   le client. Une annonce reçue moins de `lateAnnounceMs` (10 s) après une mort
   constatée est considérée comme la même mort.

Conséquences : un kill sans dégât serveur récent n'est **jamais** crédité. Une
mort par chute, noyade ou autre source sans `weaponDamageEvent` a donc
`killer = nil`, ce qui est le comportement attendu. L'anti-doublon de 1,5 s
évite qu'un client rejoue la même mort.

### Contrôle de chaque tir

`gf_core` contrôle chaque tir. Le motif d'un refus part dans `gf:hit`.

Refus propres à **une** victime : elle ne prend aucun dégât, les autres victimes
permises du même tir le prennent (tir mêlé, `gf_core:degat`).

- `mode` : la victime n'est pas dans le mode du tireur. Réglage : aucun.
- `protege` : la victime est protégée (spectateur, début de manche). Réglage : aucun.
- `equipe` : la victime est un coéquipier. Réglage : aucun.
- `regle-mode` : le mode refuse ce tir (`AllowDamage`). Réglage : aucun.
- `regle-mode-erreur` : la règle du mode plante et le réglage demande un refus. Réglage : `ModeRuleErrorAction` (`'accepter'` par défaut).
- `distance` signale un écart supérieur à `maxDistance` (700 m), ramené à 10 m au maximum pour les poings. Même politique de journalisation pour les deux seuils.
- `victime-inconnue` : le serveur ne reconnaît pas la cible, dans un mode qui a une règle (`AllowDamage`). Réglage : aucun.

Refus du tir **entier** : personne ne prend de dégât. Le premier motif arrête tout.

- `identifiant-invalide` et `trop-de-victimes` : la liste des cibles est illisible, ou dépasse `maxVictims` (16). Réglage : `maxVictims`.
- `mode` et `protege` : le tireur est au lobby, sans mode, ou protégé. Réglage : aucun.
- `arme-interdite` : c'est une explosion ou un choc de véhicule. Réglage : `forbidden`.
- `arme-invalide` et `degat-invalide` : l'arme ou le dégât reçu n'est pas un nombre valable. Réglage : aucun.
- `tireur-mort` : le tireur est mort depuis plus de `deadShooterGraceMs` (1,5 s) et n'est pas réapparu. Réglage : `deadShooterGraceMs`.
- `loadout-inconnu` : le serveur n'a pas encore attribué d'équipement pour ce mode. Réglage : `requireLoadout`.
- `arme-hors-loadout` : l'arme n'a pas été donnée par le serveur. Réglage : aucun.
- `degat-plafond` et `cadence` : le dégât est trop fort, ou le tir trop rapide. Réglage : `damageCaps`, `fireIntervals`.
- `poing-degat` et `poing-cadence` : pareil, pour les armes toujours permises (poings). Réglage : `damageCaps`, `fireIntervals`.

Le motif `distance` et ceux de `tireur-mort` à `poing-cadence` se règlent un par un
dans `Config.ShotValidation.actions` :

- `'refuser'` annule le dégât ;
- `'journal'` laisse passer le tir et écrit `journal-<motif>` dans `gf:hit`.

Dans `gf_core/config_serveur.lua`, `arme-hors-loadout` et `loadout-inconnu`
annulent le dégât contre un autre joueur reconnu. Les poings échappent à ces deux contrôles. Un tir tardif
pendant un changement de mode peut être annulé, sans bannissement
([ADR 0028](adr/0028-protection-addons.md)). Les autres seuils restent
en observation jusqu'aux mesures à deux joueurs (T6). Un tir sans `overrideDefaultDamage` ou avec `willKill` n'est jamais
refusé pour cette seule raison (voir `docs/pieges-fivem.md`).

Une règle de mode qui plante est écrite en console, au plus une fois par minute
et par mode, quel que soit le réglage.

## Rate-limits

Le module pur `gf_core/rate_limit.lua` implémente une fenêtre glissante par
clé. Le serveur l'utilise avec une table par événement, une clé par joueur, et
`GetGameTimer()` comme horloge :

- `Config.VehicleRateLimit` : 5 / 10 s pour `gf_core:vehicle` ;
- `Config.VehicleGoneRateLimit` : 5 / 10 s pour `gf_core:vehicleGone` ;
- `Config.ReadyRateLimit` : 1 / 5 s pour `gf_core:ready` ;
- `Config.RequestCooldownMs` : 500 ms pour `gf_lobby:requestState` et
  `gf_lobby:requestPlayers` ;
- `Config.RefusLogRateLimit` : 1 / 60 s pour les messages de refus.

Les états sont supprimés dans `playerDropped`, sinon un identifiant de session
réutilisé hériterait du compteur du joueur précédent.

## Ajouter un événement client → serveur

1. Déclarer `RegisterNetEvent('mon:event')` et `AddEventHandler` dans un
   `server_script` de la ressource.
2. Valider `source` (joueur connecté) et chaque argument ; ne jamais faire
   confiance au client pour un identifiant d'entité, une position ou un score.
3. Ajouter un rate-limit si l'événement peut être déclenché souvent.
4. Vérifier les droits avec `core:Peut(src, '<droit>')` (le droit précis de l'action) s'il modifie la configuration
   ou les maps.
5. Ajouter la ligne dans le tableau ci-dessus.
6. Lancer `bash scripts/verifier-docker.sh` : le contrat échouera tant que
   l'événement n'est pas déclaré côté serveur, documenté et, le cas échéant,
   protégé (`python -m unittest discover -s tests -v` suffit pour un essai
   rapide).

## Événements serveur internes (non déclenchables par un client)

Ces événements sont émis par le serveur lui-même (`TriggerEvent`) ou par
FiveM. Ils ne passent pas par `RegisterNetEvent` et ne font pas partie de la
surface client → serveur, mais ils sont documentés pour la cohérence.

| Événement | Émetteur | Validation | Rate-limit | Admin requis | Notes |
|---|---|---|---|---|---|
| `gf:modeJoined` | `gf_core/server.lua` (`setMode`) | interne, jamais reçu du réseau | aucun | non | Écouté par `gf_attack` et `gf_redzone` pour placer le joueur, par `gf_inventory` pour oublier le menu CUSTOM, par `gf_audit` pour savoir qui suivre. |
| `gf:modeLeft` | `gf_core/server.lua` (`setMode`, `playerDropped`) | interne, jamais reçu du réseau | aucun | non | Permet aux modes de nettoyer leurs équipes et scores, et à `gf_inventory` d'oublier le menu CUSTOM. |
| `gf:playerKilled` | `gf_core/server.lua` (`handleDeath` pour une annonce, `traiterMort` pour la surveillance `Config.DeathWatch`, `quitterCombat` pour un départ voulu) | `victim, killer, weapon, mode, depart` : tueur déjà validé ou `nil` ; `depart` = `true` seulement pour un départ volontaire compté comme une mort (ADR 0019), absent sinon | aucun | non | Consommé par les modes pour les scores ; l'arme peut être `nil`. |
| `gf:matchStarted` | `gf_attack`, `gf_domination`, `gf_redzone` | liste `joueurs` des inscriptions confirmées par le serveur | aucun | non | Le journal garde le compte, l’UID et le pseudo. Le jeton de visite reste en mémoire. |
| `gf:participationRetiree` | les trois modes | `mode`, `joueur` inscrit avant remplacement, `instance` et `equipe` si le mode en a | aucun | non | Le journal inscrit une seule sortie de la visite d’origine, y compris si le moteur ne signale aucun départ. |
| `gf:modeKill` | les trois modes | `victim` et `killer` sont des fiches de participation. Un tueur non crédité vaut `false`. | aucun | non | Les statistiques, le pass et les trèfles utilisent le compte figé. Une partie forcée ne rapporte rien. |
| `gf:matchEnded` | les trois modes | `participants` donne les fiches et le booléen `won` | aucun | non | Un compte ne compte qu’une fois dans un bilan. La remise d’une notification vérifie la même visite selon l’[ADR 0033](adr/0033-compte-cfx.md). |
| `gf:teleported` | `gf_admin/server.lua` (`goto`, `bring`) | `gf_audit` exige une visite confirmée par le registre | aucun | non | Le serveur vient de déplacer ce joueur : son prochain grand déplacement n'est pas une anomalie. |
| `gf:spectating` | `gf_attack/server.lua` (mort en manche), `gf_admin/server.lua` (`spectate`) | `gf_audit` exige une visite confirmée par le registre et un booléen | aucun | non | Début (`true`) ou fin (`false`) du mode spectateur : aucun contrôle de déplacement pendant ce temps. Une apparition y met fin aussi. Tout autre drapeau est ignoré. |
| `weaponDamageEvent` | FiveM (serveur), à chaque dégât annoncé par un client | arme, dégât, `willKill` et horodatage viennent du client du tireur : chaque touche est validée (S4) | aucun | non | Sert de source de vérité pour `lastDamager` après les annulations de dégâts. Explosions et chocs de véhicule (`Config.ShotValidation.forbidden`) sont toujours refusés entre joueurs (`arme-interdite`). Tous les motifs : « Contrôle de chaque tir ». |
| `gf_core:degat` | `gf_core/server.lua` (`weaponDamageEvent`, tir mêlé) : serveur vers le joueur visé seulement | entier positif (montant fixé par le serveur) | aucun | non | Le client applique `ApplyDamageToPed(ped, degat, true)` seulement si le joueur est vivant, ni protégé ni spectateur. Aucun événement n'est envoyé du client au serveur. |
| `explosionEvent` | FiveM (serveur), à chaque explosion créée par un client | toujours annulé (`CancelEvent`) : aucune arme explosive ni véhicule destructible dans le jeu | refus journalisé au plus 1/min/joueur | non | Empêche un tricheur de tuer avec une arme explosive donnée ; les véhicules de mode sont indestructibles (`gf_core/client.lua`). |
| `removeWeaponEvent`, `removeAllWeaponsEvent`, `clearPedTasksEvent`, `ptFxEvent`, `fireEvent` | FiveM, action réseau d'un client | refus en cas de dépassement du débit ou de cible appartenant à un autre joueur | au plus 1 ligne/min/joueur/événement | non | Les effets sans cible et les actions sur soi comptent aussi. |
| `giveWeaponEvent`, `startProjectileEvent` | FiveM, don réseau ou projectile d'un client | refus systématique, même sur soi ou sans cible reconnue | au plus 1 ligne/min/joueur/événement | non | Les modes équipent le joueur localement sur ordre du serveur. Les armes du catalogue sont à tir instantané. |
| `entityCreating` | FiveM, création réseau | listes de modèles et de scripts autorisés, puis débit par propriétaire et catégorie | au plus 1 ligne/min/joueur | non | Véhicules et personnages de mission hors joueurs, objets de script. Voir [ADR 0023](adr/0023-debit-reseau.md). |

Un nouveau code serveur qui déplace loin un joueur en match sans passer par
`gf_core:Spawn` émet `gf:teleported` juste avant, sinon `gf_audit` journalise
un `deplacement-impossible`.
