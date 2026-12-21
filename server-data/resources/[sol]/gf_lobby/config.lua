Config = {}

Config.PedModels = {
  male = 'mp_m_freemode_01',
  female = 'mp_f_freemode_01',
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
