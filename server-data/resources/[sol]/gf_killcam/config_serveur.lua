-- gf_killcam : réglages chargés uniquement par le serveur, après config.lua.
-- Durée du clip vidéo demandé au tueur (en secondes). Bornée à 3..12 par le serveur.
Config.ReplaySeconds = 8

-- Débit de relais et conservation en mémoire pour les administrateurs.
Config.Video.ForwardBps = 786432
Config.Video.KeepMs = 10 * 60 * 1000
Config.Video.MaxClips = 100
Config.Video.MaxStoreBytes = 160 * 1024 * 1024
