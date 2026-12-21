-- gf_core : réglages chargés uniquement par le serveur, après config.lua.
-- Permission des administrateurs (voir server.cfg et ADMIN_IDENTIFIERS dans .env)
Config.AdminAce = 'sol.admin'

-- Bannissements (gf_core/bans.lua). Le joueur entre si le contrôle dépasse le
-- délai ; la vérification est alors relancée toutes les BanReverificationMs.
Config.BanDelaiConnexionMs = 4000
Config.BanReverificationMs = 20000
-- Attente d'un identifiant temporaire (sans nom) : purgée après ce délai si le
-- joueur n'a jamais reçu son identifiant définitif.
Config.BanAttenteTempMaxMs = 900000
-- Cache des rôles par licence (gf_core/roles.lua) : durée de vie en millisecondes.
Config.RoleCacheMs = 5000
-- Durée d'un ban : 1 minute au minimum, 3650 jours au maximum (en secondes).
Config.BanDureeMinS = 60
Config.BanDureeMaxS = 315360000
-- Lignes par page de la liste des bans du panneau.
Config.PageBans = 15

-- Point d'apparition du lobby (aéroport de Los Santos)
Config.Lobby = { x = -1037.7, y = -2737.9, z = 20.2, heading = 330.0 }

-- Chaque mode de jeu est isolé dans son propre "monde" (routing bucket).
-- gf_core ne connaît que le lobby : les autres modes s'enregistrent à
-- l'exécution via gf_core:RegisterMode (voir modes.lua).
Config.Modes = {
    lobby = { bucket = 0, label = 'Lobby' },
}

-- Distance max (mètres) entre tueur et victime pour qu'un kill soit accepté
-- (protection simple contre les faux kills envoyés par un tricheur)
Config.MaxKillDistance = 600.0

-- ---------------------------------------------------------------- Sécurité
-- Véhicule de mode : le client crée le véhicule puis envoie son netId. Le
-- serveur ne le rattache au joueur que si l'entité existe, est un véhicule,
-- lui appartient sur le réseau et se trouve à moins de cette distance.
Config.VehicleBindDistance = 50.0

-- Rate-limits (fenêtre glissante, par joueur). max = nombre d'actions
-- autorisées pendant window millisecondes.
Config.VehicleRateLimit = { max = 5, window = 10000 }
Config.VehicleGoneRateLimit = { max = 5, window = 10000 }
Config.ReadyRateLimit = { max = 1, window = 5000 }

