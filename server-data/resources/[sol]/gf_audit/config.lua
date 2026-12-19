-- Ces seuils sont des valeurs de départ choisies, non mesurées. Aucune sanction
-- n'est appliquée tant que le taux de fausses alertes n'a pas été mesuré
-- (chantier C3) : ils ne changent aucune règle de jeu.

Config = Config or {}

Config.Audit = {
    enabled = true,
    intervalleMs = 1000,
    fenetreMortMs = 3000,
    graceMs = 3000,
    tolerance = 2,
    vieMax = 200,
    armureMax = 100,
    signalementVieMs = 60000,
    modes = { attack = true, redzone = true },
}

-- Seuils d'observation, jamais utilisés pour modifier les dégâts.
Config.Audit.visee = {
    fenetreMs = 20000, tetes = 8, victimes = 3, intervalleMs = 100,
    correlationMs = 2000, signalementMs = 60000,
}

-- Déplacements impossibles (position.lua) : journal seulement, jamais de retour
-- en arrière. Distances à plat, en mètres ; vitesses en mètres par seconde.
Config.Audit.position = {
    enabled = true,
    -- À pied : un sprint fait environ 7 m/s. La réserve absorbe chutes, élans et
    -- relevés en retard : un saut de plus de 72 m entre deux relevés est signalé.
    vitessePied = 12.0,
    reservePied = 60.0,
    vitesseMontee = 8.0,
    reserveMontee = 40.0,
    -- En véhicule : la voiture la plus rapide du dépôt (keyhawk, 330 dans
    -- handling.meta) roule à 113 m/s environ, 121 au plus. Un saut de plus de
    -- 240 m entre deux relevés est signalé.
    vitesseVehicule = 140.0,
    reserveVehicule = 100.0,
    transitionVehiculeMs = 4000,  -- après la sortie, le joueur garde son élan
    -- Apparition, téléportation admin : le client a ce temps pour se déplacer
    -- (fondu, chargement du modèle), puis une courte grâce pour se caler au sol.
    attenteSautMs = 20000,
    graceMs = 3000,
    silenceMs = 1500,             -- réseau coupé au-delà : le relevé est sauté
    signalementMs = 10000,        -- au plus un signalement par joueur sur cette durée
}
