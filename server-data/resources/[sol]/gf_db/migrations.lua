-- =============================================================================
--  gf_db - MIGRATIONS CONNUES
--  Une seule entrée par version, dans l'ordre d'application.
--  La somme est calculée à partir du fichier SQL par MigrationPlan.somme().
-- =============================================================================

Migrations = {
    { version = 1, nom = 'gf_stats_players', fichier = 'migrations/0001_gf_stats_players.sql' },
    { version = 2, nom = 'gf_match_events', fichier = 'migrations/0002_gf_match_events.sql' },
    { version = 3, nom = 'gf_player_weapons', fichier = 'migrations/0003_gf_player_weapons.sql' },
    { version = 4, nom = 'gf_weapon_accessories', fichier = 'migrations/0004_gf_weapon_accessories.sql' },
    { version = 5, nom = 'gf_admin_log', fichier = 'migrations/0005_gf_admin_log.sql' },
    { version = 6, nom = 'gf_social', fichier = 'migrations/0006_gf_social.sql' },
    { version = 7, nom = 'gf_trefles', fichier = 'migrations/0007_gf_trefles.sql' },
    { version = 8, nom = 'gf_player_vehicles', fichier = 'migrations/0008_gf_player_vehicles.sql' },
    { version = 9, nom = 'gf_player_vehicle_equipped', fichier = 'migrations/0009_gf_player_vehicle_equipped.sql' },
    { version = 10, nom = 'gf_player_vehicle_customs', fichier = 'migrations/0010_gf_player_vehicle_customs.sql' },
    { version = 11, nom = 'gf_pass', fichier = 'migrations/0011_gf_pass.sql' },
    { version = 12, nom = 'gf_coins', fichier = 'migrations/0012_gf_coins.sql' },
    { version = 13, nom = 'gf_characters', fichier = 'migrations/0013_gf_characters.sql' },
    { version = 14, nom = 'gf_roles_bans', fichier = 'migrations/0014_gf_roles_bans.sql' },
    { version = 15, nom = 'gf_annuaire', fichier = 'migrations/0015_gf_annuaire.sql' },
}
