"""La préparation hors ligne ne prend que les fichiers destinés à Asset Escrow."""

import io
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from zipfile import ZipFile

from scripts import preparer_escrow as escrow


class PreparationEscrow(unittest.TestCase):
    def setUp(self):
        temporaire = tempfile.TemporaryDirectory()
        self.addCleanup(temporaire.cleanup)
        base = Path(temporaire.name)
        self.racine = base / "depot"
        self.sol = self.racine / "server-data" / "resources" / "[sol]"
        self.sortie = base / "lots"
        self.entete = "fx_version 'cerulean'\ngame 'gta5'\nlua54 'yes'\n"

    def ajouter(self, nom, contenu):
        path = self.sol / nom
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(contenu, encoding="utf-8")
        return path

    def manifeste(self, nom, lignes):
        return self.ajouter(f"{nom}/fxmanifest.lua", self.entete + lignes)

    def test_lua_client_et_partage_sans_script_serveur_ni_donnee(self):
        self.manifeste("gf_core", """shared_script 'config.lua'
client_scripts { "client.lua", 'hud.lua' } -- 'prive.lua'
server_scripts { 'config_serveur.lua', 'server.lua' }
-- client_script 'interdit.lua'
files { 'html/index.html', 'html/audio/*', 'html/img/zones/*' }
""")
        for nom in ("config.lua", "client.lua", "hud.lua", "prive.lua", "config_serveur.lua",
                    "server.lua", "interdit.lua", ".env", "html/index.html", "dump.sql"):
            self.ajouter("gf_core/" + nom, nom)
        self.manifeste("gf_db", "server_only 'yes'\nserver_script 'server.lua'")
        self.manifeste("gf_testbridge", "client_script 'client.lua'")
        self.manifeste("gf_ui", "client_script '@gf_core/hud.lua'")
        self.ajouter("gf_core/stream/couleur.ytd", "image")
        self.ajouter("gf_core/stream/sous-dossier/.gitkeep", "")
        self.ajouter("gf_core/stream/modele.ydr", "modele")
        self.ajouter("gf_core/stream/tenue.ydd", "tenue")
        with redirect_stdout(io.StringIO()) as sortie:
            total = escrow.preparer(self.racine, self.sortie)
        self.assertEqual(total, (1, 1))
        self.assertEqual(sortie.getvalue(), "")
        self.assertEqual([p.name for p in self.sortie.glob("*.zip")], ["gf_core.zip"])
        with ZipFile(self.sortie / "gf_core.zip") as z:
            self.assertCountEqual(z.namelist(), ["gf_core/" + nom for nom in (
                "fxmanifest.lua", "config.lua", "client.lua", "hud.lua", "stream/modele.ydr", "stream/tenue.ydd")])
            self.assertIsNone(z.testzip())
            self.assertEqual(z.read("gf_core/hud.lua"), b"hud.lua")
        bilan = (self.sortie / "inventaire.txt").read_text("utf8")
        self.assertIn("gf_core/stream/couleur.ytd", bilan)
        self.assertNotIn("sous-dossier", bilan)
        with self.assertRaises(FileExistsError):
            escrow.preparer(self.racine, self.sortie)

    def test_lots_armes_sous_la_limite_sans_doublon(self):
        self.manifeste("gf_weapons", "client_script 'client.lua'")
        self.ajouter("gf_weapons/client.lua", "client")
        for nom in ("a.ydr", "b.ydr", "c.ydr"):
            self.ajouter("gf_weapons/stream/" + nom, "x" * 1000)
        escrow.preparer(self.racine, self.sortie, plafond=2600)
        noms = []
        archives = sorted(self.sortie.glob("sol_armes_*.zip"))
        self.assertEqual(len(archives), 2)
        for archive in archives:
            self.assertLessEqual(archive.stat().st_size, 2600)
            with ZipFile(archive) as z:
                self.assertIn(b"lua54 'yes'", z.read(archive.stem + "/fxmanifest.lua"))
                noms.extend(Path(n).name for n in z.namelist() if n.endswith(".ydr"))
        self.assertCountEqual(noms, ["a.ydr", "b.ydr", "c.ydr"])
        with ZipFile(self.sortie / "gf_weapons.zip") as z:
            self.assertEqual(len(z.namelist()), 2)

    def test_refus_ferme_des_sources_ambigues_ou_hors_dossier(self):
        self.ajouter("gf_core/server.lua", "serveur")
        for declaration in (
            "client_script '../server.lua'", "client_script '*.lua'",
            "client_script 'server.lua'\nserver_script 'server.lua'",
            "client_script 'inconnu.lua'", "client_script 'config_serveur.lua'",
            "client_script 'server.lua'\nescrow_ignore { 'server.lua' }",
        ):
            with self.subTest(declaration=declaration):
                self.manifeste("gf_core", declaration)
                with self.assertRaises(ValueError):
                    escrow.preparer(self.racine, self.sortie)
                self.assertFalse(self.sortie.exists())

    def test_ni_lien_ni_sortie_dans_le_depot(self):
        self.manifeste("gf_core", "client_script 'client.lua'")
        prive = self.ajouter("gf_core/serveur.lua", "prive")
        (prive.parent / "client.lua").symlink_to(prive)
        with self.assertRaises(ValueError):
            escrow.preparer(self.racine, self.sortie)
        with self.assertRaises(ValueError):
            escrow.preparer(self.racine, self.racine / "upload")

    def test_modele_trop_grand_refuse_sans_lot_partiel(self):
        self.manifeste("gf_weapons", "")
        self.ajouter("gf_weapons/stream/m.ydr", "x" * 2700)
        with self.assertRaises(ValueError):
            escrow.preparer(self.racine, self.sortie, plafond=2600)
        self.assertFalse(self.sortie.exists())

    def test_imports_interdits_ou_declarations_non_litterales(self):
        for indice, ligne in enumerate((
            "client_script '@gf_core/config_serveur.lua'",
            "client_script '@gf_core/../server.lua'",
            "client_script '@gf_core/inexistant.lua'",
            "client_script ('oubli.lua')",
            "shared_scripts { choix() }",
            "server_only 'no'",
            "client_script 'client.lua' .. '.bak'",
            "client_script 'client.lua' client_script 'oubli.lua'",
            "client_scripts { 'client.lua', secret }",
            "client_script 'menu_state.lua'",
            "lua54 'no'",
            "escrow_ignore { 'client.lua' }",
        )):
            with self.subTest(ligne=ligne):
                self.sortie = self.sortie.with_name(f"lot-{indice}")
                self.manifeste("gf_core", "client_script 'client.lua'\n" + ligne)
                self.ajouter("gf_core/client.lua", "client")
                self.ajouter("gf_core/menu_state.lua", "privé")
                with self.assertRaises(ValueError):
                    escrow.preparer(self.racine, self.sortie)
                self.assertFalse(self.sortie.exists())

    def test_ressource_non_conforme(self):
        for nom, texte in (
            ("gf_core", ""), ("gf_core", self.entete + "server_only 'yes'"),
            ("gf_core", self.entete + "client_script 'fxmanifest.lua'"),
            ("gf_CORE", self.entete), ("gf_bad-name", self.entete)
        ):
            with self.subTest(nom=nom):
                m = self.ajouter(f"{nom}/fxmanifest.lua", texte)
                with self.assertRaises(ValueError):
                    escrow.preparer(self.racine, self.sortie)
                self.assertFalse(self.sortie.exists())
                m.unlink()
                m.parent.rmdir()

    def test_modele_au_nom_invalide_ou_trop_lourd_hors_lot(self):
        self.manifeste("gf_vehicles", "")
        for nom, contenu in (("vélo.yft", "x"), ("modele.yft", "x" * 2800)):
            with self.subTest(nom=nom):
                p = self.ajouter("gf_vehicles/stream/" + nom, contenu)
                with self.assertRaises(ValueError):
                    escrow.preparer(self.racine, self.sortie, plafond=2600)
                self.assertFalse(self.sortie.exists())
                p.unlink()

    def test_sous_dossier_redirige_refuse_meme_si_vide(self):
        self.manifeste("gf_core", "client_script 'client.lua'")
        self.ajouter("gf_core/client.lua", "client")
        self.ajouter("gf_core/stream/.gitkeep", "")
        lien = self.sol / "gf_core/stream/autre"
        lien.symlink_to(self.sol / "gf_core", target_is_directory=True)
        with self.assertRaises(ValueError):
            escrow.preparer(self.racine, self.sortie)
        self.assertFalse(self.sortie.exists())

    def test_refus_bloc_files_ambigu_ou_script_prive(self):
        for indice, ligne in enumerate((
            "files({ 'config_serveur.lua' })", "file 'server.lua'", "files { secret }",
            "files { 'config_serveur.lua' }", "files { '*.lua' }", "files { '../data/*.json' }",
            "files { 'sauvegarde.sql' }", "files { 'dossier/*' }", "files { '**/*' }",
            "files { '/data/test.json' }", "files { 'a/b/../../../a.css' }",
            "files { 'interface.html' .. '.lua' }", "files { '@autre/donnees.js' }",
        )):
            with self.subTest(ligne=ligne):
                sortie = self.sortie.with_name(f"interdit-{indice}")
                self.manifeste("gf_core", "client_script 'client.lua'\n" + ligne)
                self.ajouter("gf_core/client.lua", "client")
                with self.assertRaises(ValueError):
                    escrow.preparer(self.racine, sortie)
                self.assertFalse(sortie.exists())

    def test_refus_donnees_de_travail_et_fichiers_prives_dans_les_motifs_publics(self):
        self.ajouter("gf_lobby/client.lua", "client")
        self.manifeste("gf_lobby", "client_script 'client.lua'\nfiles { 'html/audio/*', 'html/img/zones/*' }")
        for nom in ("html/audio/.gitkeep", "html/audio/lobby.mp3", "html/img/zones/attaque.svg",
                    "html/img/zones/carte.png"):
            self.ajouter(f"gf_lobby/{nom}", "" if nom.endswith(".gitkeep") else "media")
        escrow.planifier(self.sol, escrow.PLAFOND)
        for nom in ("html/audio/.gitkeep", "html/audio/notes.txt", "html/audio/donnees.json",
                    "html/audio/ancien.lua", "html/img/zones/.env", "html/img/zones/sauvegarde.zip",
                    "html/img/zones/carte.png.bak", "html/img/zones/essai/donnees.txt"):
            with self.subTest(nom=nom):
                chemin = self.ajouter(f"gf_lobby/{nom}", "privé")
                try:
                    with self.assertRaises(ValueError):
                        escrow.planifier(self.sol, escrow.PLAFOND)
                finally:
                    chemin.unlink()

    def test_refus_manifestes_declenchant_un_envoi_de_reglages_internes(self):
        self.ajouter("gf_lobby/client.lua", "client")
        for nom in ("data/characters.json", "data/*.json", "contrat.json", "html/data/prive.json",
                    "html/notes.txt", "html/*.txt", "custom/custom.json", "data/maps.json"):
            with self.subTest(nom=nom):
                self.manifeste("gf_lobby", f"client_script 'client.lua'\nfiles {{ '{nom}' }}")
                with self.assertRaises(ValueError):
                    escrow.planifier(self.sol, escrow.PLAFOND)

    def test_inventaire_distingue_textures_integrees_et_fichiers_ytd(self):
        self.manifeste("gf_weapons", "")
        self.ajouter("gf_weapons/stream/test.ydr", "modele")
        escrow.preparer(self.racine, self.sortie)
        texte = (self.sortie / "inventaire.txt").read_text(encoding="utf-8")
        self.assertIn("YTD", texte)
        self.assertIn("textures intégrées", texte)

    def test_donnees_armes_declarees_par_motif_limitent_les_chemins_reels(self):
        self.manifeste("gf_weapons", """client_script 'client.lua'
files { 'data/index.json', 'data/**/names.json', 'data/**/weapons.meta', 'data/**/weaponcomponents.meta' }
""")
        self.ajouter("gf_weapons/client.lua", "client")
        self.ajouter("gf_weapons/data/index.json", '["WEAPON_TEST"]')
        for nom in ("WEAPON_TEST/names.json", "WEAPON_TEST/weapons.meta",
                    "WEAPON_TEST/components/weaponcomponents.meta",
                    "WEAPON_TEST/components/CLIP/weaponcomponents.meta", "GF_VANILLA_60/weaponcomponents.meta"):
            self.ajouter(f"gf_weapons/data/{nom}", "public")
        escrow.planifier(self.sol, escrow.PLAFOND)
        for nom in ("archives/ancienne/names.json", "WEAPON_TEST/avant/names.json", "WEAPON_PAS_DANS_INDEX/names.json",
                    "WEAPON_TEST/archives/weapons.meta", "WEAPON_TEST/essai/weaponcomponents.meta",
                    "GF_VANILLA_60/names.json", "names.json"):
            with self.subTest(nom=nom):
                chemin = self.ajouter(f"gf_weapons/data/{nom}", "prive")
                try:
                    with self.assertRaises(ValueError):
                        escrow.planifier(self.sol, escrow.PLAFOND)
                finally:
                    chemin.unlink()
