-- =============================================================================
--  gf_killcam - CONFIGURATION partagée (client et serveur)
--  Durées en millisecondes, sauf ReplaySeconds (secondes). Débits en octets par
--  seconde. Tailles de vidéo en octets WebM.
-- =============================================================================

Config = {}

-- Active ou désactive complètement la killcam.
Config.Enabled = true

-- Durée du clip vidéo demandé au tueur (en secondes). Bornée à 3..12 par le serveur.
Config.ReplaySeconds = 8

-- Modes de jeu dans lesquels la killcam est active.
-- La clé doit correspondre à LocalPlayer.state.gf_mode côté client.
Config.Modes = {
    attack = true,   -- Attaque : mode principal de prise de zone
    redzone = true,  -- Redzone : chacun pour soi autour d'une zone fixe
}

-- =============================================================================
--  Killcam vidéo : la victime revoit la vraie vidéo de l'écran de son tueur.
--  Le tueur encode en continu l'anneau de ses dernières secondes ; au kill, le
--  serveur lui demande le clip, qu'il envoie par morceaux et que le serveur
--  relaie à la victime. Si la vidéo n'arrive pas à temps, il n'y a pas de
--  killcam de repli : la victime réapparaît normalement.
-- =============================================================================
Config.Video = {
    -- Coupée : aucun ticket, aucune capture, aucune attente de la victime.
    Enabled = true,
    -- Capture : résolution, images par seconde et débit visé de l'encodeur (720p).
    Width = 1280,
    Height = 720,
    Fps = 30,
    Bitrate = 2000000,              -- bit/s (≈ 2 Mo pour 8 s)
    -- Anneau conservé par la page (dernières secondes).
    RingMs = 30000,
    -- Intervalle entre deux demandes de l'heure du serveur (horloge incrustée).
    ClockMs = 60000,
    -- Même quantité de vidéo utile qu'avec 6 Mio de texte base64.
    PartBytes = 131072,            -- 128 Kio par événement latent
    MaxParts = 36,
    MaxClipBytes = 36 * 131072,    -- 4,5 Mio de WebM
    -- Le serveur adapte le débit à rateLimiter_latentEventFlood_rate. À 600
    -- fragments/s, il demande 682333 o/s. La marge laisse circuler le direct F10.
    UploadBps = 700000,            -- plafond du tueur vers le serveur
    ForwardBps = 786432,           -- serveur vers victime ou admin
    -- 2 Mo prennent environ 3,75 s, marges de 50 ms comprises. Le clip
    -- maximal occupe 36 morceaux, soit 8,75 s hors latence et retransmissions.
    WaitMs = 12000,
    -- Non lu depuis la v2 : la victime n'est plus libérée à la fin du clip mais à la fin de
    -- son visionnage (MaxWatchMs). Réglage conservé, à retirer avec une PR dédiée.
    EndMarginMs = 3000,
    -- Visionnage de la victime : la killcam reste ouverte tant qu'elle la regarde, au plus
    -- MaxWatchMs après le premier message (Échap, Passer ou la sélection suivante ferment plus tôt).
    MaxWatchMs = 30000,
    -- Conservation en RAM, pour les admins uniquement.
    KeepMs = 10 * 60 * 1000,        -- dix minutes, puis effacement
    MaxClips = 100,                 -- au-delà, le plus ancien est effacé
    MaxStoreBytes = 160 * 1024 * 1024, -- budget vidéo en RAM, archives les plus anciennes évincées en premier
}
