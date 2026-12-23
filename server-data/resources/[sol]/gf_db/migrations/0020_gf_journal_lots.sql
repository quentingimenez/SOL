-- Une même clé confirme tout le lot, même après une réponse au COMMIT perdue.
CREATE TABLE IF NOT EXISTS gf_journal_lots (
    cle VARCHAR(64) CHARACTER SET ascii COLLATE ascii_bin NOT NULL PRIMARY KEY,
    cree_le TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    KEY idx_date (cree_le)
) ENGINE = InnoDB;
