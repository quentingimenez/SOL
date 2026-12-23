"""Imports complets sur des packs fictifs, avec refus et erreurs d'écriture."""

from __future__ import annotations

import io
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path
from unittest import mock

RACINE = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(RACINE / "scripts"))
import ajouter_arme as arme
import ajouter_vehicule as vehicule
import equilibrage_armes

MODELE = b"RSC7" + bytes(12)


def ecrire(fichier: Path, contenu: bytes) -> Path:
    fichier.parent.mkdir(parents=True, exist_ok=True)
    fichier.write_bytes(contenu)
    return fichier


def contenu(racine: Path) -> dict[Path, bytes | None]:
    return {p.relative_to(racine): p.read_bytes() if p.is_file() else None for p in racine.rglob("*")}


class Imports(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = Path(self.enterContext(tempfile.TemporaryDirectory()))
        depot = self.tmp / "dest"
        self.packs = {arme: self.tmp / "arme", vehicule: self.tmp / "auto"}
        self.modeles = {arme: "temoin.ydr", vehicule: "temoin.yft"}
        self.meta_arme = ecrire(self.packs[arme] / "weapons.meta",
                                b"<Name>WEAPON_TEMOIN</Name><Model>temoin</Model>")
        ecrire(self.packs[vehicule] / "vehicles.meta", b"<modelName>temoin</modelName><audioNameHash/>")
        for module, nom in ((arme, "gf_weapons"), (vehicule, "gf_vehicles")):
            ressource = depot / nom
            chemins = {
                "RESSOURCE": ressource,
                "MANIFESTE": ecrire(ressource / "fxmanifest.lua", b"files {\n}\n"),
            }
            if module is arme:
                chemins["INDEX"] = ecrire(ressource / "data/index.json", b"[]\n")
                chemins["CONFIG_CORE"] = ecrire(depot / "gf_core/config.lua", b"Config.Weapons = {\n}\n")
                chemins["PHOTOS"] = depot / "gf_thumbs/thumbs/weapons"
            else:
                chemins["CONFIG"] = ecrire(ressource / "config.lua", b"Config.Vehicles = {\n}\n")
            for cle, valeur in chemins.items():
                self.enterContext(mock.patch.object(module, cle, valeur))
            ecrire(self.packs[module] / self.modeles[module], MODELE + b"A")

    def importer(self, module, *options: str) -> tuple[int, str]:
        sortie = io.StringIO()
        with mock.patch.object(sys, "argv", [module.__name__, str(self.packs[module]), *options]), \
                redirect_stdout(sortie), redirect_stderr(sortie):
            code = module.main()
        return code, sortie.getvalue()

    def refuser(self, module, *options: str, message: str) -> None:
        avant = contenu(self.tmp)
        for mode in (("--essai",), ()):
            with self.subTest(mode=mode, options=options, module=module.__name__):
                code, sortie = self.importer(module, *options, *mode)
                self.assertEqual(1, code, sortie)
                self.assertIn(message.casefold(), sortie.casefold())
                self.assertEqual(avant, contenu(self.tmp))

    def test_identifiant_lua_par_defaut_ou_explicite(self) -> None:
        for nom in ("12DEMO", "END", "GOTO", "FALSE"):
            self.meta_arme.write_bytes(f"<Name>WEAPON_{nom}</Name><Model>temoin</Model>".encode())
            self.refuser(arme, message="--id")
            self.refuser(arme, "--id", nom.lower(), message="--id")
        self.refuser(arme, "--id", "", message="--id")

    def test_longueur_de_la_cle_economique_et_du_nom_gta(self) -> None:
        self.refuser(arme, "--id", "a" * 49, message="48")
        self.meta_arme.write_bytes(b"<Name>WEAPON_" + b"A" * 58 + b"</Name><Model>temoin</Model>")
        self.refuser(arme, "--id", "demo", message="64")
        self.meta_arme.write_bytes(b"<Name>WEAPON_" + b"A" * 57 + b"</Name><Model>temoin</Model>")
        self.refuser(arme, message="48")
        code, sortie = self.importer(arme, "--id", "a" * 48)
        self.assertEqual(0, code, sortie)
        self.assertIn("a" * 48 + " = {", arme.CONFIG_CORE.read_text(encoding="utf-8"))

    def test_longueur_du_modele_du_garage(self) -> None:
        pack = self.packs[vehicule]
        for taille in (33, 32):
            nom = "v" * taille
            ecrire(pack / "vehicles.meta", f"<modelName>{nom}</modelName>".encode())
            (pack / self.modeles[vehicule]).rename(pack / f"{nom}.yft")
            self.modeles[vehicule] = f"{nom}.yft"
            if taille == 33:
                self.refuser(vehicule, message="32")
            else:
                code, sortie = self.importer(vehicule)
                self.assertEqual(0, code, sortie)

    def test_noms_de_reglages_canoniques_et_uniques_sous_linux(self) -> None:
        pack = self.packs[arme]
        self.meta_arme.rename(pack / "WEAPONS.META")
        ecrire(pack / "WEAPONCOMPONENTS.META", b"<Item/>")
        ecrire(pack / "weaponcomponents.meta", b"<Item/>")
        ecrire(pack / "components" / "WEAPONARCHETYPES.META", b"<Un/>")
        code, sortie = self.importer(arme)
        self.assertEqual(0, code, sortie)
        cible = arme.RESSOURCE / "data/WEAPON_TEMOIN"
        manifeste = arme.MANIFESTE.read_text(encoding="utf-8")
        for relatif in ("weapons.meta", "weaponcomponents.meta", "components/weaponarchetypes.meta"):
            self.assertTrue((cible / relatif).is_file(), relatif)
            self.assertEqual(1, manifeste.lower().count(f"data/weapon_temoin/{relatif}"))
            self.assertIn(f"data/WEAPON_TEMOIN/{relatif}", manifeste)
        self.assertIn("3 réglage(s)", sortie)

    def test_reglages_canonises_divergents_refuses(self) -> None:
        ecrire(self.packs[arme] / "WEAPONCOMPONENTS.META", b"<A/>")
        ecrire(self.packs[arme] / "weaponcomponents.meta", b"<B/>")
        self.refuser(arme, message="weaponcomponents.meta")

    def test_dossier_de_composants_reserve_aux_sauvegardes(self) -> None:
        for nom in (".import-extensions", ".carspack-special", "pieces/.IMPORT-test"):
            with self.subTest(dossier=nom):
                composant = ecrire(self.packs[arme] / nom / "weaponcomponents.meta", b"<Item/>")
                self.refuser(arme, message="réservé")
                composant.unlink()

    def test_id_alternatif_et_libelles_echappes_lus_par_lua_et_le_calculateur(self) -> None:
        self.meta_arme.write_bytes(b"<Name>WEAPON_12DEMO</Name><Model>temoin</Model>")
        for module, options in ((arme, ("--id", "demo_12")), (vehicule, ())):
            avant = contenu(self.tmp)
            code, sortie = self.importer(module, *options, "--essai")
            self.assertEqual(0, code, sortie)
            self.assertEqual(avant, contenu(self.tmp))
            code, sortie = self.importer(module, *options, "--nom", "L'essai \\")
            self.assertEqual(0, code, sortie)
        config = arme.CONFIG_CORE.read_text(encoding="utf-8")
        self.assertIn("demo_12 = {", config)
        self.assertEqual(["WEAPON_12DEMO"], equilibrage_armes.armes_du_config(config))
        luac = shutil.which("luac5.4") or shutil.which("luac")
        self.assertIsNotNone(luac, "luac est fourni par l'image de vérification")
        for fichier in self.tmp.rglob("*.lua"):
            resultat = subprocess.run([luac, "-p", str(fichier)], capture_output=True, text=True, check=False)
            self.assertEqual(0, resultat.returncode, resultat.stderr)

    def test_son_invalide_et_controles_dans_un_libelle(self) -> None:
        self.refuser(vehicule, "--son", "nom invalide", message="Son invalide")
        for module in self.packs:
            self.refuser(module, "--nom", "sur\ndeux lignes", message="nom")

    def test_collision_existante_de_meme_taille_ou_de_taille_differente(self) -> None:
        for module in self.packs:
            for fin in (b"B", b"Autre"):
                ecrire(module.RESSOURCE / "stream" / self.modeles[module], MODELE + fin)
                self.refuser(module, message=self.modeles[module])

    def test_casse_du_nom_deja_installe(self) -> None:
        for module in self.packs:
            ecrire(module.RESSOURCE / "stream" / self.modeles[module].upper(), MODELE + b"B")
            self.refuser(module, message=self.modeles[module])

    def test_nom_de_fichier_non_representable_dans_le_manifeste(self) -> None:
        ecrire(self.packs[vehicule] / "moteur'du.pack.dat54.rel", b"son")
        self.refuser(vehicule, message="nom de fichier")
        ecrire(self.packs[arme] / "l'accessoire" / "weaponcomponents.meta", b"<Item/>")
        self.refuser(arme, message="nom de fichier")

    def test_son_effectivement_insere_dans_les_reglages(self) -> None:
        fichier = self.packs[vehicule] / "vehicles.meta"
        fichier.write_bytes(b"<modelName>temoin</modelName>")
        self.refuser(vehicule, "--son", "moteur", message="Son non appliqué")
        fichier.write_bytes(b"<modelName>temoin</modelName><handlingId>demo</handlingId>")
        code, sortie = self.importer(vehicule, "--son", "moteur")
        self.assertEqual(0, code, sortie)
        destination = vehicule.RESSOURCE / "data/temoin/vehicles.meta"
        self.assertIn(b"<audioNameHash>moteur</audioNameHash>", destination.read_bytes())

    def test_changement_de_photo_et_catalogue_annule_en_cas_de_refus(self) -> None:
        ecrire(self.packs[arme] / "WEAPON_TEMOIN.png", b"\x89PNG\r\n\x1a\n")
        avant = contenu(self.tmp)
        remplacer = Path.replace

        def refuser(fichier, cible):
            if cible == arme.CONFIG_CORE:
                raise PermissionError("config occupée")
            return remplacer(fichier, cible)

        with mock.patch.object(Path, "replace", refuser):
            code, sortie = self.importer(arme)
        self.assertEqual(1, code, sortie)
        self.assertEqual(avant, contenu(self.tmp))

    def test_deux_fichiers_du_pack_visent_le_meme_nom(self) -> None:
        for module in self.packs:
            copie = ecrire(self.packs[module] / "autre" / self.modeles[module].upper(), MODELE + b"B")
            self.refuser(module, message=self.modeles[module])
            copie.write_bytes(MODELE + b"A")
            code, sortie = self.importer(module)
            self.assertEqual(0, code, sortie)
            self.assertIn("1 fichier(s) 3D", sortie)

    def test_un_modele_deja_installe_identique_n_est_pas_reecrit(self) -> None:
        for module in self.packs:
            fichier = ecrire(module.RESSOURCE / "stream" / self.modeles[module], MODELE + b"A")
            date = fichier.stat().st_mtime_ns
            for mode in (("--essai",), (), ()):
                code, sortie = self.importer(module, *mode)
                self.assertEqual(0, code, sortie)
                self.assertIn("identique", sortie)
                self.assertEqual(date, fichier.stat().st_mtime_ns)

    def test_collision_de_reglage_ou_de_son(self) -> None:
        ecrire(arme.RESSOURCE / "data/WEAPON_TEMOIN/weapons.meta", b"reglage")
        self.refuser(arme, message="weapons.meta")
        ecrire(self.packs[vehicule] / "moteur.dat54.rel", b"nouveau")
        ecrire(vehicule.RESSOURCE / "audioconfig/moteur.dat54.rel", b"ancien")
        self.refuser(vehicule, message="moteur.dat54.rel")

    def test_refus_ecriture_finale_retablit_tout_le_depot(self) -> None:
        remplacer = Path.replace
        for module, config in ((arme, arme.CONFIG_CORE), (vehicule, vehicule.CONFIG)):
            avant = contenu(self.tmp)
            def refuser(fichier, destination, config=config):
                if destination == config:
                    raise PermissionError("config verrouillée")
                return remplacer(fichier, destination)

            with self.subTest(module=module.__name__), mock.patch.object(Path, "replace", refuser):
                code, sortie = self.importer(module)
                self.assertEqual(1, code, sortie)
                self.assertIn("config verrouillée", sortie)
                self.assertEqual(avant, contenu(self.tmp))

    def test_edition_concurrente_du_vehicule_preservee_des_la_lecture(self) -> None:
        ajouter = vehicule.ajouter_config
        for cible in (vehicule.CONFIG, vehicule.MANIFESTE):
            for mode in (("--essai",), ()):
                avant = contenu(self.tmp)
                original = cible.read_bytes()
                modification = original + b"-- edition concurrente\n"

                def modifier(*args, cible=cible, modification=modification):
                    cible.write_bytes(modification)
                    return ajouter(*args)

                with self.subTest(cible=cible, mode=mode), mock.patch.object(vehicule, "ajouter_config", modifier):
                    code, sortie = self.importer(vehicule, *mode)
                    self.assertEqual(1, code, sortie)
                    self.assertIn(cible.name, sortie)
                    avant[cible.relative_to(self.tmp)] = modification
                    self.assertEqual(avant, contenu(self.tmp))
                cible.write_bytes(original)

    def test_edition_concurrente_entre_la_lecture_et_le_plan_de_l_arme(self) -> None:
        ajouter = arme.PlanImport.ajouter
        for cible in (arme.MANIFESTE, arme.INDEX, arme.CONFIG_CORE):
            avant = contenu(self.tmp)
            original = cible.read_bytes()
            modification = original + b"\n"

            def modifier(plan, destination, *args, cible=cible, modification=modification, **options):
                if destination == cible:
                    cible.write_bytes(modification)
                return ajouter(plan, destination, *args, **options)

            with self.subTest(cible=cible), mock.patch.object(arme.PlanImport, "ajouter", modifier):
                code, sortie = self.importer(arme)
                self.assertEqual(1, code, sortie)
                self.assertIn(cible.name, sortie)
                avant[cible.relative_to(self.tmp)] = modification
                self.assertEqual(avant, contenu(self.tmp))
            cible.write_bytes(original)

    def test_interruption_du_retour_arriere_conserve_la_copie_du_manifeste(self) -> None:
        remplacer = Path.replace
        original = vehicule.MANIFESTE.read_bytes()

        def interrompre(fichier, destination):
            if destination == vehicule.CONFIG:
                raise PermissionError("config occupée")
            if destination == vehicule.MANIFESTE and "secours" in fichier.parts:
                raise KeyboardInterrupt
            return remplacer(fichier, destination)

        with mock.patch.object(Path, "replace", interrompre), self.assertRaises(KeyboardInterrupt):
            self.importer(vehicule)
        copies = [p for p in self.tmp.rglob("fxmanifest.lua")
                  if "secours" in p.parts and p.parent.name == "gf_vehicles"]
        self.assertEqual(1, len(copies))
        self.assertEqual(original, copies[0].read_bytes())

    def test_creation_concurrente_d_un_index_initialement_absent(self) -> None:
        arme.INDEX.unlink()
        avant = contenu(self.tmp)
        ajouter = arme.PlanImport.ajouter

        def modifier(plan, destination, *args, **options):
            if destination == arme.INDEX:
                arme.INDEX.write_bytes(b'["WEAPON_AUTRE"]\n')
            return ajouter(plan, destination, *args, **options)

        with mock.patch.object(arme.PlanImport, "ajouter", modifier):
            code, sortie = self.importer(arme)
        self.assertEqual(1, code, sortie)
        self.assertIn("index.json", sortie)
        avant[arme.INDEX.relative_to(self.tmp)] = b'["WEAPON_AUTRE"]\n'
        self.assertEqual(avant, contenu(self.tmp))

    def test_interruption_juste_apres_publication_retire_aussi_le_dernier_fichier(self) -> None:
        for module, nom in ((os, "link"), (Path, "replace")):
            avant = contenu(self.tmp)
            operation = getattr(module, nom)

            def interrompre(fichier, destination, operation=operation):
                resultat = operation(fichier, destination)
                if "nouveau" in fichier.parts:
                    raise KeyboardInterrupt
                return resultat

            with self.subTest(operation=nom), mock.patch.object(module, nom, interrompre), \
                    self.assertRaises(KeyboardInterrupt):
                self.importer(vehicule)
            self.assertEqual(avant, contenu(self.tmp))

    def test_le_retour_arriere_necrase_pas_une_edition_apres_publication(self) -> None:
        remplacer = Path.replace
        original = vehicule.MANIFESTE.read_bytes()
        modification = original + b"-- edition pendant la publication\n"

        def refuser(fichier, cible):
            if cible == vehicule.CONFIG:
                vehicule.MANIFESTE.write_bytes(modification)
                raise PermissionError("config occupée")
            return remplacer(fichier, cible)

        with mock.patch.object(Path, "replace", refuser):
            code, sortie = self.importer(vehicule)
        self.assertEqual(1, code, sortie)
        self.assertEqual(modification, vehicule.MANIFESTE.read_bytes())
        copies = [p for p in self.tmp.rglob("fxmanifest.lua") if "secours" in p.parts]
        self.assertEqual([original], [p.read_bytes() for p in copies])
        self.assertIn(".import-", sortie)

    def test_erreur_de_preparation_ne_publie_rien(self) -> None:
        copier = shutil.copyfile
        for module in self.packs:
            ecrire(self.packs[module] / "temoin.ytd", MODELE + b"T")
            avant = contenu(self.tmp)
            def panne(source, cible, **kwargs):
                if Path(source).suffix == ".ytd":
                    raise OSError("disque plein")
                return copier(source, cible, **kwargs)

            with self.subTest(module=module.__name__), mock.patch.object(shutil, "copyfile", panne):
                code, sortie = self.importer(module)
                self.assertEqual(1, code, sortie)
                self.assertIn("disque plein", sortie)
                self.assertEqual(avant, contenu(self.tmp))

    def test_copie_incomplete_non_publiee(self) -> None:
        def troncature(source, cible):
            return ecrire(cible, source.read_bytes()[:-1])

        with mock.patch.object(shutil, "copyfile", troncature):
            for module in self.packs:
                avant = contenu(self.tmp)
                code, sortie = self.importer(module)
                self.assertEqual(1, code, sortie)
                self.assertIn("incomplète", sortie)
                self.assertEqual(avant, contenu(self.tmp))

    def test_index_invalide_sans_ecrasement(self) -> None:
        for invalide in (b"{", b"{}", b"[42]"):
            arme.INDEX.write_bytes(invalide)
            self.refuser(arme, message="index.json")
