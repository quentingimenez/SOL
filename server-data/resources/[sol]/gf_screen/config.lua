-- =============================================================================
--  gf_screen - CONFIGURATION (shared_script, Lua 5.4)
--  Valeurs lues aussi bien par le serveur (durée, limite de réception) que par
--  le client (paramètres de capture). Aucune autre globale que Config ici.
-- =============================================================================

Config = {}

-- Largeur en pixels (hauteur proportionnelle), images/s et débit VP8 en bits/s.
-- Ultra reprend le budget vidéo de la killcam 720p. Haute garde la même cadence
-- et réserve 30 % de marge. Ultra descend vers Haute si le transfert ralentit.
Config.Presets = {
    basse   = { width = 640,  fps = 15, bitrate = 500000 },
    moyenne = { width = 960,  fps = 24, bitrate = 1000000 },
    haute   = { width = 1280, fps = 30, bitrate = 1400000 },
    ultra   = { width = 1280, fps = 30, bitrate = 2000000 },
}
Config.DefaultPreset = 'haute'

-- ADR 0024. Un tiers du quota de fragments, plafonné à 200 fragments/s.
-- La killcam se réserve déjà 60 % de la limite commune (gf_killcam/debit.lua).
Config.FragmentBytes = 2047
Config.UploadBps = 200 * Config.FragmentBytes
Config.ForwardBps = 1500000

-- À 30 i/s, trois images forment 100 ms de direct. La fenêtre en vol peut
-- contenir 320 ms au débit maximal, y compris les clés plus volumineuses.
Config.Batch = 3
Config.MaxInFlight = 64
Config.EnvelopeBytes = 512 -- nom de l'événement, MessagePack, métadonnées et horodatages
Config.MaxFrameBytes = Config.MaxInFlight * Config.FragmentBytes - Config.EnvelopeBytes
Config.MaxFrameChars = (Config.MaxFrameBytes // 3) * 4 -- uniquement pour la page NUI
Config.MaxWaitMs = 320 -- au-delà, abandon du lot local et reprise sur une clé
Config.DrainMs = 2000 -- délai de garde des lots sans accusé après fermeture

-- Durée maximale d'un visionnage, en secondes (10 minutes).
Config.MaxSeconds = 600
