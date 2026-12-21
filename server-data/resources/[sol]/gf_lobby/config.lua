Config = {}

Config.ServerName = 'SOL PVP'
Config.DefaultMode = 'attack'
Config.BucketBase = 1000
Config.RequestCooldownMs = 500 -- cadence minimale des lectures NUI (state, joueurs)
Config.QueueBroadcastMs = 500 -- au plus une diffusion de la file à tout le lobby par intervalle
-- Personnages en base (ADR 0017). Délais choisis, pas mesurés : une lecture par
-- clé primaire répond en quelques ms quand la base va bien.
Config.CharacterStore = {
  legacyFile = 'data/characters.json', -- ancien fichier : lu pour l'import, jamais écrit
  queryTimeoutMs = 5000,   -- sans réponse : lecture = personnage provisoire ; écriture = non enregistrée
  retryMs = 5000,          -- entre deux essais de lecture (une écriture n'est pas rejouée)
  importTimeoutMs = 30000, -- par lot d'import
  importRetryMs = 60000,   -- entre deux essais d'import
  importChunk = 100,       -- personnages par lot d'import
  maxBytes = 16384,        -- taille maximale d'un personnage enregistré
}
Config.PedModels = {
  male = 'mp_m_freemode_01',
  female = 'mp_f_freemode_01',
}

Config.Party = {
  maxSize = 10,
  inviteTimeout = 30, -- secondes
  inviteCooldown = 2, -- secondes entre deux invitations
  modeCooldown = 1,   -- secondes entre deux changements de mode
}

Config.Character = {
  nameMin = 3,
  nameMax = 20,
  skins = 5,
  -- Apparence avancée : plafonds appliqués côté client et côté serveur.
  maxTattoos = 24,
  maxTattoosPerZone = 4,
  -- Personnage provisoire quand la base ne répond pas : jamais enregistré.
  temporary = { gender = 'male', seed = 1337, skin = 0 },
}

-- File par escouade pour les modes 20-30 : le chef inscrit l'escouade, le
-- compteur est visible par tous et chaque match demande une nouvelle inscription ;
-- une escouade part entière, jamais coupée pour le seuil ou le plafond.
Config.Matchmaking = {
  readySeconds = 10, -- zéro désactive la confirmation et conserve le lancement direct
  voteSeconds = 10,
  attackMin = 20, -- seuil de lancement (montée jusqu'à 2 équipes de 15)
  attackMax = 30, -- plafond d'inscription, configuration documentaire
}

-- Scène du lobby et de la création : les personnages sont alignés face à la
-- caméra, dans le vide (rien de la map entre la caméra et l'image de fond).
-- `z` est l'altitude de la racine du ped. La hauteur du regard n'est pas
-- réglable : elle est calculée pour poser les pieds sur la ligne de sol de
-- l'image de fond (client.lua).
Config.Stage = {
  x = 0.0,
  y = 0.0,
  z = 1000.0,
  heading = 0.0,
  spacing = 1.45,
  -- Météo de la scène uniquement. Le client gf_core maintient midi partout.
  light = { weather = 'EXTRASUNNY' },
  camera = {
    baseDistance = 4.4,
    distancePerMember = 0.95,
    height = 1.52,
    fov = 42.0,
    -- Plan de création : corps entier, au milieu de l'écran (la page y centre son badge).
    creatorDistance = 4.2,
    creatorOffset = 0.0,
    creatorFov = 40.0,
    creatorHeight = 1.45,
    creatorLookOffset = 0.0,
  },
}

-- Catalogue NUI. `resource` permet de verifier la disponibilite cote serveur.
Config.Modes = {
  {
    id = 'attack',
    label = 'Attaque de zone',
    short = 'ATTAQUE',
    description = 'Deux équipes, la dernière en vie remporte la manche.',
    icon = 'target',
    resource = 'gf_attack',
    minPlayers = 1, -- recherche serveur : pas de condition sur l'escouade
    placeholder = false,
  },
  {
    id = 'redzone',
    label = 'Redzone',
    short = 'REDZONE',
    description = 'Chacun pour soi dans une zone qui se referme.',
    icon = 'zone',
    resource = 'gf_redzone',
    minPlayers = 1,
    placeholder = false,
  },
  {
    id = 'gungame',
    label = 'Gun Game',
    short = 'GUN GAME',
    description = 'Chaque élimination fait passer à l’arme suivante.',
    icon = 'weapon',
    resource = nil,
    placeholder = true,
  },
  {
    id = 'tdm',
    label = 'Team Deathmatch',
    short = 'TDM',
    description = 'Affrontement en équipes sur une map dédiée.',
    icon = 'team',
    resource = nil,
    placeholder = true,
  },
}
