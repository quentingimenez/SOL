-- gf_vehicles : réglages chargés uniquement par le serveur, après config.lua.
-- Custom du véhicule de base tant qu'aucun admin n'en a enregistré une :
-- noir intégral (carrosserie, nacré, jantes, vitres).
Config.DefaultCustom = {
    paintType = 0,
    primary = { r = 0, g = 0, b = 0 },
    secondary = { r = 0, g = 0, b = 0 },
    pearl = 0,
    wheelColor = 0,
    windowTint = 1,
    mods = {},
}

-- Fichier où le véhicule de base et les customs sont enregistrés (dans la ressource)
-- Format : { baseVersion = 2, base = modèle, customs = { [modèle] = { ...propriétés... } } }.
-- Plus tard : un véhicule et une custom par joueur et par mode.
Config.CustomFile = 'custom/custom.json'
