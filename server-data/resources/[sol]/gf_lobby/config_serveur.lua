-- gf_lobby : réglages chargés uniquement par le serveur, après config.lua.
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
Config.Party = {
  maxSize = 10,
  inviteTimeout = 30, -- secondes
  inviteCooldown = 2, -- secondes entre deux invitations
  modeCooldown = 1,   -- secondes entre deux changements de mode
}

-- File par escouade pour les modes en équipe : le chef inscrit l'escouade, le
-- compteur est visible par tous et chaque match demande une nouvelle inscription ;
-- une escouade part entière, jamais coupée pour le seuil ou le plafond.
Config.Matchmaking = {
  readySeconds = 10, -- zéro désactive la confirmation et conserve le lancement direct
  voteSeconds = 10,
  attackMin = 20, -- seuil de lancement (montée jusqu'à 2 équipes de 15)
  dominationMin = 12, dominationMax = 20,
  attackMax = 30, -- plafond par partie, la file peut contenir plus de joueurs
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
    description = 'Chacun pour soi dans une zone de rayon fixe.',
    icon = 'zone',
    resource = 'gf_redzone',
    minPlayers = 1,
    placeholder = false,
  },
  {
    id = 'domination', label = 'Domination', short = 'DOMINATION',
    description = 'Capture A, B et C. Première équipe à 200 points.',
    icon = 'target', resource = 'gf_domination', minPlayers = 1, placeholder = false,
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
