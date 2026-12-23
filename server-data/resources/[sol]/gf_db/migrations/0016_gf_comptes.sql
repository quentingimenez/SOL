-- Une liaison garantit que deux comptes ne peuvent pas revendiquer la même ancienne licence.
CREATE TABLE IF NOT EXISTS gf_comptes (
    identifier VARCHAR(64) NOT NULL PRIMARY KEY,
    ancienne_licence VARCHAR(64) NULL UNIQUE,
    cree_le TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CHECK (BINARY identifier REGEXP '^fivem:[1-9][0-9]*$'),
    CHECK (ancienne_licence IS NULL OR BINARY ancienne_licence REGEXP '^license:[0-9a-f]+$')
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_unicode_ci;
