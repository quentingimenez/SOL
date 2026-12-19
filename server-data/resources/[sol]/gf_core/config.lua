-- =============================================================================
--  gf_core - CONFIGURATION
--  Tu peux modifier ce fichier sans risque, puis taper "restart gf_core"
--  dans la console du serveur (ou redémarrer le serveur).
-- =============================================================================
Config = {}

-- Apparence des joueurs (personnage masculin multijoueur)
Config.PlayerModel = 'mp_m_freemode_01'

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

-- Dégâts de chute : false = aucun dégât ni chute mortelle, dans tous les modes
-- (gf_core/chute.lua). true = comportement normal de GTA.
Config.FallDamage = false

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

-- Collisions entre véhicules désactivées (pas de « pit » entre joueurs)
Config.DisableVehicleCollisions = true

-- Régénération naturelle de la vie (false = pas de régénération, plus "PVP")
Config.HealthRegen = false

-- ---------------------------------------------------------------------------
-- Armes au choix (Attaque de zone : chaque joueur choisit 2 armes avant la manche)
--
-- Catalogue de toutes les armes connues du serveur. Plus tard, le système de
-- caisses ajoutera des armes customisées (components = accessoires, tint =
-- couleur) que chaque joueur pourra gagner. Pour l'instant, tout le monde
-- possède les armes de Config.StarterWeapons.
--   name       : nom GTA de l'arme
--   label      : nom affiché dans le menu
--   category   : catégorie affichée dans le menu
--   ammo       : munitions données
--   components : (optionnel) accessoires GTA, ex. { 'COMPONENT_AT_SCOPE_MEDIUM' }
--   tint       : (optionnel) couleur de l'arme (0 à 7)
-- ---------------------------------------------------------------------------
Config.Weapons = {
    special     = { name = 'WEAPON_SPECIALCARBINE', label = 'Carabine spéciale',   category = 'Fusil d\'assaut', ammo = 300 },
    appistol    = { name = 'WEAPON_APPISTOL',       label = 'Pistolet perforant',  category = 'Pistolet',        ammo = 96 },
    ghostfair = { name = 'WEAPON_GHOSTFAIR', label = 'Ghost Fair Honey Badger', category = 'Mitraillette', ammo = 360 },
    revenant15 = { name = 'WEAPON_REVENANT15', label = 'Revenant 15', category = 'Fusil d\'assaut', ammo = 300 },
    akfemvvsblue = { name = 'WEAPON_AKFEMVVSBLUE', label = 'AKFEMVVSBLUE', category = 'Fusil d\'assaut', ammo = 300 },
    akfemvvsgreen = { name = 'WEAPON_AKFEMVVSGREEN', label = 'AKFEMVVSGREEN', category = 'Fusil d\'assaut', ammo = 300 },
    akfemvvsorange = { name = 'WEAPON_AKFEMVVSORANGE', label = 'AKFEMVVSORANGE', category = 'Fusil d\'assaut', ammo = 300 },
    akfemvvspink = { name = 'WEAPON_AKFEMVVSPINK', label = 'AKFEMVVSPINK', category = 'Fusil d\'assaut', ammo = 300 },
    akfemvvspurple = { name = 'WEAPON_AKFEMVVSPURPLE', label = 'AKFEMVVSPURPLE', category = 'Fusil d\'assaut', ammo = 300 },
    akfemvvsyellow = { name = 'WEAPON_AKFEMVVSYELLOW', label = 'AKFEMVVSYELLOW', category = 'Fusil d\'assaut', ammo = 300 },
    angel9vvsblue = { name = 'WEAPON_ANGEL9VVSBLUE', label = 'ANGEL9 BLUE', category = 'Mitraillette', ammo = 360 },
    angel9vvsgreen = { name = 'WEAPON_ANGEL9VVSGREEN', label = 'ANGEL9 GREEN', category = 'Mitraillette', ammo = 360 },
    angel9vvsorange = { name = 'WEAPON_ANGEL9VVSORANGE', label = 'ANGEL9 ORANGE', category = 'Mitraillette', ammo = 360 },
    angel9vvspink = { name = 'WEAPON_ANGEL9VVSPINK', label = 'ANGEL9 PINK', category = 'Mitraillette', ammo = 360 },
    angel9vvspurple = { name = 'WEAPON_ANGEL9VVSPURPLE', label = 'ANGEL9 PURPLE', category = 'Mitraillette', ammo = 360 },
    angel9vvsyellow = { name = 'WEAPON_ANGEL9VVSYELLOW', label = 'ANGEL9 YELLOW', category = 'Mitraillette', ammo = 360 },
    arpfemvvsblue = { name = 'WEAPON_ARPFEMVVSBLUE', label = 'ARPFEMBLUE', category = 'Fusil d\'assaut', ammo = 300 },
    arpfemvvsgreen = { name = 'WEAPON_ARPFEMVVSGREEN', label = 'ARPFEMGREEN', category = 'Fusil d\'assaut', ammo = 300 },
    arpfemvvspink = { name = 'WEAPON_ARPFEMVVSPINK', label = 'ARPFEMPINK', category = 'Fusil d\'assaut', ammo = 300 },
    arpfemvvspurple = { name = 'WEAPON_ARPFEMVVSPURPLE', label = 'ARPFEMPURPLE', category = 'Fusil d\'assaut', ammo = 300 },
    arpfemvvsred = { name = 'WEAPON_ARPFEMVVSRED', label = 'ARPFEMRED', category = 'Fusil d\'assaut', ammo = 300 },
    bfshottyblue = { name = 'WEAPON_BFSHOTTYBLUE', label = 'BFSHOTTYBLUE', category = 'Fusil à pompe', ammo = 60 },
    bfshottygreen = { name = 'WEAPON_BFSHOTTYGREEN', label = 'BFSHOTTYGREEN', category = 'Fusil à pompe', ammo = 60 },
    bfshottyorange = { name = 'WEAPON_BFSHOTTYORANGE', label = 'BFSHOTTYORANGE', category = 'Fusil à pompe', ammo = 60 },
    bfshottypink = { name = 'WEAPON_BFSHOTTYPINK', label = 'BFSHOTTYPINK', category = 'Fusil à pompe', ammo = 60 },
    bfshottypurple = { name = 'WEAPON_BFSHOTTYPURPLE', label = 'BFSHOTTYPURPLE', category = 'Fusil à pompe', ammo = 60 },
    bfshottyyellow = { name = 'WEAPON_BFSHOTTYYELLOW', label = 'BFSHOTTYYELLOW', category = 'Fusil à pompe', ammo = 60 },
    cutievvsblue = { name = 'WEAPON_CUTIEVVSBLUE', label = 'CUTIEVVSBLUE', category = 'Mitraillette', ammo = 360 },
    cutievvsorange = { name = 'WEAPON_CUTIEVVSORANGE', label = 'CUTIEVVSORANGE', category = 'Mitraillette', ammo = 360 },
    cutievvspink = { name = 'WEAPON_CUTIEVVSPINK', label = 'CUTIEVVSPINK', category = 'Mitraillette', ammo = 360 },
    mtzfemblue = { name = 'WEAPON_MTZFEMBLUE', label = 'MTZFEMBLUE', category = 'Fusil d\'assaut', ammo = 300 },
    mtzfemgreen = { name = 'WEAPON_MTZFEMGREEN', label = 'MTZFEMGREEN', category = 'Fusil d\'assaut', ammo = 300 },
    mtzfemorange = { name = 'WEAPON_MTZFEMORANGE', label = 'MTZFEMORANGE', category = 'Fusil d\'assaut', ammo = 300 },
    mtzfempink = { name = 'WEAPON_MTZFEMPINK', label = 'MTZFEMPINK', category = 'Fusil d\'assaut', ammo = 300 },
    mtzfempurple = { name = 'WEAPON_MTZFEMPURPLE', label = 'MTZFEMPURPLE', category = 'Fusil d\'assaut', ammo = 300 },
    queenbee16blue = { name = 'WEAPON_QUEENBEE16BLUE', label = 'QUEENBEE16 BLUE', category = 'Fusil d\'assaut', ammo = 300 },
    queenbee16green = { name = 'WEAPON_QUEENBEE16GREEN', label = 'QUEENBEE16 GREEN', category = 'Fusil d\'assaut', ammo = 300 },
    queenbee16honey = { name = 'WEAPON_QUEENBEE16HONEY', label = 'QUEENBEE16 HONEY', category = 'Fusil d\'assaut', ammo = 300 },
    queenbee16pink = { name = 'WEAPON_QUEENBEE16PINK', label = 'QUEENBEE16 PINK', category = 'Fusil d\'assaut', ammo = 300 },
    queenbee16purple = { name = 'WEAPON_QUEENBEE16PURPLE', label = 'QUEENBEE16 PURPLE', category = 'Fusil d\'assaut', ammo = 300 },
    queenbee16white = { name = 'WEAPON_QUEENBEE16WHITE', label = 'QUEENBEE16 WHITE', category = 'Fusil d\'assaut', ammo = 300 },
    queenbee16yellow = { name = 'WEAPON_QUEENBEE16YELLOW', label = 'QUEENBEE16 YELLOW', category = 'Fusil d\'assaut', ammo = 300 },
    vvsmpxqblue = { name = 'WEAPON_VVSMPXQBLUE', label = 'MPXQUEEN BLUE', category = 'Fusil d\'assaut', ammo = 300 },
    vvsmpxqgreen = { name = 'WEAPON_VVSMPXQGREEN', label = 'MPXQUEEN GREEN', category = 'Fusil d\'assaut', ammo = 300 },
    vvsmpxqorange = { name = 'WEAPON_VVSMPXQORANGE', label = 'MPXQUEEN ORANGE', category = 'Fusil d\'assaut', ammo = 300 },
    vvsmpxqpink = { name = 'WEAPON_VVSMPXQPINK', label = 'MPXQUEEN PINK', category = 'Fusil d\'assaut', ammo = 300 },
    vvsmpxqpurple = { name = 'WEAPON_VVSMPXQPURPLE', label = 'MPXQUEEN PURPLE', category = 'Fusil d\'assaut', ammo = 300 },
    vvsmpxqrose = { name = 'WEAPON_VVSMPXQROSE', label = 'MPXQUEEN ROSE', category = 'Fusil d\'assaut', ammo = 300 },
    vvsmpxqyellow = { name = 'WEAPON_VVSMPXQYELLOW', label = 'MPXQUEEN YELLOW', category = 'Fusil d\'assaut', ammo = 300 },
    scarh = { name = 'WEAPON_SCARH', label = 'SCAR-H', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '8469f6df31811840' },
    dbcarrot = { name = 'WEAPON_DBCARROT', label = 'DB Carrot', category = 'Fusil à pompe', ammo = 60, thumbVersion = 'c94c79e5e57665c5' },
    rrc3_achromic = { name = 'WEAPON_RRC3_ACHROMIC', label = 'RRC3 Achromic', category = 'Mitraillette', ammo = 360, thumbVersion = '0fb3a9508b99534f' },
    wolfrifle = { name = 'WEAPON_WOLFRIFLE', label = 'Wolf Rifle', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '95aaacdbe2494bd3' },
    winterdrumred = { name = 'WEAPON_WINTERDRUMRED', label = 'Winter Drum Rouge', category = 'Fusil à pompe', ammo = 60, thumbVersion = '1f2c24e1a532531c' },
    pmp9 = { name = 'WEAPON_PMP9', label = 'Pink B&T Mp9', category = 'Mitraillette', ammo = 360, thumbVersion = '1c15620eb5a7a4b2' },
    pm4a1 = { name = 'WEAPON_PM4A1', label = 'Pink Colt M4A1', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = 'a4b563ad41725cb1' },
    pm4 = { name = 'WEAPON_PM4', label = 'Pink M4 Sandsm', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '58f8db32b134eb1b' },
    fmicrodraco = { name = 'WEAPON_FMICRODRACO', label = 'Pink Microdraco', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '7c5a30b337fa0ddc' },
    pmk14 = { name = 'WEAPON_PMK14', label = 'Pink Mk14', category = 'Précision', ammo = 60, thumbVersion = 'ab26ac1b6f082b60' },
    pmk181 = { name = 'WEAPON_PMK181', label = 'Pink Mk18 M1', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '3d1be43e29da01cb' },
    pscar = { name = 'WEAPON_PSCAR', label = 'Pink Scar-H', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = 'fd4633fe51fbf20e' },
    spas12 = { name = 'WEAPON_SPAS12', label = 'Pink Spas-12', category = 'Fusil à pompe', ammo = 60, thumbVersion = '2fe392dab4a27983' },
    akv9 = { name = 'WEAPON_AKV9', label = 'Akv9 Vvs', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '2cb1a16669ed5e2e' },
    augvvsblack = { name = 'WEAPON_AUGVVSBLACK', label = 'Aug Black Vvs', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '71723e6bac789e7a' },
    augvvsblue = { name = 'WEAPON_AUGVVSBLUE', label = 'Aug Pink Vvs', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = 'cdf7edb7992e8922' },
    augvvsblue2 = { name = 'WEAPON_AUGVVSBLUE2', label = 'Aug Light Blue Vvs', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '42dc215d7e503f28' },
    augvvsgold = { name = 'WEAPON_AUGVVSGOLD', label = 'Aug Gold Vvs', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '1cb692a79402382f' },
    augvvsgreen = { name = 'WEAPON_AUGVVSGREEN', label = 'Aug Green Vvs', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '251a965e5d7518c7' },
    augvvsorange = { name = 'WEAPON_AUGVVSORANGE', label = 'augvvsorange', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = 'eb2e3e3bdeed8f61' },
    augvvspink = { name = 'WEAPON_AUGVVSPINK', label = 'Aug Pink Vvs', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '9bffe99037d5c398' },
    augvvsplat = { name = 'WEAPON_AUGVVSPLAT', label = 'Aug Platinum Vvs', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '5c576b133ddaa509' },
    augvvspurple = { name = 'WEAPON_AUGVVSPURPLE', label = 'Aug Purple Vvs', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = 'd7fb8f1c2da0dd8e' },
    augvvsred = { name = 'WEAPON_AUGVVSRED', label = 'Aug Red Vvs', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = 'e97be48d4129e937' },
    augvvsrose = { name = 'WEAPON_AUGVVSROSE', label = 'Aug Rosegold Vvs', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '3c2bf4a334603cbb' },
    blackarp = { name = 'WEAPON_BLACKARP', label = 'Arp Drum Black Vvs', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = 'a6bf73ce47ad6457' },
    blue2arp = { name = 'WEAPON_BLUE2ARP', label = 'Arp Blue2 Vvs', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '05daf6fb130b8557' },
    bluearp = { name = 'WEAPON_BLUEARP', label = 'Arp Drum Blue Vvs', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = 'a968ecae0a1bd552' },
    cx9_smg = { name = 'WEAPON_CX9_SMG', label = 'Cx9 Vvs Gold', category = 'Mitraillette', ammo = 360, thumbVersion = '6961d6fc60bcfdeb' },
    dracovvsblack = { name = 'WEAPON_DRACOVVSBLACK', label = 'Draco Black Vvs', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '3a123893e010c11b' },
    dracovvsblue = { name = 'WEAPON_DRACOVVSBLUE', label = 'Draco Blue Vvs', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '3333d29b5769660a' },
    dracovvsblue2 = { name = 'WEAPON_DRACOVVSBLUE2', label = 'Draco Blue2 Vvs', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '39c36f488e4683d0' },
    dracovvsgold = { name = 'WEAPON_DRACOVVSGOLD', label = 'Draco Gold Vvs', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = 'e54d31e61cf420f8' },
    dracovvsgreen = { name = 'WEAPON_DRACOVVSGREEN', label = 'Draco Green Vvs', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = 'a4df0d1e17c918ac' },
    dracovvsorange = { name = 'WEAPON_DRACOVVSORANGE', label = 'Draco Orange Vvs', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '06900f79922370e2' },
    dracovvspink = { name = 'WEAPON_DRACOVVSPINK', label = 'Draco Pink Vvs', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '29cbf42b553d965d' },
    dracovvsplat = { name = 'WEAPON_DRACOVVSPLAT', label = 'Draco Platinum Vvs', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '05606bd70169aba9' },
    dracovvspurple = { name = 'WEAPON_DRACOVVSPURPLE', label = 'Draco Purple Vvs', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = 'dc408e1d715fb34a' },
    dracovvsred = { name = 'WEAPON_DRACOVVSRED', label = 'Draco Red Vvs', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '5d94c4617dd3d2c2' },
    dracovvsrose = { name = 'WEAPON_DRACOVVSROSE', label = 'Draco Rosegold Vvs', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '01cbfb60a742a822' },
    greenarp = { name = 'WEAPON_GREENARP', label = 'Arp Drum Green Vvs', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '496338fc4a3a48ed' },
    haha74u = { name = 'WEAPON_HAHA74U', label = '74U Vvs Gold', category = 'Mitraillette', ammo = 360, thumbVersion = '6a0df43d70cb6275' },
    hk33vvs = { name = 'WEAPON_HK33VVS', label = 'Hk33 Gold Vvs', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '9636d689a239f73c' },
    hk33vvsblue = { name = 'WEAPON_HK33VVSBLUE', label = 'Hk33 Blue Vvs', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '89038cbc4aef6ad6' },
    hk33vvsblue2 = { name = 'WEAPON_HK33VVSBLUE2', label = 'Hk33 Blue2 Vvs', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = 'a7b40593be17081a' },
    hk33vvsgreen = { name = 'WEAPON_HK33VVSGREEN', label = 'Hk33 Green Vvs', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '497b0ce38774a9ed' },
    hk33vvsorange = { name = 'WEAPON_HK33VVSORANGE', label = 'Hk33 Orange Vvs', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = 'db90129603233338' },
    hk33vvspink = { name = 'WEAPON_HK33VVSPINK', label = 'Hk33 Pink Vvs', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = 'a85a1b15e1313e83' },
    hk33vvspurple = { name = 'WEAPON_HK33VVSPURPLE', label = 'Hk33 Purple Vvs', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '74517e0942524f89' },
    hk33vvsred = { name = 'WEAPON_HK33VVSRED', label = 'Hk33 Red Vvs', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = 'dd3ad7228e9dff48' },
    jak12 = { name = 'WEAPON_JAK12', label = 'Jak12 Vvs', category = 'Fusil à pompe', ammo = 60, thumbVersion = 'da63670b3b6487b4' },
    m10 = { name = 'WEAPON_M10', label = 'M10 Vvs', category = 'Mitraillette', ammo = 360, thumbVersion = '1cee13bea2ec0f12' },
    mp5vvs = { name = 'WEAPON_MP5VVS', label = 'Mp5 Gold Vvs', category = 'Mitraillette', ammo = 360, thumbVersion = 'a63d1418fcd71fa2' },
    mp5vvsblack = { name = 'WEAPON_MP5VVSBLACK', label = 'Mp5 Black Vvs', category = 'Mitraillette', ammo = 360, thumbVersion = '1e6e68601efa1ce3' },
    mp5vvsblue = { name = 'WEAPON_MP5VVSBLUE', label = 'Mp5 Blue Vvs', category = 'Mitraillette', ammo = 360, thumbVersion = '7391f54c2eb975bd' },
    mp5vvsblue2 = { name = 'WEAPON_MP5VVSBLUE2', label = 'Mp5 Blue2 Vvs', category = 'Mitraillette', ammo = 360, thumbVersion = '923bef5e5318dfe9' },
    mp5vvsgreen = { name = 'WEAPON_MP5VVSGREEN', label = 'Mp5 Green Vvs', category = 'Mitraillette', ammo = 360, thumbVersion = '4be09b297d5f4d5a' },
    mp5vvspink = { name = 'WEAPON_MP5VVSPINK', label = 'Mp5 Pink Vvs', category = 'Mitraillette', ammo = 360, thumbVersion = '9b8a9f174e1d3b18' },
    mp5vvspurple = { name = 'WEAPON_MP5VVSPURPLE', label = 'Mp5 Purple Vvs', category = 'Mitraillette', ammo = 360, thumbVersion = 'bb0272a00427dd53' },
    mp5vvsred = { name = 'WEAPON_MP5VVSRED', label = 'Mp5 Red Vvs', category = 'Mitraillette', ammo = 360, thumbVersion = '296ce538593f302f' },
    mpa = { name = 'WEAPON_MPA', label = 'Mpa Vvs', category = 'Mitraillette', ammo = 360, thumbVersion = 'b1966fc2fe7a4af8' },
    mpxvvs = { name = 'WEAPON_MPXVVS', label = 'Mpx Vvs', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '3200036cd64c2de7' },
    orangearp = { name = 'WEAPON_ORANGEARP', label = 'Arp Orange Vvs', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = 'a1da905dcd59e1da' },
    pinkarp = { name = 'WEAPON_PINKARP', label = 'Arp Drum Pink Vvs', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = 'f088ef1af9c0a94f' },
    purplearp = { name = 'WEAPON_PURPLEARP', label = 'Arp Drum Purple Vvs', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '9ed308fa1e4b5f77' },
    redarp = { name = 'WEAPON_REDARP', label = 'Arp Drum Red', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = 'e7bf091d4f16cadb' },
    scorpionvvs = { name = 'WEAPON_SCORPIONVVS', label = 'Scorpion Vvs', category = 'Mitraillette', ammo = 360, thumbVersion = '21b8f0c394b04fa0' },
    skeletonarp = { name = 'WEAPON_SKELETONARP', label = 'Arp Skeleton Gold Vvs', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = 'f760fdaa1136fd7d' },
    skeletonarpblack = { name = 'WEAPON_SKELETONARPBLACK', label = 'Arp Skeleton Black Vvs', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '2c68dcddd13f6344' },
    skeletonarpblue = { name = 'WEAPON_SKELETONARPBLUE', label = 'Arp Skeleton Blue Vvs', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '3ff6cbfd203b02c7' },
    skeletonarpblue2 = { name = 'WEAPON_SKELETONARPBLUE2', label = 'Arp Skeleton Blue2 Vvs', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '282b4295a7104d60' },
    skeletonarpgreen = { name = 'WEAPON_SKELETONARPGREEN', label = 'Arp Skeleton Green Vvs', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '32dcbc3ef2aedeb2' },
    skeletonarporange = { name = 'WEAPON_SKELETONARPORANGE', label = 'Arp Skeleton Orange Vvs', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = 'ad5b40e6fd767641' },
    skeletonarppink = { name = 'WEAPON_SKELETONARPPINK', label = 'Arp Skeleton Pink Vvs', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = 'a603342d7bf63d72' },
    skeletonarppurple = { name = 'WEAPON_SKELETONARPPURPLE', label = 'Arp Skeleton Purple Vvs', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = 'edbaead7e8908c6c' },
    skeletonarpred = { name = 'WEAPON_SKELETONARPRED', label = 'Arp Skeleton Red Vvs', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = 'f36cdf875eecbe1c' },
    sos = { name = 'WEAPON_SOS', label = 'Pump Shotgun Vvs', category = 'Fusil à pompe', ammo = 60, thumbVersion = '30ead0f50107f114' },
    velvvs = { name = 'WEAPON_VELVVS', label = 'Vel46 Vvs', category = 'Mitraillette', ammo = 360, thumbVersion = 'cc6aed8fdf49ff57' },
    yellowarp = { name = 'WEAPON_YELLOWARP', label = 'Arp Drum Yellow Vvs', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = 'd64369b0c4a2aa52' },
    w223arpistol = { name = 'WEAPON_223ARPISTOL', label = '223 Ar Pistol', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = 'c018ba9e922bd689' },
    blackmicrodraco = { name = 'WEAPON_BLACKMICRODRACO', label = 'Blackmicrodraco', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '2ccb7b54f56eaacb' },
    bluearp762 = { name = 'WEAPON_BLUEARP762', label = 'Bluearp762', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = 'b874d3607b3e09b2' },
    microdraco = { name = 'WEAPON_MICRODRACO', label = 'Draco', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '85a6f21bd7e7f221' },
    wtarp = { name = 'WEAPON_WTARP', label = 'Wtarp', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = 'a87e736621027823' },
    zpap92 = { name = 'WEAPON_ZPAP92', label = 'Wood Zpap92', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '61c4270251fe088f' },
    rm3inchcustomtan = { name = 'WEAPON_RM3INCHCUSTOMTAN', label = 'Semi-3 Inch Arp Custom Tan', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = 'f603fb58d9c9ed16' },
    rm300blkcustom = { name = 'WEAPON_RM300BLKCUSTOM', label = 'Semi-300 Blk Custom', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '0141218030dbcb4c' },
    rm4incharpbinary = { name = 'WEAPON_RM4INCHARPBINARY', label = '4 Inch Arp Binary Trigger', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = 'f0c9ee63d494cc89' },
    rm4incharpblue = { name = 'WEAPON_RM4INCHARPBLUE', label = 'Semi-4 Inch Arp Blue', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = 'b2450b63e483578c' },
    rm4inchfullyarp = { name = 'WEAPON_RM4INCHFULLYARP', label = '4 Inch Arp Full Automatic', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '584c6cd242cb2ed0' },
    rm15incharpcstm = { name = 'WEAPON_RM15INCHARPCSTM', label = 'Ar15 Custom', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = 'c29fd666141cfddf' },
    rmdracopistol = { name = 'WEAPON_RMDRACOPISTOL', label = 'Semi-Draco Pistol', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = 'e994cc7fbac32325' },
    rmillegaldraco = { name = 'WEAPON_RMILLEGALDRACO', label = 'Illegal Micro Draco', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '1c0aa84d9f1b7d41' },
    rmmicrodraco = { name = 'WEAPON_RMMICRODRACO', label = 'Semi-Micro Draco', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '60a3aede548b744e' },
    rmmossberg500 = { name = 'WEAPON_RMMOSSBERG500', label = 'Mossber G-500', category = 'Fusil à pompe', ammo = 60, thumbVersion = '6ea5ab21c0be2020' },
    blackflagar = { name = 'WEAPON_BLACKFLAGAR', label = 'BlackFlagAr', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '9be4faa7f5775efd' },
    blueflagar = { name = 'WEAPON_BLUEFLAGAR', label = 'BlueFlagAr', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '36cd2fbc7d22d469' },
    greenflagar = { name = 'WEAPON_GREENFLAGAR', label = 'GreenFlagAr', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '26a9dea6f9ea1227' },
    orangeflagar = { name = 'WEAPON_ORANGEFLAGAR', label = 'OrangeFlagAr', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = 'acbed4ffd0ddfb12' },
    pinkflagar = { name = 'WEAPON_PINKFLAGAR', label = 'PinkFlagAr', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '021a8a5942c89ae9' },
    purpleflagar = { name = 'WEAPON_PURPLEFLAGAR', label = 'PurpleFlagAr', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '820f90df3c179135' },
    redflagar = { name = 'WEAPON_REDFLAGAR', label = 'RedFlagAr', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = 'd644b0f713693db7' },
    whiteflagar = { name = 'WEAPON_WHITEFLAGAR', label = 'WhiteFlagAr', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '5de3a5fcc27fe4aa' },
    yellowflagar = { name = 'WEAPON_YELLOWFLAGAR', label = 'YellowFlagAr', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '920e331ed3ac98a8' },
    bigdrakey = { name = 'WEAPON_BIGDRAKEY', label = 'Bigmamadrakey', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '62d063c72fdff4b1' },
    renzsmg = { name = 'WEAPON_RENZSMG', label = 'Bigmg', category = 'Mitrailleuse', ammo = 400, thumbVersion = '99d82f45ad518ab4' },
    hhmp40 = { name = 'WEAPON_HHMP40', label = 'Hotheadmp40', category = 'Mitraillette', ammo = 360, thumbVersion = 'ae612621083efc2e' },
    glassmp5 = { name = 'WEAPON_GLASSMP5', label = 'Renzglassmp5', category = 'Mitraillette', ammo = 360, thumbVersion = '12105e353f10000f' },
    moneyak12 = { name = 'WEAPON_MONEYAK12', label = 'Renzmoneyak12', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '66ee8ca35bb23e81' },
    rcm4 = { name = 'WEAPON_RCM4', label = 'Renzreflectm4', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '559c82de18728c85' },
    rc4incharp = { name = 'WEAPON_RC4INCHARP', label = 'Renzs4Incharp', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = 'e82e9f9406226751' },
    rcar15 = { name = 'WEAPON_RCAR15', label = 'Renzsar15', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = 'ab0fd0affcc06f7f' },
    rcberetta = { name = 'WEAPON_RCBERETTA', label = 'Renzsberetta', category = 'Mitraillette', ammo = 360, thumbVersion = 'e123ec9a852896d2' },
    rcbigak = { name = 'WEAPON_RCBIGAK', label = 'Renzsreflectak', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '9bb643a9cdd585cb' },
    rcscar = { name = 'WEAPON_RCSCAR', label = 'Renzsreflectscar', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = 'a59e097321db48c2' },
    rcscorpion = { name = 'WEAPON_RCSCORPION', label = 'Renzsreflectscorpion', category = 'Mitraillette', ammo = 360, thumbVersion = 'f8116d8244ad5166' },
    wireak74u = { name = 'WEAPON_WIREAK74U', label = 'Renzwireak74U', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '0f85d9a4e171c81a' },
    wirearp = { name = 'WEAPON_WIREARP', label = 'Renzwirearp', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = 'e053b101d499a922' },
    wireasval = { name = 'WEAPON_WIREASVAL', label = 'Renzwireasval', category = 'Mitraillette', ammo = 360, thumbVersion = '2869c36d61225731' },
    wireaug = { name = 'WEAPON_WIREAUG', label = 'Renzwireaugfixed', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '7b282468cc4d861b' },
    wiresig = { name = 'WEAPON_WIRESIG', label = 'Renzwiresig', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = 'd825e280dfc5a196' },
    akfrost = { name = 'WEAPON_AKFROST', label = 'Akfrost', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '620afe340cbf215a' },
    boneper = { name = 'WEAPON_BONEPER', label = 'Boneper', category = 'Précision', ammo = 60, thumbVersion = 'ed8da17100b91ceb' },
    candyak = { name = 'WEAPON_CANDYAK', label = 'Candyak', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '4f99f00cb2628d89' },
    m4ginger = { name = 'WEAPON_M4GINGER', label = 'M4Ginger', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '83becd006a78638f' },
    pumpkin = { name = 'WEAPON_PUMPKIN', label = 'Pumpkin Rifle', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = 'b0d6691cac656640' },
    spiderak = { name = 'WEAPON_SPIDERAK', label = 'Spiderak', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '55bde76944b246fb' },
    akbadboy = { name = 'WEAPON_AKBADBOY', label = 'Akbadboy', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = 'fa9027ecf8dc1469' },
    akbombon = { name = 'WEAPON_AKBOMBON', label = 'Akbombon', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '80e3948e2f11beed' },
    akcupid = { name = 'WEAPON_AKCUPID', label = 'Akcupid', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = 'ba8bd1cf3287197c' },
    aklovenote = { name = 'WEAPON_AKLOVENOTE', label = 'Aklovenote', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '4229c80e531003f7' },
    aklover = { name = 'WEAPON_AKLOVER', label = 'Aklover', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '929280458579fef0' },
    m4lover = { name = 'WEAPON_M4LOVER', label = 'M4Lover', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '9aa98c469e0bae33' },
    m4rose = { name = 'WEAPON_M4ROSE', label = 'M4Rose', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = 'd8c9f2de125f4301' },
    rose = { name = 'WEAPON_ROSE', label = 'Rose', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '65ca243430ff5efa' },
    akpaj = { name = 'WEAPON_AKPAJ', label = 'Akpaj', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = 'cd9f1b392ea68f47' },
    bullpaj = { name = 'WEAPON_BULLPAJ', label = 'Bullpaj', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '8c76141592f299c9' },
    shotpaj = { name = 'WEAPON_SHOTPAJ', label = 'Shotpaj', category = 'Fusil à pompe', ammo = 60, thumbVersion = 'd4d0e775d2f74c27' },
    smgpaj = { name = 'WEAPON_SMGPAJ', label = 'Smgpaj', category = 'Mitraillette', ammo = 360, thumbVersion = 'b70d98dc622aa2c9' },
    waterpump = { name = 'WEAPON_WATERPUMP', label = 'waterpump', category = 'Fusil à pompe', ammo = 60, thumbVersion = '53c44310012aabcd' },
    watershotgun = { name = 'WEAPON_WATERSHOTGUN', label = 'watershotgun', category = 'Fusil à pompe', ammo = 60, thumbVersion = '453cd4baadcf1488' },
    watersmg = { name = 'WEAPON_WATERSMG', label = 'watersmg', category = 'Mitraillette', ammo = 360, thumbVersion = 'a69c2e9ed035c9db' },
    sunak = { name = 'WEAPON_SUNAK', label = 'sunak', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '7cb6cbd8af337842' },
    sunchaser = { name = 'WEAPON_SUNCHASER', label = 'sunchaser', category = 'Fusil à pompe', ammo = 60, thumbVersion = '4d6f076b12a8cce5' },
    sunsmg = { name = 'WEAPON_SUNSMG', label = 'sunsmg', category = 'Mitraillette', ammo = 360, thumbVersion = 'dac3b911fa39614f' },
    an94 = { name = 'WEAPON_AN94', label = 'An-94', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '16666026d3e8d9bc' },
    asval = { name = 'WEAPON_ASVAL', label = 'Asval4', category = 'Mitraillette', ammo = 360, thumbVersion = '279c726f3432bdc9' },
    bizon = { name = 'WEAPON_BIZON', label = 'Bizon4', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '6a8fc49e94c76795' },
    dragunov = { name = 'WEAPON_DRAGUNOV', label = 'Dragunov4', category = 'Précision', ammo = 60, thumbVersion = '2e3c9aaa31c34151' },
    famas = { name = 'WEAPON_FAMAS', label = 'Famas4', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '80a3faf5f3fc466e' },
    resonant = { name = 'WEAPON_RESONANT', label = 'Resonant4', category = 'Fusil d\'assaut', ammo = 300, thumbVersion = '0ebc6efd6aff95b9' },
    sunchasereaster = { name = 'WEAPON_SUNCHASEREASTER', label = 'Pompepaque', category = 'Fusil à pompe', ammo = 60, thumbVersion = 'e25c8320abe0b449' },
}

