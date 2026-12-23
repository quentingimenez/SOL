-- Une demande en attente d'accusé au maximum par compte et famille.
-- Aucun état intermédiaire n'est visible hors de la transaction.
CREATE TABLE IF NOT EXISTS gf_reglements (
    id BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    identifier VARCHAR(64) NOT NULL,
    famille VARCHAR(16) NOT NULL,
    demande VARCHAR(80) NOT NULL,
    resultat JSON DEFAULT NULL,
    cree_le TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (id),
    UNIQUE KEY uq_gf_reglement (identifier, famille),
    CONSTRAINT fk_gf_reglement_compte FOREIGN KEY (identifier) REFERENCES gf_comptes (identifier)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_unicode_ci;
