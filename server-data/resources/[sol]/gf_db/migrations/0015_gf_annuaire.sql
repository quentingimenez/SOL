-- Identité publique indépendante des sessions, rôles, statistiques et personnages.
CREATE TABLE IF NOT EXISTS gf_annuaire (
    uid INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
    identifier VARCHAR(64) NOT NULL UNIQUE,
    pseudo VARCHAR(64) NOT NULL,
    avatar VARCHAR(512) NULL,
    INDEX idx_pseudo (pseudo)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

INSERT IGNORE INTO gf_annuaire (identifier, pseudo)
SELECT identifier, display_name FROM gf_stats_players WHERE identifier LIKE 'license:%'
ORDER BY first_seen, identifier;

INSERT IGNORE INTO gf_annuaire (identifier, pseudo)
SELECT CONCAT('license:', license), nom_joueur FROM gf_bans WHERE license IS NOT NULL ORDER BY id DESC;

CREATE TABLE IF NOT EXISTS gf_avertissements (
    id BIGINT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
    uid INT UNSIGNED NOT NULL,
    auteur VARCHAR(64) NOT NULL,
    raison VARCHAR(160) NOT NULL,
    cree_ts BIGINT NOT NULL,
    INDEX idx_uid_date (uid, cree_ts)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE INDEX IF NOT EXISTS idx_log_cible ON gf_admin_log (target_identifier, action);
