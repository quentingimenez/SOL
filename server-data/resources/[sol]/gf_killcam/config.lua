-- =============================================================================
--  gf_killcam - CONFIGURATION partagée (client et serveur)
--  Durées en millisecondes, sauf ReplaySeconds (secondes). Débits en octets par
--  seconde. Tailles de morceaux en caractères base64.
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
    -- Morceaux : taille maximale d'un morceau, nombre maximal, plafond du clip.
    PartChars = 131072,             -- caractères base64 par morceau (128 Ki)
    MaxParts = 48,                  -- donc clip de 6 Mi caractères au plus
    MaxClipChars = 6 * 1024 * 1024,
    -- Débits des transferts latents, en octets par seconde. UploadBps est un PLAFOND : le
    -- serveur demande au tueur un débit calculé d'après la limite d'envoi de FXServer
    -- (rateLimiter_latentEventFlood_rate, 600 dans server.cfg, soit 682333 o/s), sans jamais
    -- dépasser ce plafond (debit.lua). Le tueur n'envoie jamais plus vite que le débit annoncé.
    -- Mesure dans un vrai Chromium (VP8 720p à 2 Mbit/s, scène très agitée) : clip de 8 s de
    -- 3,09 Mo, soit 4,12 M caractères en 32 morceaux, à environ 7,7 s à 682333 o/s.
    UploadBps = 700000,             -- plafond, tueur vers serveur (2e argument de TriggerLatentServerEvent)
    ForwardBps = 786432,            -- serveur vers victime ou admin
    -- Délai maximal pour recevoir tout le clip du tueur, depuis le kill : ≈ 7,7 s dans le cas
    -- agité mesuré, cas typique (≈ 2 Mo) ≈ 5 s à 682333 o/s.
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
    MaxStoreChars = 160 * 1024 * 1024, -- plafond mémoire total (caractères), le plus ancien part d'abord
}
