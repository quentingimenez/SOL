"""Le contrôle compare hors ligne deux arbres privés. Aucun contact avec Cfx."""

import shutil
import tempfile
import unittest
from pathlib import Path

from scripts import preparer_escrow, verifier_escrow


class Livraison(unittest.TestCase):
    def setUp(self):
        temporaire = tempfile.TemporaryDirectory()
        self.addCleanup(temporaire.cleanup)
        base = Path(temporaire.name)
        self.source = base / "source"
        self.portail = base / "export"
        self.copie = base / "copie"
        self.armes = "sol_armes_01/stream/test.ydr"
        self.script = "gf_weapons/client.lua"
        self.entete = preparer_escrow.MANIFESTE
        manifeste = self.entete + b"client_script 'client.lua'\nserver_script 'server.lua'\n"
        for root in (self.source, self.portail):
            self.ajouter(root, "gf_weapons/fxmanifest.lua", manifeste)
        self.ajouter(self.source, self.script, b"print(1)")
        self.ajouter(self.source, "gf_weapons/stream/test.ydr", b"RSC7source")
        self.ajouter(self.source, "gf_weapons/stream/test.ytd", b"image")
        self.ajouter(self.portail, "sol_armes_01/fxmanifest.lua", self.entete)
        for lot in ("gf_weapons", "sol_armes_01"):
            self.ajouter(self.portail, lot + "/.fxap", b"temoin")
        # Simples données de test, aucune simulation du mécanisme de licence.
        self.ajouter(self.portail, self.script, b"\xff\x01\x00script")
        self.ajouter(self.portail, self.armes, b"\xfe\x02\x00modele")
        shutil.copytree(self.portail, self.copie)
        for root in (self.source, self.copie):
            self.ajouter(root, "gf_weapons/server.lua", b"-- serveur")
            self.ajouter(root, "gf_weapons/data/weapons.meta", b"<Item/>")
            self.ajouter(root, "gf_db/fxmanifest.lua", self.entete + b"server_only 'yes'\nserver_script 'db.lua'")
            self.ajouter(root, "gf_db/db.lua", b"-- chargeur")

    def ajouter(self, racine, chemin, contenu):
        cible = racine / chemin
        cible.parent.mkdir(parents=True, exist_ok=True)
        cible.write_bytes(contenu)
        return cible

    def controler(self):
        return verifier_escrow.verifier(self.source, self.portail, self.copie)

    def test_correspondance_avec_export_et_nouvelle_repartition_des_lots(self):
        self.assertEqual(self.controler(), 2)
        for racine in (self.copie, self.portail):
            (racine / "sol_armes_01").rename(racine / "sol_armes_02")
        self.assertEqual(self.controler(), 2)

    def test_fichier_manquant_vide_ou_different(self):
        for racine in (self.copie, self.portail):
            for nom in ("gf_weapons/.fxap", "sol_armes_01/.fxap", "gf_weapons/fxmanifest.lua",
                        "sol_armes_01/fxmanifest.lua", self.script, self.armes):
                cible = racine / nom
                avant = cible.read_bytes()
                for contenu in (None, b"", b"autre"):
                    with self.subTest(dossier=racine.name, nom=nom, contenu=contenu):
                        if contenu is None:
                            cible.unlink()
                        else:
                            cible.write_bytes(contenu)
                        with self.assertRaises((ValueError, OSError)):
                            self.controler()
                        cible.write_bytes(avant)

    def test_refus_lua_texte_reencode_dans_les_deux_dossiers(self):
        for encodage in ("utf-8", "cp1252", "utf-16", "utf-32"):
            with self.subTest(encodage=encodage):
                donnees = "-- Équipement du joueur\r\n\tprint('coût 10 €')\r\n".encode(encodage)
                for dossier in (self.portail, self.copie):
                    (dossier / self.script).write_bytes(donnees)
                with self.assertRaisesRegex(ValueError, "Lua encore lisible"):
                    self.controler()

    def test_meme_erreur_dans_les_deux_dossiers(self):
        for nom, donnees in (
            (self.script, b"print(1)"), (self.script, b"print(2)"),
            (self.armes, b"RSC7source"), (self.armes, b"RSC7autre"),
            ("gf_weapons/.fxap", b""), ("gf_weapons/fxmanifest.lua", self.entete),
            ("sol_armes_01/fxmanifest.lua", self.entete + b"escrow_ignore { '*.ydr' }"),
        ):
            with self.subTest(nom=nom, donnees=donnees):
                avant = (self.copie / nom).read_bytes()
                for dossier in (self.portail, self.copie):
                    (dossier / nom).write_bytes(donnees)
                with self.assertRaises(ValueError):
                    self.controler()
                for dossier in (self.portail, self.copie):
                    (dossier / nom).write_bytes(avant)

    def test_aucun_original_ni_copie_de_secours_ni_texture_separee(self):
        for nom in ("gf_weapons/stream/test.ydr", "gf_weapons/stream/image.YTD",
                    "gf_autre/stream/clone.ydr", "gf_weapons/stream/archive.zip",
                    "gf_weapons/client.lua.bak", "gf_weapons/html/dump.rar",
                    "gf_weapons/stream/client.lua", "gf_weapons/ancien.ydr"):
            with self.subTest(nom=nom):
                self.assertEqual(self.controler(), 2)
                chemin = self.ajouter(self.copie, nom, b"prive")
                with self.assertRaises(ValueError):
                    self.controler()
                chemin.unlink()

    def test_arme_dupliquee_ou_absente_des_deux_cotes(self):
        for root in (self.portail, self.copie):
            shutil.copytree(root / "sol_armes_01", root / "sol_armes_02")
        with self.assertRaises(ValueError):
            self.controler()
        for root in (self.portail, self.copie):
            for lot in ("sol_armes_01", "sol_armes_02"):
                (root / lot / "stream/test.ydr").unlink()
        with self.assertRaises(ValueError):
            self.controler()

    def test_arbres_distincts_et_sans_redirection(self):
        for a, b in ((self.portail, self.portail), (self.source, self.copie), (self.portail, self.source)):
            with self.assertRaisesRegex(ValueError, "distincts"):
                verifier_escrow.verifier(self.source, a, b)
        cible = self.copie / self.script
        cible.unlink()
        cible.symlink_to(self.portail / self.script)
        with self.assertRaises(ValueError):
            self.controler()

    def test_refus_ressource_inattendue_ou_script_deplace(self):
        for dossier in (self.portail, self.copie):
            cible = dossier / "sol_armes_01/client.lua"
            (dossier / self.script).rename(cible)
        with self.assertRaises(ValueError):
            self.controler()
        for dossier in (self.portail, self.copie):
            (dossier / "sol_armes_01/client.lua").rename(dossier / self.script)
            self.ajouter(dossier, "inconnu/fxmanifest.lua", self.entete)
        with self.assertRaises(ValueError):
            self.controler()

    def test_ancien_script_ou_nouvelle_ressource_dans_la_livraison(self):
        for nom in ("gf_weapons/server.lua", "gf_weapons/html/inconnu.lua",
                    "gf_testbridge/client.lua", "gf_autre/fxmanifest.lua", "gf_autre/.fxap"):
            with self.subTest(nom=nom):
                self.assertEqual(self.controler(), 2)
                chemin = self.ajouter(self.copie, nom, b"prive")
                with self.assertRaises(ValueError):
                    self.controler()
                chemin.unlink()
                if nom == "gf_weapons/server.lua":
                    self.ajouter(self.copie, nom, b"-- serveur")

    def test_un_export_vide_ou_sans_manifeste_est_invalide(self):
        for dossier in (self.portail, self.copie):
            (dossier / "gf_weapons/fxmanifest.lua").unlink()
        with self.assertRaises((ValueError, OSError)):
            self.controler()
        with self.assertRaises(ValueError):
            verifier_escrow.verifier(self.source, self.portail / "absent", self.copie)

    def test_seuls_les_fichiers_stream_hors_escrow_connus_restent_admis(self):
        for dossier in (self.source, self.copie):
            self.ajouter(dossier, "gf_weapons/stream/.gitkeep", b"")
            self.ajouter(dossier, "gf_weapons/stream/element.ytyp", b"type")
        self.assertEqual(self.controler(), 2)
        for nom in ("gf_weapons/stream/.gitkeep", "gf_weapons/stream/element.ytyp",
                    "gf_weapons/stream/inconnu.ytyp", "gf_weapons/stream/inconnu.txt"):
            with self.subTest(nom=nom):
                self.assertEqual(self.controler(), 2)
                chemin = self.ajouter(self.copie, nom, b"autre")
                with self.assertRaises(ValueError):
                    self.controler()
                chemin.unlink()
                if (self.source / nom).exists():
                    shutil.copyfile(self.source / nom, chemin)

    def test_lien_vers_soi_meme_refuse_sans_lecture(self):
        lien = self.copie / "gf_weapons/stream/lien"
        lien.parent.mkdir(exist_ok=True)
        lien.symlink_to(lien)
        with self.assertRaises(ValueError):
            self.controler()

    def test_refus_oubli_scripts_et_manifestes_du_serveur(self):
        for nom in ("gf_weapons/server.lua", "gf_db/fxmanifest.lua", "gf_db/db.lua"):
            with self.subTest(nom=nom):
                (self.copie / nom).unlink()
                with self.assertRaises(ValueError):
                    self.controler()
                shutil.copyfile(self.source / nom, self.copie / nom)

    def test_aucun_fichier_de_travail_dans_la_livraison(self):
        self.ajouter(self.copie, "gf_lobby/html/audio/intro.ogg", b"son")
        self.ajouter(self.copie, "gf_thumbs/thumbs/weapons/arme.png", b"image")
        self.assertEqual(self.controler(), 2)
        for nom in ("gf_lobby/html/audio/client.lua.orig.txt", "gf_lobby/html/audio/config.cfg",
                    "gf_lobby/html/img/zones/secret.env", "gf_weapons/data/sauvegarde.dat",
                    "gf_testbridge/client.lua", "gf_admin/ancien.php", "gf_weapons/html/site.js.map"):
            with self.subTest(nom=nom):
                chemin = self.ajouter(self.copie, nom, b"donnees")
                with self.assertRaises(ValueError):
                    self.controler()
                chemin.unlink()

    def test_origine_des_modeles_hors_armes_meme_si_les_noms_coincident(self):
        for dossier in (self.source, self.portail, self.copie):
            self.ajouter(dossier, "gf_admin/fxmanifest.lua", self.entete)
        self.ajouter(self.source, "gf_admin/stream/test.ydr", b"RSC7original")
        for dossier in (self.portail, self.copie):
            self.ajouter(dossier, "gf_admin/.fxap", b"temoin")
            self.ajouter(dossier, "gf_admin/stream/test.ydr", b"\x00\x01\xffmodele")
        self.assertEqual(self.controler(), 3)

    def test_originaux_et_archives_refuses_meme_si_la_source_les_contient(self):
        for nom in ("gf_weapons/stream/test.ydr", "gf_weapons/stream/test.ytd",
                    "gf_weapons/.archive.zip", "gf_weapons/donnees.bak", "gf_db/.fxap"):
            with self.subTest(nom=nom):
                if not (self.source / nom).exists():
                    self.ajouter(self.source, nom, b"clair")
                chemin = self.ajouter(self.copie, nom, b"clair")
                with self.assertRaises(ValueError):
                    self.controler()
                chemin.unlink()

    def test_refus_donnees_personnelles_et_brouillons_presents_des_deux_cotes(self):
        for dossier in (self.source, self.copie):
            self.ajouter(dossier, "gf_lobby/fxmanifest.lua", self.entete + b"files { 'html/audio/*', 'html/img/zones/*' }")
        for nom in ("gf_lobby/data/characters.json", "gf_lobby/html/audio/notes.txt",
                    "gf_lobby/html/img/zones/armes.lua", "gf_lobby/html/audio/.gitkeep",
                    "gf_lobby/html/img/zones/export.csv"):
            with self.subTest(nom=nom):
                fichiers = [self.ajouter(dossier, nom, b"prive") for dossier in (self.source, self.copie)]
                try:
                    with self.assertRaises(ValueError):
                        self.controler()
                finally:
                    for fichier in fichiers:
                        fichier.unlink()

    def test_donnees_fixes_indispensables_et_identiques(self):
        for nom in ("gf_weapons/data/weapons.meta", "gf_weapons/data/index.json",
                    "gf_weapons/data/arme/names.json", "gf_weapons/html/site.js",
                    "gf_weapons/html/logo.png", "gf_weapons/stream/type.ytyp"):
            with self.subTest(nom=nom):
                self.ajouter(self.source, nom, b"donnees")
                fichier = self.ajouter(self.copie, nom, b"donnees")
                self.assertEqual(self.controler(), 2)
                fichier.write_bytes(b"RSC7modele-lisible")
                with self.assertRaises(ValueError):
                    self.controler()
                fichier.unlink()
                with self.assertRaises(ValueError):
                    self.controler()
                shutil.copyfile(self.source / nom, fichier)

    def test_donnees_modifiables_par_le_serveur(self):
        for dossier in (self.source, self.copie):
            for groupe in ("gf_maps", "gf_vehicles"):
                self.ajouter(dossier, groupe + "/fxmanifest.lua", self.entete)
        for nom in ("gf_maps/data/maps.json", "gf_vehicles/custom/custom.json"):
            self.ajouter(self.source, nom, b"{}")
            self.ajouter(self.copie, nom, b"[]")
        self.assertEqual(self.controler(), 2)

    def test_les_sauvegardes_privees_ne_sont_jamais_a_recopier(self):
        for dossier in (self.source, self.copie):
            self.ajouter(dossier, "gf_lobby/fxmanifest.lua", self.entete)
            self.ajouter(dossier, "gf_lobby/data/.gitkeep", b"")
        for nom in ("gf_lobby/data/characters.bak.json", "gf_lobby/data/Characters.json", "gf_lobby/DATA/archive.js",
                    "gf_lobby/data/ancien/characters.json", "gf_db/sauvegarde.sql", "gf_db/migrations/dump.sql"):
            with self.subTest(nom=nom):
                prive = self.ajouter(self.source, nom, b"prive")
                try:
                    self.assertEqual(self.controler(), 2)
                    copie = self.ajouter(self.copie, nom, b"prive")
                    try:
                        with self.assertRaises(ValueError):
                            self.controler()
                    finally:
                        copie.unlink()
                finally:
                    prive.unlink()
        (self.copie / "gf_lobby/data/.gitkeep").write_bytes(b"prive")
        with self.assertRaises(ValueError):
            self.controler()

    def test_seuls_les_fichiers_sql_enregistres_sont_exiges_et_acceptes(self):
        registre = b"""Migrations = {
            { version = 1, nom = 'init', fichier = 'migrations/0001_init.sql' },
            -- { version = 2026, nom = 'backup', fichier = 'migrations/2026_backup.sql' },
        }
"""
        sql = "gf_db/migrations/0001_init.sql"
        for dossier in (self.source, self.copie):
            self.ajouter(dossier, "gf_db/migrations.lua", registre)
            self.ajouter(dossier, sql, b"SELECT 1")
        self.assertEqual(self.controler(), 2)
        (self.copie / sql).unlink()
        with self.assertRaises(ValueError):
            self.controler()
        self.ajouter(self.copie, sql, b"SELECT 1")
        sauvegarde = "gf_db/migrations/2026_backup.sql"
        self.ajouter(self.source, sauvegarde, b"prive")
        self.assertEqual(self.controler(), 2)
        self.ajouter(self.copie, sauvegarde, b"prive")
        with self.assertRaises(ValueError):
            self.controler()