-- Apparition confirmée : le serveur a vu le personnage à cette distance au plus
-- (mètres) du point ordonné. Il n'a alors plus droit au rejeu d'une apparition
-- ratée (gf_core:ready). Valeur choisie, non mesurée : assez large pour une
-- voiture partie depuis 3 s, bien plus petite que l'écart avec la scène du lobby
-- (à 1000 m d'altitude).
Config.SpawnConfirmDistance = 100.0

-- Règle de dégât d'un mode (AllowDamage) qui plante : 'accepter' laisse passer
-- le tir (une panne ne bloque pas la partie), 'refuser' annule le dégât. Dans
-- les deux cas l'erreur est écrite en console, au plus une fois par période.
Config.ModeRuleErrorAction = 'accepter'

-- Journalisation des refus : au plus un message par joueur et par fenêtre,
-- pour qu'un client qui insiste ne remplisse pas la console.
Config.RefusLogRateLimit = { max = 1, window = 60000 }

-- Garde des state bags : intervalle minimal entre deux signalements d'anomalie
-- pour un même joueur et une même clé (millisecondes). Valeur choisie, non
-- mesurée : elle limite seulement le volume du journal ; le rétablissement de
-- la valeur serveur reste immédiat à chaque écriture.
Config.StateGuard = { reportIntervalMs = 5000 }

-- Créditation des kills : fenêtre (secondes) pendant laquelle le dernier dégât
-- autorisé vu par weaponDamageEvent désigne le tueur. Au-delà, aucun kill
-- n'est crédité (le client ne peut pas fournir lui-même un tueur).
Config.KillCreditWindow = 10

-- Quitter un combat (lobby, redzone, attack, changement de mode voulu par le
-- joueur) compte comme une mort ; le dernier tireur gagne le kill (SEC-21,
-- ADR 0019). Un changement décidé par le jeu ne compte jamais. false rétablit
-- l'ancien comportement : le départ n'a aucune conséquence.
Config.CombatLeaveIsDeath = true

-- Vérifie côté serveur que la victime est bien morte (santé <= 0) avant de
-- traiter une mort. Passe à false si des morts légitimes sont rejetées sur ton
-- serveur (voir docs/evenements-serveur.md).
Config.ValidateDeathHealth = true

-- La mort n'est signalée qu'UNE fois par le client (baseevents), parfois avant
-- que la santé à 0 soit arrivée au serveur (mort écrasé par un véhicule). La
-- vérification est alors refaite toutes les delayMs, au plus tries fois. Si la
-- vie reste au-dessus de 0 jusqu'au dernier essai, l'annonce est refusée : ni
-- soin ni réapparition. Le serveur constate la mort lui-même (DeathWatch) si la
-- vie passe à 0 plus tard.
-- Si un tireur vient de le toucher (KillCreditWindow), l'annonce est peut-être
-- fausse (pour effacer le kill) : le serveur attend alors de voir la vie à 0,
-- au plus damagedWaitMs (millisecondes), et garde le kill du tireur pendant
-- cette attente. Valeur choisie, plus longue que le retard de vie mesuré
-- (plusieurs secondes, docs/chantiers-techniques.md C3).
Config.DeathConfirm = { tries = 8, delayMs = 250, damagedWaitMs = 15000 }

-- Le serveur regarde lui-même la vie des joueurs en partie : une mort n'a pas
-- besoin de l'annonce du client. Durées en millisecondes.
--   enabled        : false = seules les morts annoncées par le client comptent
--   intervalMs     : temps entre deux passages
--   reads          : lectures à 0 de suite, sur le même personnage, pour conclure
--   graceMs        : aucune mort constatée pendant ce temps après une apparition
--                    (une vie à 0 de la mort d'avant peut arriver en retard) ;
--                    doit rester plus court que KillCreditWindow
--   lateAnnounceMs : après une mort constatée, la première annonce du client est
--                    celle de cette même mort si elle arrive dans ce délai
Config.DeathWatch = {
    enabled = true, intervalMs = 500, reads = 2, graceMs = 8000, lateAnnounceMs = 10000,
}

-- Multi-kills : délai max (secondes) entre deux kills pour enchaîner
-- DOUBLÉ, TRIPLÉ, QUADRUPLÉ, QUINTUPLÉ... (remis à zéro si tu meurs)
Config.MultiKillWindow = 6

-- Armes que tout le monde possède dès le départ (identifiants de Config.Weapons)
Config.StarterWeapons = { 'special', 'appistol' }

-- Choix par défaut si le joueur ne choisit rien
Config.DefaultSelection = { 'special', 'appistol' }

-- Nombre d'armes à choisir et gilet pare-balles donné avec
Config.SelectionCount = 2
Config.SelectionArmour = 100

-- ---------------------------------------------------------------------------
-- Validation des tirs (côté serveur, module pur shot_validation.lua)
-- enabled : active la vérification des dégâts reçus par weaponDamageEvent.
-- alwaysAllowed : armes toujours autorisées, même hors loadout (poings).
-- forbidden : dégâts toujours refusés entre joueurs, loadout ou non :
--   explosions (arme donnée par un tricheur, véhicule qui saute) et chocs de
--   véhicule (écrasement, percussion). Les explosions elles-mêmes sont aussi
--   annulées par explosionEvent.
-- damageCaps : par nom d'arme, plafonds de dégâts { body = n, head = n }.
--   ARMES À FEU : LAISSE VIDE tant que le chantier C6 n'a pas extrait les
--   valeurs de weapons.meta : ne jamais inventer un chiffre qui refuse un tir.
-- fireIntervals : par nom d'arme, millisecondes entre deux tirs.
--   ARMES À FEU : LAISSE VIDE, même raison.
-- headComponents : composants GTA comptés comme « tête ». À confirmer en jeu.
-- networkToleranceMs : tolérance sur l'horodatage réseau des tirs.
-- maxVictims : entités différentes qu'un seul weaponDamageEvent peut toucher.
--   Au-delà, tout l'événement est refusé. Une cartouche de gf_weapons a 8 plombs
--   au plus (BulletsInBatch de weapons.meta) : 16 en laisse le double.
-- Dégât rendu à une victime permise d'un tir mêlé (un joueur permis, un refusé).
--   Cas normal : weaponDamage positif, rendu tel quel, borné au plafond de l'arme
--   (damageCaps) ou à degatMax. Une touche mortelle annonce 484 à 730 (relevé en
--   production) : degatMax vaut la vie et le gilet pleins, donc 200 tue.
--   Exception, seulement si weaponDamage vaut 0 ou n'est pas valide : degatsMeles
--   pour un fusil à pompe, sinon degatRepli.
-- degatMax : borne haute du dégât rendu, vie et gilet pleins.
-- degatRepli : dégât rendu à une arme absente de degatsMeles quand weaponDamage vaut
--   0. 30 : valeur de Damage la plus courante dans les weapons.meta.
-- partPlombs : part des plombs d'un fusil à pompe reçue par chaque joueur touché.
-- degatsMeles : fusils à pompe, dans config_degats.lua.
-- ---------------------------------------------------------------------------
Config.ShotValidation = {
    enabled = true,
    alwaysAllowed = { 'WEAPON_UNARMED' },
    forbidden = { 'WEAPON_EXPLOSION', 'WEAPON_RUN_OVER_BY_CAR', 'WEAPON_RAMMED_BY_CAR' },
    -- Poings : valeurs choisies, pas encore mesurées en jeu -> journal seulement.
    damageCaps = { WEAPON_UNARMED = { body = 100 } },
    fireIntervals = { WEAPON_UNARMED = 200 }, -- ms entre deux coups
    headComponents = { 20 },
    networkToleranceMs = 50,
    -- Distance maximale entre tireur et victime, en mètres : la distance de
    -- crédit de kill (MaxKillDistance) plus 100 m pour le lag. La portée de
    -- synchronisation OneSync par défaut est 424 m (ServerGameState.h). Non
    -- mesurée en jeu : journal par défaut (actions.distance).
    maxDistance = Config.MaxKillDistance + 100.0,
    -- Délai (ms) après la mort pendant lequel un tir encore accepté est toléré :
    -- il part avant la mort et arrive après. Non mesuré : journal par défaut.
    deadShooterGraceMs = 1500,
    -- Tir d'un joueur sans loadout connu (Armes[src] == nil) : cette table est
    -- vide entre setMode et la prochaine attribution. Aucune arme précédente
    -- ne reste utilisable pendant la transition.
    requireLoadout = true,
    -- Par motif : 'refuser' annule le dégât, 'journal' le laisse passer et
    -- l'écrit dans le journal des touches sous « journal-<motif> ».
    -- Une arme absente de l'équipement ou un équipement inconnu impose
    -- un refus. Les seuils de combat restent en observation (C1 et C6).
    actions = {
        ['tireur-mort'] = 'journal',
        ['distance'] = 'journal',
        ['loadout-inconnu'] = 'refuser',
        ['arme-hors-loadout'] = 'refuser',
        ['degat-plafond'] = 'journal',
        ['cadence'] = 'journal',
        ['poing-degat'] = 'journal',
        ['poing-cadence'] = 'journal',
    },
    maxVictims = 16,
    degatMax = 200,
    degatRepli = 30,
    partPlombs = 0.5,
}

-- ---------------------------------------------------------------------------
-- Garde réseau (net_guard.lua, server_net_guard.lua, SEC-06)
-- NetGuard : un événement de jeu qui vise le personnage d'un AUTRE joueur est
--   annulé. Les dons et projectiles sont refusés quelle que soit la cible. Pour
--   entityCreating : refus des entités hors liste. Retour arrière : mettre une
--   ligne à false puis redémarrer le serveur.
-- NetGuardAllowed : ce qui reste permis malgré le garde.
--   peds : modèles de personnage qu'un client peut créer (aperçu du Casier).
--   vehicles : modèles permis en plus du catalogue de gf_vehicles.
--   objectScripts : ressources dont un script client peut créer un objet.
--   vehiclesCacheMs : durée avant de relire le catalogue de gf_vehicles.
-- NetGuardLogIntervalMs : au plus une ligne de journal par joueur et par
--   événement pendant ce délai.
-- ---------------------------------------------------------------------------
Config.NetGuard = {
    giveWeaponEvent = true,
    removeWeaponEvent = true,
    removeAllWeaponsEvent = true,
    clearPedTasksEvent = true,
    ptFxEvent = true,
    fireEvent = true,
    startProjectileEvent = true,
    entityCreating = true,
}

Config.NetGuardAllowed = {
    peds = { 'mp_m_freemode_01', 'mp_f_freemode_01' },
    vehicles = {},
    objectScripts = { 'gf_thumbs' },
    vehiclesCacheMs = 5000,
}

Config.NetGuardLogIntervalMs = 60000
