-- =============================================================================
--  gf_pass - CONFIGURATION
--  Pass de combat v1 (ADR 0014) : XP par action, paliers, piste premium et
--  récompenses. Lu par regles.lua et server.lua ; testé par
--  tests/lua/pass_regles_test.lua.
-- =============================================================================

Config = Config or {}

Config.Pass = {
    -- XP accordée par action (serveur gf_pass, écoute gf:modeKill / gf:matchEnded).
    XP = { kill = 10, played = 25, win = 100 },
    -- Seuil cumulé du palier n : somme pour i = 1..n de base + (i - 1) * croissance.
    -- 30 paliers, total 11 100 XP (décision ADR 0014).
    Paliers = { nombre = 30, base = 80, croissance = 20 },
    -- Prix de la piste premium, en trèfles (monnaie gagnée en jeu).
    Premium = { prix = 5000 },
    -- Récompenses, une par palier et par piste. `piste` : 'free' ou 'premium'.
    -- `kind` : 'trefles' (id = 'trefles', qty = montant), 'arme' (id dans le
    -- catalogue gf_core Config.Weapons, remise au casier), 'vehicule' (id dans
    -- gf_vehicles Config.Vehicles, remise au garage). `gta` (armes seulement) :
    -- nom GTA du même catalogue, clé de la photo gf_thumbs (testé par
    -- tests/lua/pass_regles_test.lua).
    Rewards = {
        -- piste gratuite
        { niveau = 1, piste = 'free', kind = 'trefles', id = 'trefles', qty = 100, label = '100 trèfles' },
        { niveau = 2, piste = 'free', kind = 'trefles', id = 'trefles', qty = 150, label = '150 trèfles' },
        { niveau = 3, piste = 'free', kind = 'trefles', id = 'trefles', qty = 150, label = '150 trèfles' },
        { niveau = 4, piste = 'free', kind = 'arme', id = 'scarh', gta = 'WEAPON_SCARH', qty = 1, label = 'SCAR-H' },
        { niveau = 5, piste = 'free', kind = 'trefles', id = 'trefles', qty = 200, label = '200 trèfles' },
        { niveau = 6, piste = 'free', kind = 'trefles', id = 'trefles', qty = 200, label = '200 trèfles' },
        { niveau = 7, piste = 'free', kind = 'trefles', id = 'trefles', qty = 250, label = '250 trèfles' },
        { niveau = 9, piste = 'free', kind = 'trefles', id = 'trefles', qty = 250, label = '250 trèfles' },
        { niveau = 10, piste = 'free', kind = 'trefles', id = 'trefles', qty = 300, label = '300 trèfles' },
        { niveau = 11, piste = 'free', kind = 'trefles', id = 'trefles', qty = 300, label = '300 trèfles' },
        { niveau = 12, piste = 'free', kind = 'trefles', id = 'trefles', qty = 350, label = '350 trèfles' },
        { niveau = 13, piste = 'free', kind = 'trefles', id = 'trefles', qty = 350, label = '350 trèfles' },
        { niveau = 14, piste = 'free', kind = 'arme', id = 'jak12', gta = 'WEAPON_JAK12', qty = 1, label = 'Jak12 Vvs' },
        { niveau = 15, piste = 'free', kind = 'trefles', id = 'trefles', qty = 400, label = '400 trèfles' },
        { niveau = 16, piste = 'free', kind = 'trefles', id = 'trefles', qty = 400, label = '400 trèfles' },
        { niveau = 17, piste = 'free', kind = 'trefles', id = 'trefles', qty = 450, label = '450 trèfles' },
        { niveau = 18, piste = 'free', kind = 'trefles', id = 'trefles', qty = 450, label = '450 trèfles' },
        { niveau = 19, piste = 'free', kind = 'trefles', id = 'trefles', qty = 500, label = '500 trèfles' },
        { niveau = 20, piste = 'free', kind = 'vehicule', id = 'keyhawk', qty = 1, label = 'Jeep Trackhawk' },
        { niveau = 21, piste = 'free', kind = 'trefles', id = 'trefles', qty = 500, label = '500 trèfles' },
        { niveau = 22, piste = 'free', kind = 'trefles', id = 'trefles', qty = 550, label = '550 trèfles' },
        { niveau = 23, piste = 'free', kind = 'trefles', id = 'trefles', qty = 550, label = '550 trèfles' },
        { niveau = 24, piste = 'free', kind = 'arme', id = 'mp5vvs', gta = 'WEAPON_MP5VVS', qty = 1, label = 'Mp5 Gold Vvs' },
        { niveau = 25, piste = 'free', kind = 'trefles', id = 'trefles', qty = 600, label = '600 trèfles' },
        { niveau = 26, piste = 'free', kind = 'trefles', id = 'trefles', qty = 600, label = '600 trèfles' },
        { niveau = 27, piste = 'free', kind = 'trefles', id = 'trefles', qty = 650, label = '650 trèfles' },
        { niveau = 28, piste = 'free', kind = 'trefles', id = 'trefles', qty = 650, label = '650 trèfles' },
        { niveau = 29, piste = 'free', kind = 'trefles', id = 'trefles', qty = 700, label = '700 trèfles' },
        { niveau = 30, piste = 'free', kind = 'trefles', id = 'trefles', qty = 1500, label = '1500 trèfles' },
        -- piste premium (plus généreuse)
        { niveau = 1, piste = 'premium', kind = 'trefles', id = 'trefles', qty = 200, label = '200 trèfles' },
        { niveau = 2, piste = 'premium', kind = 'trefles', id = 'trefles', qty = 250, label = '250 trèfles' },
        { niveau = 3, piste = 'premium', kind = 'trefles', id = 'trefles', qty = 300, label = '300 trèfles' },
        { niveau = 4, piste = 'premium', kind = 'arme', id = 'rrc3_achromic', gta = 'WEAPON_RRC3_ACHROMIC', qty = 1, label = 'RRC3 Achromic' },
        { niveau = 5, piste = 'premium', kind = 'trefles', id = 'trefles', qty = 300, label = '300 trèfles' },
        { niveau = 6, piste = 'premium', kind = 'trefles', id = 'trefles', qty = 350, label = '350 trèfles' },
        { niveau = 7, piste = 'premium', kind = 'trefles', id = 'trefles', qty = 400, label = '400 trèfles' },
        { niveau = 8, piste = 'premium', kind = 'arme', id = 'winterdrumred', gta = 'WEAPON_WINTERDRUMRED', qty = 1, label = 'Winter Drum Rouge' },
        { niveau = 9, piste = 'premium', kind = 'trefles', id = 'trefles', qty = 400, label = '400 trèfles' },
        { niveau = 10, piste = 'premium', kind = 'trefles', id = 'trefles', qty = 450, label = '450 trèfles' },
        { niveau = 11, piste = 'premium', kind = 'trefles', id = 'trefles', qty = 500, label = '500 trèfles' },
        { niveau = 12, piste = 'premium', kind = 'trefles', id = 'trefles', qty = 550, label = '550 trèfles' },
        { niveau = 14, piste = 'premium', kind = 'trefles', id = 'trefles', qty = 600, label = '600 trèfles' },
        { niveau = 15, piste = 'premium', kind = 'trefles', id = 'trefles', qty = 650, label = '650 trèfles' },
        { niveau = 16, piste = 'premium', kind = 'trefles', id = 'trefles', qty = 700, label = '700 trèfles' },
        { niveau = 17, piste = 'premium', kind = 'arme', id = 'hk33vvs', gta = 'WEAPON_HK33VVS', qty = 1, label = 'Hk33 Gold Vvs' },
        { niveau = 18, piste = 'premium', kind = 'trefles', id = 'trefles', qty = 750, label = '750 trèfles' },
        { niveau = 19, piste = 'premium', kind = 'trefles', id = 'trefles', qty = 800, label = '800 trèfles' },
        { niveau = 20, piste = 'premium', kind = 'vehicule', id = 'astronmans', qty = 1, label = 'Astron Mansory' },
        { niveau = 21, piste = 'premium', kind = 'trefles', id = 'trefles', qty = 850, label = '850 trèfles' },
        { niveau = 22, piste = 'premium', kind = 'trefles', id = 'trefles', qty = 900, label = '900 trèfles' },
        { niveau = 23, piste = 'premium', kind = 'arme', id = 'm10', gta = 'WEAPON_M10', qty = 1, label = 'M10 Vvs' },
        { niveau = 24, piste = 'premium', kind = 'trefles', id = 'trefles', qty = 950, label = '950 trèfles' },
        { niveau = 25, piste = 'premium', kind = 'trefles', id = 'trefles', qty = 1000, label = '1000 trèfles' },
        { niveau = 26, piste = 'premium', kind = 'trefles', id = 'trefles', qty = 1050, label = '1050 trèfles' },
        { niveau = 27, piste = 'premium', kind = 'trefles', id = 'trefles', qty = 1100, label = '1100 trèfles' },
        { niveau = 28, piste = 'premium', kind = 'arme', id = 'sos', gta = 'WEAPON_SOS', qty = 1, label = 'Pump Shotgun Vvs' },
        { niveau = 29, piste = 'premium', kind = 'trefles', id = 'trefles', qty = 1200, label = '1200 trèfles' },
        { niveau = 30, piste = 'premium', kind = 'vehicule', id = 'gstbisxl3', qty = 1, label = 'Bison XL Hellfire' },
    },
}
