-- Un marqueur et les compteurs correspondants sont validés ensemble.
CREATE TABLE IF NOT EXISTS gf_stats_lots (
    cle CHAR(36) CHARACTER SET ascii NOT NULL PRIMARY KEY,
    applique_le TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    INDEX idx_gf_stats_lots_date (applique_le)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4;
