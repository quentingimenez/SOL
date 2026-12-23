"""scripts/installer_carspack.py : voitures d'un gros pack, hors du dépôt Git.

Le script lit un pack (archive .zip ou dossier), ne garde que les voitures de la
sélection et écrit la ressource `carspack` : modèles dans stream/, réglages dans
data/<dossier>/, sons utilisés par ces voitures, fxmanifest.lua explicite et
vehicules.json lu par gf_vehicles. Il ne copie jamais de script du pack.
"""

from __future__ import annotations

import importlib.util
import io
import json
import sys
import tempfile
import unittest
import zipfile
from contextlib import redirect_stderr
from pathlib import Path
from unittest import mock

RACINE = Path(__file__).resolve().parents[1]
SCRIPT = RACINE / "scripts" / "installer_carspack.py"


def charger():
    spec = importlib.util.spec_from_file_location("installer_carspack", SCRIPT)
    module = importlib.util.module_from_spec(spec)
    assert spec.loader is not None
    sys.modules[spec.name] = module  # dataclasses le demande
    spec.loader.exec_module(module)
    return module


def meta(modele: str, son: str) -> str:
    return (
        "<CVehicleModelInfo__InitDataList><InitDatas><Item>"
        f"<modelName>{modele}</modelName><gameName>{modele.upper()}</gameName>"
        f"<audioNameHash>{son}</audioNameHash>"
        "</Item></InitDatas></CVehicleModelInfo__InitDataList>"
    )


# Kit de pièces : un aileron fourni (rs6_spoiler_1.yft), un absent du pack, et
# une pièce sans modèle (bascule d'os, à garder).
CARCOLS = """<?xml version="1.0" encoding="UTF-8"?>
<CVehicleModelInfoVarGlobal>
  <Kits>
    <Item>
      <kitName>1_rs6_modkit</kitName>
      <id value="1" />
      <visibleMods>
        <Item><modelName>rs6_spoiler_1</modelName><type>VMT_SPOILER</type></Item>
        <Item><modelName>rs6_spoiler_absent</modelName><type>VMT_SPOILER</type></Item>
        <Item><modelName /><turnOffBones><Item>misc_a</Item></turnOffBones><type>VMT_CHASSIS</type></Item>
      </visibleMods>
    </Item>
  </Kits>
</CVehicleModelInfoVarGlobal>
"""

FICHIERS = {
    "pack/fxmanifest.lua": "fx_version 'cerulean'",
    "pack/stream/[Audi]/rs6/vehicles.meta": meta("RS6", "AUD1"),
    "pack/stream/[Audi]/rs6/handling.meta": "<h/>",
    "pack/stream/[Audi]/rs6/carcols.meta": CARCOLS,
    "pack/stream/[Audi]/rs6/stream/rs6_spoiler_1.yft": "s",
    "pack/stream/[Audi]/rs6/carvariations.meta": "<v/>",
    "pack/stream/[Audi]/rs6/dlctext.meta": "<d/>",
    "pack/stream/[Audi]/rs6/vehiclelayouts_rs6.meta": "<l/>",
    "pack/stream/[Audi]/rs6/stream/rs6.yft": "x" * 1234,
    "pack/stream/[Audi]/rs6/stream/rs6.ytd": "t",
    "pack/stream/[Audi]/rs6/stream/rs6_hi.yft": "h",
    "pack/stream/[Audi]/rs6/piege.lua": "os.execute('rm -rf /')",
    # Variante déclarée dans le même vehicles.meta, sans son modèle 3D : le jeu
    # ne peut pas la charger (la photo échouerait en boucle).
    "pack/stream/[Audi]/rs6/stream/rs6_extra.ytd": "t",
    "pack/stream/[BMW]/m3/vehicles.meta": meta("m3", "bmw"),
    "pack/stream/[BMW]/m3/stream/m3.yft": "m",
    "pack/stream/[Bugatti]/chiron/vehicles.meta": meta("chiron", "adder"),
    "pack/stream/[Bugatti]/chiron/stream/chiron.yft": "c",
    "pack/stream/[Bugatti]/chiron/stream/chiron.ytd": "c",
    "pack/audioconfig/aud1_game.dat151.rel": "g",
    "pack/audioconfig/aud1_sounds.dat54.rel": "s",
    "pack/audioconfig/aud1_amp.dat10.rel": "a",
    "pack/audioconfig/bmw_game.dat151.rel": "b",
    "pack/sfx/dlc_aud1/aud1.awc": "w",
    "pack/sfx/dlc_bmw/bmw.awc": "w",
}


