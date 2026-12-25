# ADR 0033 — Une clé de compte Cfx.re par joueur

Décision acceptée le 22 décembre 2026.

## Contexte

Le numéro de connexion FiveM peut changer entre deux événements et être
attribué à un autre joueur pendant une requête. Plusieurs ressources
sélectionnaient aussi des identifiants persistants différents. Cela séparait
le personnage de son casier ou permettait à une remise d'atteindre un tiers.

## Décision

Le serveur extrait le [Cfx.re User ID](https://docs.fivem.net/docs/scripting-reference/runtimes/lua/functions/GetPlayerIdentifiers/)
de la liste fournie par FiveM. Il conserve la chaîne complète `fivem:<chiffres>`
sans conversion numérique, de 1 à 58 chiffres et sans zéro initial. Le client
ne choisit aucune clé de compte. Les liens Discord, Steam, les preuves des
bannissements et les principaux ACE ont leur propre usage.

- `gf_db:Session(adresse)` fournit le compte, un jeton de visite et l'UID public
  de l'annuaire. Son quatrième résultat indique qu’un départ peut concerner un
  ancien occupant de l’adresse. Dans ce cas, le consommateur attend le tick
  suivant et vérifie que la visite courante a effectivement pris fin.
  `gf_db:MemeSession(adresse, compte, jeton)` protège les retours asynchrones,
  y compris si le même compte revient à la même adresse.
- L'UID affiché reste celui du dossier de modération. `gf_db:Route(uid)` retrouve
  l'adresse active pour les appels natifs et les événements. Le
  [numéro de connexion](https://docs.fivem.net/docs/scripting-manual/networking/ids/)
  sert au transport réseau et aux appels du moteur pendant cette visite.
- La migration 0016 crée `gf_comptes`. À l'admission, après l'import historique
  des personnages, la base verrouille la liaison. L’événement local
  `gf_db:checkLegacyImport` exige une confirmation immédiate du lobby.
  En son absence, l’admission est suspendue. Un seul historique porté
  par la licence Rockstar actuelle peut être renommé en une transaction.
  Les deux côtés des relations d'amitié et les UID sont conservés.
- Un Cfx absent ou invalide, une double connexion, des historiques en conflit,
  une licence déjà liée ailleurs ou une base indisponible bloquent l'entrée
  avec un message. Aucun rapprochement sur le pseudo, l'IP, Steam ou Discord.
  Le serveur n'additionne jamais deux soldes ni ne choisit entre deux personnages.
  En cas de conflit, sauvegarder et comparer les dossiers hors ligne avant
  toute correction manuelle.

## Admission et contrôles différés

Le serveur relève le compte et la licence éventuelle dès
[`playerConnecting`](https://docs.fivem.net/docs/scripting-reference/events/list/playerConnecting/).
Il compare ces valeurs avant la transaction, à la fin de son traitement
et lors du [transfert de connexion](https://docs.fivem.net/docs/scripting-reference/events/server-events/#playerjoining).
L’adresse provisoire sert uniquement à retrouver la demande en cours.
Un changement de titulaire pendant le traitement annule le rattachement.
Chaque demande reçoit une seule réponse. Le registre accorde 15 secondes
au contrôle et conserve une réservation acceptée pendant deux minutes
au plus, le temps que les autres filtres se terminent.

Un contrôle de bannissement retardé ne s’exécute qu’après cette admission.
Le serveur associe le contrôle au compte puis au jeton de la visite.
Une réouverture confirmée de la même présence conserve le contrôle.
Un départ suspend les actions en cours. Après réattribution de l’adresse,
le registre vérifie au tick suivant que la visite actuelle a bien pris fin.

## Commandes et administration

Le module serveur `@gf_db/visites.lua` associe l'état de travail à une visite
du compte. Le second index sert à retrouver le contact d'un événement moteur
et à le retirer au départ. Le serveur fixe l’auteur et la cible avant même
la première lecture des droits. Il vérifie de nouveau les deux visites après
une attente. Le gel, les délais, les commandes en cours, les invitations
du staff et les vues ne passent pas à une nouvelle connexion. Lors d’un
redémarrage du registre sans déconnexion, le gel manuel du personnage
toujours présent reste réversible. Un changement de mode ou une nouvelle
apparition annule son suivi.
L’UID public indique le dossier sélectionné. Une caméra reçoit l’objet
réseau du personnage, un direct reçoit un numéro de vue. Aucun de ces
messages ne transporte la clé Cfx ou le jeton privé.

Le retrait d’une visite arrête les vues qui lui appartiennent et rend le
lobby aux invités de sa permanence. Si le déplacement d’un invité prend du
temps, le registre relit la visite avant de publier le nouveau contact. Une
partie commencée pendant cette attente conserve son monde.

Chaque ticket vidéo associe les visites du tueur et de la victime. Le départ
de l’auteur interrompt l’attente de la victime. Si la victime quitte, la
collecte pour le staff reste possible sans relais au nouvel occupant.
Une réouverture technique confirmée conserve le choix de lecture du joueur
et clôt les transferts de l’ancien jeton.

## État du joueur sur le serveur

Dans `gf_core`, l’annuaire associe à chaque compte un UID permanent. Cet
UID indexe les équipes, les apparitions, les protections, les limites de
débit, le véhicule et les dégâts. La visite qui a ouvert cet état en garde
l’usage exclusif. Dès qu’une autre visite est constatée, le serveur retire
l’état et les crédits de tir en attente, même si le signal de départ manque.
Seule la réouverture explicite de la même présence par `gf_db` après son
redémarrage permet de renouveler son jeton en conservant la partie.

La lecture d’un casier et l’entrée par `/setmode` vérifient les visites
avant et après les appels qui peuvent attendre. Une adresse sans compte
admis ne suffit ni à faire apparaître un personnage ni à obtenir une arme.
Lors d’une coupure du registre, une présence déjà établie peut regagner le
lobby si FiveM confirme encore le même compte.

Les observations de vie, de position et de tir sont propres à la visite.
Chaque mesure confirme son titulaire. Un rapport d’obstacle indique
l’objet réseau du personnage vu par la victime. Le serveur vérifie le
personnage, retrouve son propriétaire et exige une mort concordante.
Les photos vérifient la visite avant et après la lecture des droits.
Le délai entre deux demandes et l’alerte de plantage sont propres à la visite.

## Visite et escouade au lobby

Le lobby indexe le personnage actif, les membres, les invitations et les votes
par l’UID de l’annuaire. Une fiche garde le compte Cfx et la référence de la
visite qui l’a chargée. La durée du profil démarre à l’admission. L’accès à
l’adresse moteur passe par la fiche confirmée, y compris au moment d’envoyer
une réponse ou de transférer une escouade.

Deux invitations successives du même groupe reçoivent chacune une référence
publique `inviteId` distincte. La réponse doit reprendre celle de l’offre
encore affichée. Une ancienne réponse ne peut pas valider une autre offre.
Le départ ou le remplacement d’un membre retire sa voix et ses invitations.
Si le chef part, son premier coéquipier prend la relève. Quand le registre
rouvre explicitement la même visite, le lobby garde le groupe et le début
de présence. Il recharge le personnage et demande une nouvelle confirmation
de partie. Les réponses aux demandes de l’ancien jeton restent sans effet.

## Identité pendant une partie

Le module serveur `@gf_db/participants.lua` capture le compte, le jeton,
l’UID public et le nom à l’entrée. Les trois modes de jeu vérifient la visite
et ajoutent l’équipe au moment du fait. Les événements locaux
`gf:matchStarted`, `gf:modeKill` et `gf:matchEnded` transmettent une copie
de ces informations. Les lecteurs écrivent pour ce compte même si le joueur
est déjà parti. L’envoi à l’écran recherche l’adresse courante par UID puis
vérifie à nouveau le compte et le jeton. Le journal conserve le compte,
l’UID et le pseudo. Le jeton et l’adresse restent en mémoire.

Pendant une interruption du registre, le serveur peut encore confirmer le
compte d’une inscription antérieure avec les identifiants FiveM. Cette
vérification limitée permet de consigner un fait de jeu. L’admission d’un
nouveau joueur et la remise d’un message requièrent le registre actif.

Un changement de titulaire certain retire l’ancienne inscription avant tout
calcul de victoire. Le signal local `gf:participationRetiree` permet au
journal de consigner le départ du compte et de la visite d’origine une seule
fois. Une panne de l’annuaire conserve la place. Au retour, le mode remet
l’état de vie ou la dernière carte à la visite rouverte. En Redzone, le bilan
et le tableau final utilisent un classement commun. Cette liste des inscrits
est distincte de celle des personnes qui peuvent recevoir un message.

Les trois modes retrouvent une participation par son UID. Une nouvelle
adresse déclarée ne libère pas une place incertaine. Si le départ moteur
manque, il faut constater la disparition du nom à la première adresse et
retrouver, par l’annuaire, une session du même compte et du même UID à
une autre adresse. Une nouvelle entrée repart alors avec ses propres
compteurs. Un transfert encore réservé à l’ancienne visite reste caduc.

En Redzone, le classement, la vitesse radiale et le retour après la mort
appartiennent à la participation. Chaque vie et chaque carte invalident
les lectures du casier encore en cours. Une réouverture technique permet
de relire le choix pour une apparition toujours attendue. Si le registre
est indisponible à l’entrée, seule l’adresse à confirmer est conservée.
Le serveur ne délivre aucune carte, arme ou annonce et ne compte aucun
résultat pour cette entrée avant confirmation. Quand le nom de l’ancienne
adresse reste visible après l’admission suivante, la Redzone attend sa
libération. Après cinq secondes de conflit persistant, elle ramène au
lobby la nouvelle visite encore confirmée. Un changement de visite ou de
mode annule la demande.

Lors d’une rotation, `gf_core:CloseLife(src, visite)` vérifie la ressource
propriétaire du mode, le compte, l’UID et le jeton avant de fermer la vie.
La vérification permet d’annuler les anciens dégâts même pendant une
coupure du registre. Toute nouvelle livraison exige sa réouverture.
Tant que le casier retarde l’apparition, le joueur ne peut ni tirer sur
les nouveaux arrivants ni être touché. Le cœur distingue la nouvelle vie
par le changement de personnage, un déplacement vers le nouveau point
ou un dégât autorisé donné ou reçu après la remise. Si le point est le même
ou très proche, le serveur retient le passage du personnage vivant à un
mètre au plus dans le plan horizontal. Un soin confirme l’arrivée. Sans
soin, un rapprochement d’au moins dix centimètres à cinq centimètres ou
moins de la cible confirme l’arrivée une fois le délai de fondu écoulé
(une seconde). Sinon, la santé positive est vérifiée à la fin de la
livraison, même si le joueur a déjà quitté le point à pied. Un zéro
ou une santé illisible annule cette observation. Le client corrige la
hauteur selon le sol. Le serveur vérifie toutes les 250 ms pendant les
trois premières secondes, jusqu’à confirmation, même si la surveillance
des morts est désactivée. Une ancienne santé à zéro
ne suffit pas. Le rejeu d’une apparition ratée reste limité à une fois par
visite. Il ne peut pas effacer une participation au combat,
une annonce en attente ou un décès déjà confirmé.

Un départ moteur tardif peut concerner un ancien occupant. La réservation,
l’équipe, le canal radio et le journal vérifient alors l’inscription au tick
suivant. Un rappel ne peut retirer que l’objet qu’il a observé. Si le
registre s’ouvre encore, le journal attend la confirmation du même compte
avant d’inscrire l’arrivée. Les limites de fréquence du tableau Redzone
suivent la visite, y compris si le joueur quitte puis rejoint le mode.

Après l’arrêt du registre ou la reconstruction du journal à partir d’un
début de partie, le serveur confirme aussi le départ au tick suivant.
Si le moteur ne fournit plus de nom, la présence est terminée même si les
identifiants restent lisibles. Le journal ferme alors le passage dans son
monde et son équipe d’origine. Une erreur de lecture du nom ne suffit pas
à prouver le départ. Aucun de ces contrôles n’autorise un transfert ou
une nouvelle admission.

## Économie et reprise

La migration 0017 donne un numéro unique à chaque lot de statistiques.
Une réponse SQL perdue peut ainsi être rejouée sans compter deux fois le lot.
Les lots en attente restent en mémoire. Un arrêt brutal avant leur validation
peut perdre ces statistiques.

La migration 0018 crée `gf_reglements`. Une transaction verrouille le compte,
enregistre le résultat, débite le solde et livre le contenu ou active la piste.
Une erreur avant validation annule tout. Après validation, une reconnexion
ou une réponse perdue permet de retrouver le reçu. Un seul reçu par famille
et par compte peut attendre confirmation. La prochaine demande de cette
famille renvoie d'abord ce résultat. L'interface confirme son affichage et le
serveur vérifie le numéro envoyé à cette visite avant d'effacer le reçu.

Le solde appartient au compte. La consultation, les notifications et la preuve
d’envoi d’un reçu appartiennent à la visite. Si une ancienne opération se
termine pendant la lecture du solde, le serveur relit la valeur pour la
dernière demande encore active. Un paiement d’issue incertaine signale en
interne le compte et la famille concernée avec `gf_stats:reglementIncertain`.
La boutique peut ainsi relire les coins après un achat tardif.

Une visite conserve sa durée, ses limites de fréquence, son casier et ses
droits si FiveM annonce le départ du précédent titulaire. Un vrai départ
ferme les consultations et conserve le cumul du multiplicateur de trèfles
pendant le délai de reprise de cinq minutes.

Le garage verrouille la ligne du compte Cfx et vérifie la visite avant et
après l’écriture dans la transaction. Un préchargement ne remplace pas un
choix manuel. Une erreur de lecture de la peinture bloque l’ouverture de
l’éditeur. Pour les personnages, la révision lue protège aussi le choix
après redémarrage du lobby, comme le précise [l’ADR 0017](0017-personnages-en-base.md).

La migration 0019 donne une clé unique aux nouvelles entrées du journal
d'administration. La purge enregistre sa propre trace dans la transaction.
Toute arrivée pendant la reprise préalable suspend la suppression et invite
l’administrateur à relire le journal. Les actions arrivées pendant la
transaction restent en attente jusqu’à sa fin. Les lignes historiques
conservent leurs identifiants d'origine.

## Exploitation

Sauvegarder avant le changement, tester la restauration sur une base isolée et
arrêter l'ancienne version avant les premières admissions. Une ancienne image
ne sait pas relire les clés renommées. Pour revenir en arrière, restaurer sur
une pile séparée une sauvegarde cohérente avec l'image. Conserver la base
courante pour rapprocher les écritures intervenues depuis la sauvegarde.

La sonde `GET /gf_db/sante` renvoie la version décimale du schéma après les
migrations et HTTP 503 tant que le schéma est indisponible. Un trou dans
l'historique bloque le démarrage. La sonde ne lance aucune requête SQL et
ne diagnostique donc pas une panne de connexion ultérieure.

Les tests `db_comptes_test.lua`, `db_sante_test.lua` et
`migration_plan_test.lua` de la [suite](../tests.md) couvrent les refus,
l'ordre de publication et la réutilisation d'une adresse.