-- Armes que tout le monde possède dès le départ (identifiants de Config.Weapons)
Config.StarterWeapons = { 'special', 'appistol' }

-- Choix par défaut si le joueur ne choisit rien
Config.DefaultSelection = { 'special', 'appistol' }

-- Nombre d'armes à choisir et gilet pare-balles donné avec
Config.SelectionCount = 2

-- Changement d'arme : la roue de GTA est désactivée. Les touches 1, 2...
-- sortent l'arme choisie en 1re, 2e... position (modifiable par chaque joueur
-- dans Paramètres > Raccourcis clavier > FiveM).
Config.WeaponSlots = 2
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
    -- vide entre setMode et la prochaine apparition, fenêtre non mesurée en jeu.
    requireLoadout = true,
    -- Par motif : 'refuser' annule le dégât, 'journal' le laisse passer et
    -- l'écrit dans le journal des touches sous « journal-<motif> ». Seul
    -- arme-hors-loadout annule par défaut (refus déjà mesuré en production) ;
    -- les autres motifs attendent une mesure en jeu (chantiers C1 et C6).
    actions = {
        ['tireur-mort'] = 'journal',
        ['distance'] = 'journal',
        ['loadout-inconnu'] = 'journal',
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
--   annulé (armes, tâches, effets, tirs). Ses propres actions passent. Pour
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