class InstallerCarspack(unittest.TestCase):
    def setUp(self) -> None:
        self.module = charger()
        self._tmp = tempfile.TemporaryDirectory()
        self.tmp = Path(self._tmp.name)
        self.zip = self.tmp / "pack.zip"
        with zipfile.ZipFile(self.zip, "w") as z:
            for nom, contenu in FICHIERS.items():
                z.writestr(nom, contenu)
        self.selection = self.tmp / "selection.txt"
        self.selection.write_text("# voitures gardées\nrs6, CHIRON\n", encoding="utf-8")
        self.cible = self.tmp / "carspack"

    def tearDown(self) -> None:
        self._tmp.cleanup()

    def installer(self, *extra: str) -> int:
        return self.module.main([str(self.zip), "--selection", str(self.selection),
                                 "--cible", str(self.cible), *extra])

    def test_ne_garde_que_la_selection(self) -> None:
        self.assertEqual(0, self.installer())
        liste = json.loads((self.cible / "vehicules.json").read_text(encoding="utf-8"))
        modeles = {v["model"]: v for v in liste}
        self.assertEqual({"rs6", "chiron"}, set(modeles))
        self.assertEqual("Audi", modeles["rs6"]["marque"])
        self.assertTrue(modeles["rs6"]["caisse"])
        self.assertEqual("rare", modeles["rs6"]["rarete"])
        self.assertEqual("legendaire", modeles["chiron"]["rarete"])
        self.assertEqual("1234", modeles["rs6"]["version"], "taille du .yft, sans relire le modèle en jeu")
        self.assertTrue((self.cible / "stream" / "audi" / "rs6" / "rs6.yft").is_file())
        self.assertFalse(any(self.cible.rglob("m3.yft")), "voiture hors sélection copiée")

    def test_ne_copie_ni_script_ni_meta_inutile(self) -> None:
        self.installer()
        scripts = sorted(p.relative_to(self.cible).as_posix() for p in self.cible.rglob("*.lua"))
        self.assertEqual(["fxmanifest.lua"], scripts, "seul le manifeste généré est du Lua")
        self.assertFalse(any(self.cible.rglob("dlctext.meta")))

    def test_manifeste_explicite_et_sons_utilises_seulement(self) -> None:
        self.installer()
        manifeste = (self.cible / "fxmanifest.lua").read_text(encoding="utf-8")
        self.assertIn("data_file 'HANDLING_FILE' 'data/rs6/handling.meta'", manifeste)
        self.assertIn("data_file 'VEHICLE_METADATA_FILE' 'data/rs6/vehicles.meta'", manifeste)
        self.assertIn("data_file 'VEHICLE_LAYOUTS_FILE' 'data/rs6/vehiclelayouts_rs6.meta'", manifeste)
        self.assertIn("data_file 'AUDIO_SYNTHDATA' 'audioconfig/aud1_amp.dat'", manifeste)
        self.assertIn("data_file 'AUDIO_GAMEDATA' 'audioconfig/aud1_game.dat'", manifeste)
        self.assertIn("data_file 'AUDIO_WAVEPACK' 'sfx/dlc_aud1'", manifeste)
        self.assertIn("'vehicules.json'", manifeste)
        self.assertNotIn("bmw", manifeste)
        self.assertFalse((self.cible / "sfx" / "dlc_bmw").exists(), "son d'une voiture non gardée")

    def test_variante_sans_modele_3d_ignoree(self) -> None:
        texte = meta("RS6", "AUD1").replace("</Item></InitDatas>",
                                             "</Item><Item><modelName>rs6fantome</modelName></Item></InitDatas>")
        with zipfile.ZipFile(self.zip, "w") as z:
            for nom, contenu in FICHIERS.items():
                z.writestr(nom, texte if nom == "pack/stream/[Audi]/rs6/vehicles.meta" else contenu)
        self.selection.write_text("rs6 rs6fantome chiron", encoding="utf-8")
        self.assertEqual(0, self.installer())
        liste = json.loads((self.cible / "vehicules.json").read_text(encoding="utf-8"))
        self.assertEqual(["rs6", "chiron"], [v["model"] for v in liste],
                         "une variante sans son .yft n'est pas proposée en jeu")

    def test_reglages_charges_par_type_fiches_avant_kits_et_variantes(self) -> None:
        # Une variante (carvariations, lien voiture -> kit de pièces) chargée avant
        # la fiche de la voiture (vehicles.meta) est ignorée par le jeu : la
        # voiture n'a alors aucune pièce (kit 65535, mesuré en jeu sur rmodm4).
        self.installer()
        lignes = (self.cible / "fxmanifest.lua").read_text(encoding="utf-8").splitlines()
        types = [l.split("'")[1] for l in lignes if l.startswith("data_file '") and "/" in l and "data/" in l]
        ordre = ["VEHICLE_LAYOUTS_FILE", "HANDLING_FILE", "VEHICLE_METADATA_FILE", "CARCOLS_FILE",
                 "VEHICLE_VARIATION_FILE"]
        rangs = [ordre.index(t) for t in types]
        self.assertEqual(sorted(rangs), rangs, "réglages déclarés par type, dans l'ordre du jeu")
        self.assertIn("VEHICLE_VARIATION_FILE", types)

    def test_pieces_sans_modele_retirees_du_kit(self) -> None:
        # Pack livré sans les modèles de certaines pièces : le jeu les « pose »
        # sans rien afficher (mesuré en jeu sur rmodm4). Elles sont retirées.
        self.installer()
        kit = (self.cible / "data" / "rs6" / "carcols.meta").read_text(encoding="utf-8")
        self.assertIn("rs6_spoiler_1", kit)
        self.assertNotIn("rs6_spoiler_absent", kit)
        self.assertIn("misc_a", kit, "pièce sans modèle (bascule d'os) gardée")

    def test_kit_ignore_les_pieces_vides_ou_non_installees(self) -> None:
        with zipfile.ZipFile(self.zip, "a") as z:
            z.writestr("pack/stream/[Audi]/rs6/stream/rs6_spoiler_absent.yft", "")
            z.writestr("pack/stream/[BMW]/m3/stream/rs6_spoiler_absent.yft", "x")
        self.assertEqual(0, self.installer())
        kit = (self.cible / "data/rs6/carcols.meta").read_text(encoding="utf-8")
        self.assertNotIn("rs6_spoiler_absent", kit)
        self.assertFalse(any(self.cible.rglob("rs6_spoiler_absent.yft")))

    def test_voiture_inconnue_refusee(self) -> None:
        self.selection.write_text("rs6 inexistante\n", encoding="utf-8")
        self.assertEqual(1, self.installer())
        self.assertFalse(self.cible.exists(), "rien ne doit être écrit")

    def test_chemin_qui_sort_du_pack_refuse(self) -> None:
        with zipfile.ZipFile(self.zip, "a") as z:
            z.writestr("pack/stream/[Audi]/rs6/stream/../../../../../evade.yft", "x")
        self.assertEqual(1, self.installer())
        self.assertFalse((self.tmp / "evade.yft").exists())

    def test_essai_n_ecrit_rien(self) -> None:
        self.assertEqual(0, self.installer("--essai"))
        self.assertFalse(self.cible.exists())

    def test_essai_detecte_la_cible_protegee(self) -> None:
        self.cible.mkdir()
        important = self.cible / "important"
        important.write_bytes(b"ancien")
        self.assertEqual(1, self.installer("--essai"))
        self.assertEqual(important.read_bytes(), b"ancien")

    def test_selection_vide_ne_remplace_pas_le_pack(self) -> None:
        self.assertEqual(0, self.installer())
        self.selection.write_text("# vide", encoding="utf-8")
        for options in (("--essai",), ()):
            self.assertEqual(1, self.installer(*options))
            self.assertTrue(any(self.cible.rglob("rs6.yft")))

    def test_refus_renommage_ancien_ou_nouveau_retablit_la_cible(self) -> None:
        self.assertEqual(0, self.installer())
        self.selection.write_text("chiron", encoding="utf-8")
        def instantane():
            return {p.relative_to(self.tmp): p.read_bytes() if p.is_file() else None
                    for p in self.tmp.rglob("*")}

        avant = instantane()
        renommer = Path.rename
        for origine in ("ancien", "nouveau"):
            def refuser(chemin, cible, origine=origine):
                if (origine == "ancien" and chemin == self.cible) or (
                    origine == "nouveau" and cible == self.cible and not any(chemin.rglob("rs6.yft"))
                ):
                    raise PermissionError("pack utilisé")
                return renommer(chemin, cible)

            with self.subTest(origine=origine), mock.patch.object(Path, "rename", refuser):
                self.assertEqual(1, self.installer())
                self.assertEqual(avant, instantane())

    def test_refus_du_retour_arriere_conserve_la_sauvegarde_et_indique_son_chemin(self) -> None:
        self.assertEqual(0, self.installer())
        self.selection.write_text("chiron", encoding="utf-8")
        renommer = Path.rename
        def refuser(chemin, cible):
            if cible == self.cible:
                raise PermissionError("accès refusé")
            return renommer(chemin, cible)

        erreur = io.StringIO()
        with mock.patch.object(Path, "rename", refuser), redirect_stderr(erreur):
            self.assertEqual(1, self.installer())
        secours = list(self.tmp.rglob(self.module.TEMOIN))
        self.assertEqual(1, len(secours), erreur.getvalue())
        self.assertTrue(any(secours[0].parent.rglob("rs6.yft")))
        self.assertIn(str(secours[0].parent), erreur.getvalue())

    def test_interruption_pendant_la_restauration_conserve_le_pack_precedent(self) -> None:
        self.assertEqual(0, self.installer())
        self.selection.write_text("chiron", encoding="utf-8")
        renommer = Path.rename

        def interrompre(chemin, cible):
            if cible == self.cible:
                if any(chemin.rglob("rs6.yft")):
                    raise KeyboardInterrupt
                raise PermissionError("accès refusé")
            return renommer(chemin, cible)

        erreur = io.StringIO()
        with mock.patch.object(Path, "rename", interrompre), redirect_stderr(erreur), \
                self.assertRaises(KeyboardInterrupt):
            self.installer()
        sauvegardes = [p.parent for p in self.tmp.rglob(self.module.TEMOIN) if any(p.parent.rglob("rs6.yft"))]
        self.assertEqual(1, len(sauvegardes))
        self.assertIn(str(sauvegardes[0]), erreur.getvalue())

    def test_modele_trop_long_pour_le_garage(self) -> None:
        nom = "x" * 33
        self.selection.write_text(nom, encoding="utf-8")
        with zipfile.ZipFile(self.zip, "a") as archive:
            archive.writestr("pack/stream/[Audi]/long/vehicles.meta", meta(nom, "AUD1"))
            archive.writestr(f"pack/stream/[Audi]/long/stream/{nom}.yft", "x")
        for options in (("--essai",), ()):
            self.assertEqual(1, self.installer(*options))
            self.assertFalse(self.cible.exists())

    def test_doublons_du_pack_compares_octet_par_octet(self) -> None:
        for contenu, code in (("t", 0), ("z", 1)):
            with self.subTest(contenu=contenu), zipfile.ZipFile(self.zip, "w") as archive:
                for nom, donnees in FICHIERS.items():
                    archive.writestr(nom, donnees)
                archive.writestr("pack/stream/[Bugatti]/chiron/stream/RS6.YTD", contenu)
            self.assertEqual(code, self.installer("--essai"))
            self.assertEqual(code, self.installer())
            self.assertEqual([b"t"], [p.read_bytes() for p in self.cible.rglob("rs6.ytd")])

    def test_deux_reglages_sur_la_meme_destination(self) -> None:
        with zipfile.ZipFile(self.zip, "a") as archive:
            archive.writestr("pack/stream/[Audi]/rs6/autre/handling.meta", "<z/>")
        for options in (("--essai",), ()):
            self.assertEqual(1, self.installer(*options))
            self.assertFalse(self.cible.exists())

    def test_entrees_identiques_ou_distinctes_au_meme_chemin_du_zip(self) -> None:
        for contenu, code in (("t", 0), ("z", 1)):
            with self.subTest(contenu=contenu), zipfile.ZipFile(self.zip, "w") as archive:
                for nom, donnees in FICHIERS.items():
                    archive.writestr(nom, donnees)
                with self.assertWarns(UserWarning):
                    archive.writestr("pack/stream/[Audi]/rs6/stream/rs6.ytd", contenu)
            self.assertEqual(code, self.installer("--essai"))
            self.assertEqual(code, self.installer())
            self.assertEqual([b"t"], [p.read_bytes() for p in self.cible.rglob("rs6.ytd")])

    def test_essai_et_installation_refusent_un_modele_illisible_dans_le_zip(self) -> None:
        self.assertEqual(0, self.installer())
        archive = self.zip.read_bytes()
        self.assertIn(b"x" * 1234, archive)
        # L'archive est lisible. Le contenu d'un modèle échoue au contrôle CRC.
        self.zip.write_bytes(archive.replace(b"x" * 1234, b"z" * 1234))
        for options in (("--essai",), ()):
            self.assertEqual(1, self.installer(*options))
            self.assertEqual([b"x" * 1234], [p.read_bytes() for p in self.cible.rglob("rs6.yft")])

    def test_la_source_dans_la_cible_n_est_pas_supprimee(self) -> None:
        self.assertEqual(0, self.installer())
        self.zip = self.zip.rename(self.cible / "pack.zip")
        for options in (("--essai",), ()):
            self.assertEqual(1, self.installer(*options))
            self.assertTrue(self.zip.exists())

    def test_validation_du_pack_installe_avant_retrait_de_la_sauvegarde(self) -> None:
        self.assertEqual(0, self.installer())
        self.selection.write_text("chiron", encoding="utf-8")
        renommer = Path.rename
        def simuler_perte(chemin, cible):
            resultat = renommer(chemin, cible)
            if cible == self.cible and not any(cible.rglob("rs6.yft")):
                (cible / "vehicules.json").unlink()
            return resultat

        with mock.patch.object(Path, "rename", simuler_perte):
            self.assertEqual(1, self.installer())
        self.assertTrue(any(self.cible.rglob("rs6.yft")))
        self.assertTrue((self.cible / "vehicules.json").exists())

    def test_modele_modifie_depuis_la_planification_ne_remplace_pas_le_pack(self) -> None:
        self.assertEqual(0, self.installer())
        source = self.tmp / "source"
        source.mkdir()
        (source / "vehicles.meta").write_text(meta("temoin", "adder"), encoding="utf-8")
        modele = source / "temoin.yft"
        for contenu in (b"", b"z" * 1704):
            with self.subTest(taille=len(contenu)):
                modele.write_bytes(b"x" * 1704)
                pack = self.module.Pack(source)
                plan = self.module.planifier(pack, [self.module.voitures_du_pack(pack)["temoin"]])
                modele.write_bytes(contenu)
                with self.assertRaises(self.module.ErreurPack):
                    self.module.ecrire(pack, plan, self.cible)
                self.assertEqual([b"x" * 1234], [p.read_bytes() for p in self.cible.rglob("rs6.yft")])
                self.assertFalse(any(self.cible.rglob("temoin.yft")))

    def test_perte_ou_alteration_des_fichiers_installes_retablit_tout_le_pack(self) -> None:
        self.assertEqual(0, self.installer())
        def fichiers():
            return {p.relative_to(self.cible): p.read_bytes() for p in self.cible.rglob("*") if p.is_file()}

        ancienne = fichiers()
        renommer = Path.rename
        for nom, supprimer in (("chiron.yft", True), ("vehicles.meta", True), ("chiron.ytd", False),
                               ("carcols.meta", False), ("aud1.awc", False)):
            self.selection.write_text("rs6" if nom in ("carcols.meta", "aud1.awc") else "chiron", encoding="utf-8")
            def simuler_perte(chemin, cible, nom=nom, supprimer=supprimer):
                resultat = renommer(chemin, cible)
                if cible == self.cible and chemin.name == "nouveau":
                    fichier = next(cible.rglob(nom))
                    if supprimer:
                        fichier.unlink()
                    else:
                        fichier.write_bytes(b"z" * fichier.stat().st_size)
                return resultat

            with self.subTest(nom=nom), mock.patch.object(Path, "rename", simuler_perte):
                self.assertEqual(1, self.installer())
                self.assertEqual(ancienne, fichiers())

    def test_reinstallation_remplace_seulement_un_dossier_genere(self) -> None:
        self.assertEqual(0, self.installer())
        self.selection.write_text("chiron\n", encoding="utf-8")
        self.assertEqual(0, self.installer())
        self.assertFalse(any(self.cible.rglob("rs6.yft")), "ancienne voiture restée")
        autre = self.tmp / "autre"
        autre.mkdir()
        (autre / "important.txt").write_text("à garder", encoding="utf-8")
        code = self.module.main([str(self.zip), "--selection", str(self.selection), "--cible", str(autre)])
        self.assertEqual(1, code, "un dossier non généré par le script ne doit jamais être vidé")
        self.assertTrue((autre / "important.txt").is_file())


if __name__ == "__main__":
    unittest.main()
