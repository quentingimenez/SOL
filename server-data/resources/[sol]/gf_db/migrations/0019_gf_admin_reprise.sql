-- Les actions antérieures restent intactes. Chaque nouvelle action garde sa
-- clé lors d'une nouvelle tentative après perte de la réponse du serveur.
ALTER TABLE gf_admin_log
    ADD COLUMN IF NOT EXISTS cle CHAR(36) CHARACTER SET ascii COLLATE ascii_bin NULL,
    ADD UNIQUE INDEX IF NOT EXISTS uq_gf_admin_log_cle (cle);
