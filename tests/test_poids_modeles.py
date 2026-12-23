"""Poids en mémoire des modèles 3D (scripts/poids_modeles.py).

Un fichier de quelques Mo sur le disque peut prendre 200 Mio dans le jeu : le
poids se lit dans l'en-tête RSC7. Ces tests couvrent la lecture de l'en-tête,
les réglages, le refus des scripts d'ajout, le rapport, et le contrôle du dépôt
(aucun nouveau modèle trop lourd, aucune exception inutile).
"""

from __future__ import annotations

import contextlib
import importlib.util
import io
import json
import random
import shutil
import struct
import subprocess
import sys
import tempfile
import unittest
import zlib
from pathlib import Path
from types import ModuleType
from unittest import mock

from outils import exiger

RACINE = Path(__file__).resolve().parents[1]
SCRIPTS = RACINE / "scripts"
sys.path.insert(0, str(SCRIPTS))

import poids_modeles as P

MIO = 1024 * 1024
# Drapeaux de pages : 4 bits bas = taille de base, bit 27 = une page de base.
D_512 = 1 << 27  # 512 octets
D_16 = (1 << 27) | 15  # 16 Mio
D_32 = (1 << 26) | 15  # 32 Mio
D_48 = D_16 | D_32  # 48 Mio
D_64 = (1 << 25) | 15  # 64 Mio
ARMES = "[sol]/gf_weapons/stream"
VOITURES = "[sol]/gf_vehicles/stream"


def rsc7(forme: int = 0, textures: int = 0, corps: bytes = b"") -> bytes:
    return b"RSC7" + struct.pack("<III", 13, forme, textures) + corps


def charger(nom: str) -> ModuleType:
    spec = importlib.util.spec_from_file_location(f"{nom}_poids", SCRIPTS / f"{nom}.py")
    assert spec is not None and spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def ecrire(chemin: Path, contenu: bytes | str) -> Path:
    chemin.parent.mkdir(parents=True, exist_ok=True)
    if isinstance(contenu, str):
        chemin.write_text(contenu, encoding="utf-8", newline="\n")
    else:
        chemin.write_bytes(contenu)
    return chemin


def photo(dossier: Path) -> dict[str, bytes]:
    """Contenu complet d'un dossier, pour prouver que rien n'a été écrit."""
    return {
        p.relative_to(dossier).as_posix(): p.read_bytes()
        for p in sorted(dossier.rglob("*"))
        if p.is_file()
    }


def lancer(module: ModuleType, *arguments: str) -> tuple[int, str, str]:
    sortie, erreurs = io.StringIO(), io.StringIO()
    with (
        contextlib.redirect_stdout(sortie),
        contextlib.redirect_stderr(erreurs),
        mock.patch.object(sys, "argv", [module.__name__, *arguments]),
    ):
        code = module.main()
    return code, sortie.getvalue(), erreurs.getvalue()


def reglages(avertir: int = 16, refuser: int = 32, **exceptions: int) -> P.Reglages:
    return P.Reglages(avertir * MIO, refuser * MIO, dict(exceptions))


def poids(forme: int = 0, textures: int = 0, disque: int = 100) -> P.Poids:
    return P.Poids(forme, textures, disque)


class LectureEntete(unittest.TestCase):
    def test_chaque_champ_de_pages_compte(self) -> None:
        # (premier bit du champ, plus grande valeur, pages de base par unité)
        champs = (
            (27, 1, 1), (26, 1, 2), (25, 1, 4), (24, 1, 8), (17, 127, 16),
            (11, 63, 32), (7, 15, 64), (5, 3, 128), (4, 1, 256),
        )
        for bit, maximum, pages in champs:
            for valeur in (1, maximum):
                for base in (0, 4, 15):
                    with self.subTest(bit=bit, valeur=valeur, base=base):
                        attendu = (512 << base) * pages * valeur
                        self.assertEqual(attendu, P.taille_pages((valeur << bit) | base))

    def test_les_champs_s_additionnent(self) -> None:
        tous = sum(
            valeur << bit
            for bit, valeur in (
                (27, 1), (26, 1), (25, 1), (24, 1), (17, 127), (11, 63), (7, 15), (5, 3), (4, 1),
            )
        )
        attendu = 512 * (1 + 2 + 4 + 8 + 127 * 16 + 63 * 32 + 15 * 64 + 3 * 128 + 256)
        self.assertEqual(attendu, P.taille_pages(tous))
        # Les quatre bits du haut ne sont pas des pages.
        self.assertEqual(0, P.taille_pages(0xF0000000))
        self.assertEqual(0, P.taille_pages(0))

    def test_forme_et_textures_sont_separees(self) -> None:
        self.assertEqual((16 * MIO, 512), P.lire_entete(rsc7(D_16, D_512)))
        self.assertEqual((0, 64 * MIO), P.lire_entete(rsc7(0, D_64)))

    def test_fichier_qui_n_est_pas_un_modele(self) -> None:
        cas = {
            "vide": b"",
            "tronque": rsc7(D_16, D_16)[:15],
            "autre": b"FXAP" + bytes(12),
            "rsc8": b"RSC8" + bytes(12),
            "pointeur lfs": b"version https://git-lfs",
        }
        for nom, donnees in cas.items():
            with self.subTest(cas=nom):
                self.assertIsNone(P.lire_entete(donnees))

    def test_octets_au_hasard_jamais_d_exception(self) -> None:
        graine = 0x5C2
        hasard = random.Random(graine)
        for essai in range(2000):
            repere = f"graine {graine:#x}, essai {essai}"
            brut = hasard.randbytes(hasard.randrange(0, 40))
            if essai % 2:
                brut = b"RSC7" + brut
            lu = P.lire_entete(brut)
            if brut[:4] == b"RSC7" and len(brut) >= 16:
                self.assertIsNotNone(lu, repere)
                self.assertTrue(all(v >= 0 and v % 512 == 0 for v in lu), repere)
            else:
                self.assertIsNone(lu, repere)

    def test_la_taille_annoncee_est_celle_du_fichier_decompresse(self) -> None:
        """Oracle indépendant : le vrai fichier, une fois décompressé."""
        vrais = [
            f
            for f in sorted((P.RESSOURCES / VOITURES).glob("*.y*"))
            if f.stat().st_size < 400_000
        ]
        self.assertGreater(len(vrais), 20, "modèles de gf_vehicles absents de la copie")
        for fichier in vrais:
            with self.subTest(fichier=fichier.name):
                donnees = fichier.read_bytes()
                forme, textures = P.lire_entete(donnees)
                self.assertEqual(len(zlib.decompress(donnees[16:], -15)), forme + textures)


class LectureReglages(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.fichier = self.tmp / "poids_modeles.json"

    def lire(self, contenu: object) -> P.Reglages:
        texte = contenu if isinstance(contenu, str) else json.dumps(contenu)
        self.fichier.write_text(texte, encoding="utf-8")
        return P.lire_reglages(self.fichier)

    def test_seuils_et_exceptions_viennent_du_fichier(self) -> None:
        lus = self.lire({
            "avertir_mio": 8,
            "refuser_mio": 24,
            "exceptions_octets": {"a/stream/x.ytd": 30 * MIO},
        })
        self.assertEqual(8 * MIO, lus.avertir)
        self.assertEqual(24 * MIO, lus.refuser)
        self.assertEqual({"a/stream/x.ytd": 30 * MIO}, lus.exceptions)

    def test_seuils_egaux_acceptes(self) -> None:
        lus = self.lire({"avertir_mio": 16, "refuser_mio": 16, "exceptions_octets": {}})
        self.assertEqual(16 * MIO, lus.refuser)

    def test_reglages_faux_refuses_en_clair(self) -> None:
        bon = {"avertir_mio": 16, "refuser_mio": 32, "exceptions_octets": {}}
        faux = {
            "json": "{",
            "liste": [],
            "nombre": 5,
            "liste des cles": list(bon),
            "cle absente": {"avertir_mio": 16, "exceptions_octets": {}},
            "cle en trop": {**bon, "autre": 1},
            "texte": {**bon, "refuser_mio": "32"},
            "booleen": {**bon, "avertir_mio": True},
            "zero": {**bon, "avertir_mio": 0},
            "negatif": {**bon, "avertir_mio": -1},
            "inverses": {**bon, "avertir_mio": 33},
            "exceptions liste": {**bon, "exceptions_octets": []},
            "poids texte": {**bon, "exceptions_octets": {"a/x.ytd": "1"}},
            "poids booleen": {**bon, "exceptions_octets": {"a/x.ytd": True}},
        }
        for nom, contenu in faux.items():
            with self.subTest(cas=nom), self.assertRaisesRegex(ValueError, "poids_modeles.json"):
                self.lire(contenu)

    def test_fichier_absent(self) -> None:
        with self.assertRaisesRegex(ValueError, "poids_modeles.json"):
            P.lire_reglages(self.fichier)


class ReglesDuControle(unittest.TestCase):
    """Règle pure : mesures + réglages -> erreurs et modèles non vérifiés."""

    A = "r/stream/a.ytd"

    def une_erreur(self, mesures: dict, regles: P.Reglages, *mots: str) -> None:
        controle = P.controler(mesures, regles, set())
        self.assertEqual(1, len(controle.erreurs), controle.erreurs)
        for mot in mots:
            self.assertIn(mot, controle.erreurs[0])

    def test_exactement_au_seuil_est_accepte(self) -> None:
        controle = P.controler({self.A: poids(0, 32 * MIO)}, reglages(), set())
        self.assertEqual([], controle.erreurs)
        self.assertEqual([], controle.non_verifies)

    def test_un_octet_de_trop_est_refuse(self) -> None:
        self.une_erreur(
            {self.A: poids(1, 32 * MIO)}, reglages(),
            self.A, "trop lourd", "32,0 Mio", "docs/ajouter-un-modele.md",
        )

    def test_exception_exacte_acceptee(self) -> None:
        mesures = {self.A: poids(0, 40 * MIO)}
        controle = P.controler(mesures, reglages(**{self.A: 40 * MIO}), set())
        self.assertEqual([], controle.erreurs)

    def test_exception_d_un_autre_fichier_ne_couvre_pas(self) -> None:
        mesures = {self.A: poids(0, 40 * MIO), "r/stream/b.ytd": poids(0, 40 * MIO)}
        self.une_erreur(mesures, reglages(**{self.A: 40 * MIO}), "r/stream/b.ytd")

    def test_un_fichier_excepte_ne_peut_pas_grossir(self) -> None:
        mesures = {self.A: poids(1, 40 * MIO)}
        self.une_erreur(mesures, reglages(**{self.A: 40 * MIO}), self.A, "grossi")

    def test_un_fichier_excepte_allege_baisse_son_exception(self) -> None:
        mesures = {self.A: poids(0, 39 * MIO)}
        self.une_erreur(mesures, reglages(**{self.A: 40 * MIO}), self.A, "allégé", "--nettoyer")

    def test_un_octet_de_moins_suffit_a_baisser_l_exception(self) -> None:
        mesures = {self.A: poids(0, 40 * MIO - 1)}
        self.une_erreur(mesures, reglages(**{self.A: 40 * MIO}), self.A, "allégé")

    def test_exception_devenue_inutile(self) -> None:
        mesures = {self.A: poids(0, 32 * MIO)}
        self.une_erreur(mesures, reglages(**{self.A: 40 * MIO}), self.A, "inutile", "--nettoyer")

    def test_exception_d_un_fichier_supprime(self) -> None:
        self.une_erreur({}, reglages(**{self.A: 40 * MIO}), self.A, "inutile")

    def test_fichier_illisible_refuse(self) -> None:
        self.une_erreur({self.A: None}, reglages(**{self.A: 40 * MIO}), self.A, "illisible")

    def test_fichier_hors_copie_est_non_verifie_pas_bon(self) -> None:
        hors_copie = {"r/stream/b.ytd", self.A}
        controle = P.controler({}, reglages(**{self.A: 40 * MIO}), hors_copie)
        self.assertEqual([], controle.erreurs)
        self.assertEqual([self.A, "r/stream/b.ytd"], controle.non_verifies)

    def test_copie_partielle_un_nouveau_fichier_present_reste_controle(self) -> None:
        mesures = {"r/stream/neuf.ytd": poids(0, 33 * MIO)}
        controle = P.controler(mesures, reglages(), {self.A})
        self.assertEqual(1, len(controle.erreurs))
        self.assertIn("neuf.ytd", controle.erreurs[0])

    def test_fichier_present_n_est_jamais_non_verifie(self) -> None:
        controle = P.controler({self.A: poids(0, MIO)}, reglages(), {self.A})
        self.assertEqual([], controle.non_verifies)


class MesureDuDossier(unittest.TestCase):
    def setUp(self) -> None:
        self.base = Path(self.enterContext(tempfile.TemporaryDirectory()))

    def test_tous_les_modeles_sauf_hors_git(self) -> None:
        ecrire(self.base / "[g]" / "a" / "stream" / "x.ytd", rsc7(0, D_16))
        ecrire(self.base / "[g]" / "a" / "stream" / "sous" / "Y.YDR", rsc7(D_512, 0))
        ecrire(self.base / "[g]" / "a" / "stream" / "lisez.txt", "non")
        ecrire(self.base / "carspack" / "stream" / "z.yft", rsc7(0, D_64))
        mesures = P.mesurer(self.base)
        self.assertEqual({"[g]/a/stream/x.ytd", "[g]/a/stream/sous/Y.YDR"}, set(mesures))
        self.assertEqual(P.Poids(0, 16 * MIO, 16), mesures["[g]/a/stream/x.ytd"])

    def test_chaque_famille_de_modele_est_mesuree(self) -> None:
        for extension in (".ydr", ".ytd", ".yft", ".ydd", ".ybn", ".ycd"):
            ecrire(self.base / "a" / "stream" / f"x{extension}", rsc7(D_512))
        self.assertEqual(6, len(P.mesurer(self.base)))

    def test_fichier_illisible(self) -> None:
        ecrire(self.base / "a" / "stream" / "x.ytd", b"FXAP")
        self.assertEqual({"a/stream/x.ytd": None}, P.mesurer(self.base))


class CopiePartielle(unittest.TestCase):
    """Sans les modèles sur le disque, le contrôle dit « non vérifié »."""

    LOURD = "[g]/a/stream/lourd.ytd"

    def setUp(self) -> None:
        self.racine = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.ressources = self.racine / "server-data" / "resources"
        self.reglages = reglages(**{self.LOURD: 64 * MIO})
        self.a = self.ressources / "[g]" / "a" / "stream"
        ecrire(self.a / "lourd.ytd", rsc7(0, D_64))
        ecrire(self.ressources / "[g]" / "b" / "stream" / "leger.ytd", rsc7(0, D_512))

    def git(self, *arguments: str) -> None:
        executable = shutil.which("git")
        exiger(self, "git", executable)
        subprocess.run(
            [executable, "-c", "user.name=t", "-c", "user.email=t@t", *arguments],
            cwd=self.racine,
            check=True,
            capture_output=True,
        )

    def depot_git(self) -> None:
        self.git("init", "-q")
        self.git("add", "-A")

    def exclure_a(self) -> None:
        self.depot_git()
        self.git("commit", "-qm", "x")
        self.git("sparse-checkout", "set", "--no-cone", "/*", "!/server-data/resources/*g*/a/stream/*")
        self.assertFalse((self.a / "lourd.ytd").exists())

    def controler(self) -> P.Controle:
        return P.controler_depot(self.racine, self.reglages)

    def test_copie_complete_avec_git(self) -> None:
        self.depot_git()
        controle = self.controler()
        self.assertEqual([], controle.erreurs)
        self.assertEqual([], controle.non_verifies)

    def test_git_dit_que_le_fichier_est_hors_de_la_copie(self) -> None:
        self.exclure_a()
        controle = self.controler()
        self.assertEqual([], controle.erreurs)
        self.assertEqual([self.LOURD], controle.non_verifies)

    def test_fichier_hors_copie_sans_exception_est_compte_aussi(self) -> None:
        ecrire(self.a / "leger2.ytd", rsc7(0, D_512))
        ecrire(self.a / "notes.txt", "pas un modèle")
        self.exclure_a()
        self.assertEqual(["[g]/a/stream/leger2.ytd", self.LOURD], self.controler().non_verifies)

    def test_git_dit_que_le_fichier_est_suivi_mais_supprime_du_disque(self) -> None:
        self.depot_git()
        shutil.rmtree(self.a)
        controle = self.controler()
        self.assertEqual([], controle.non_verifies)
        self.assertEqual(1, len(controle.erreurs))
        self.assertIn("inutile", controle.erreurs[0])

    def test_sans_git_dossier_de_modeles_vide(self) -> None:
        shutil.rmtree(self.a)
        controle = self.controler()
        self.assertEqual([], controle.erreurs)
        self.assertEqual([self.LOURD], controle.non_verifies)

    def test_sans_git_dossier_de_modeles_present(self) -> None:
        ecrire(self.a / "autre.ytd", rsc7(0, D_512))
        (self.a / "lourd.ytd").unlink()
        controle = self.controler()
        self.assertEqual([], controle.non_verifies)
        self.assertEqual(1, len(controle.erreurs))
        self.assertIn("inutile", controle.erreurs[0])


class Nettoyage(unittest.TestCase):
    def test_retire_et_abaisse_mais_n_ajoute_jamais(self) -> None:
        depart = reglages(**{
            "garde.ytd": 40 * MIO,
            "allege.ytd": 60 * MIO,
            "bon.ytd": 60 * MIO,
            "grossi.ytd": 40 * MIO,
            "parti.ytd": 50 * MIO,
            "hors.ytd": 50 * MIO,
            "casse.ytd": 50 * MIO,
        })
        mesures = {
            "garde.ytd": poids(0, 40 * MIO),
            "allege.ytd": poids(0, 48 * MIO),
            "bon.ytd": poids(0, 32 * MIO),
            "grossi.ytd": poids(0, 90 * MIO),
            "neuf.ytd": poids(0, 90 * MIO),
            "casse.ytd": None,
        }
        propres = P.nettoyer(mesures, depart, {"hors.ytd"})
        self.assertEqual(
            {
                "garde.ytd": 40 * MIO,
                "allege.ytd": 48 * MIO,
                "grossi.ytd": 40 * MIO,
                "hors.ytd": 50 * MIO,
                "casse.ytd": 50 * MIO,
            },
            propres.exceptions,
        )
        self.assertEqual((depart.avertir, depart.refuser), (propres.avertir, propres.refuser))

    def test_texte_ecrit_relu_a_l_identique(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            fichier = Path(tmp) / "poids_modeles.json"
            texte = P.texte_reglages(reglages(**{"b.ytd": 2, "a.ytd": 1}))
            fichier.write_text(texte, encoding="utf-8")
            relus = P.lire_reglages(fichier)
            self.assertEqual(["a.ytd", "b.ytd"], list(relus.exceptions))
            self.assertEqual((16 * MIO, 32 * MIO), (relus.avertir, relus.refuser))


class Rapport(unittest.TestCase):
    def setUp(self) -> None:
        self.racine = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.ressources = self.racine / "server-data" / "resources"
        self.base = self.ressources / "[sol]" / "gf_weapons"
        stream, data = self.base / "stream", self.base / "data"
        ecrire(stream / "w_ar_test.ydr", rsc7(D_16, 0))
        ecrire(stream / "w_ar_test+hi.ytd", rsc7(0, D_64, bytes(2_000_000)))
        ecrire(stream / "w_ar_test_mag1.ytd", rsc7(0, D_32))
        ecrire(stream / "orphelin.ytd", rsc7(0, D_48))
        ecrire(stream / "casse.ytd", b"x")
        ecrire(data / "WEAPON_TEST" / "weapons.meta", "<Model>w_ar_TEST</Model>")
        ecrire(
            data / "WEAPON_TEST" / "components" / "C1" / "weaponcomponents.meta",
            "<Model> w_ar_test_mag1 </Model>",
        )
        ecrire(data / "WEAPON_AUTRE" / "weaponarchetypes.meta", "<txdName>w_ar_test_mag1</txdName>")
        self.fichier = ecrire(self.racine / "poids_modeles.json", P.texte_reglages(reglages()))

    def rapport(self, *arguments: str) -> tuple[int, str, str]:
        with mock.patch.object(P, "REGLAGES", self.fichier):
            return lancer(P, "--ressources", str(self.ressources), *arguments)

    def test_classement_memoire_disque_et_arme(self) -> None:
        code, sortie, _ = self.rapport()
        self.assertEqual(0, code)
        lignes = [x for x in sortie.splitlines() if ".y" in x and "casse" not in x]
        noms = [next(mot for mot in ligne.split() if ".y" in mot) for ligne in lignes]
        self.assertEqual(["w_ar_test+hi.ytd", "orphelin.ytd", "w_ar_test_mag1.ytd"], noms)
        self.assertRegex(lignes[0], r"64,0 .*2,0 .*WEAPON_TEST")
        self.assertRegex(lignes[1], r"48,0 .*inconnue")
        self.assertRegex(lignes[2], r"32,0 .*WEAPON_AUTRE, WEAPON_TEST")

    def test_le_seuil_se_regle(self) -> None:
        self.assertNotIn("w_ar_test.ydr", self.rapport()[1])
        self.assertIn("w_ar_test.ydr", self.rapport("--seuil", "0")[1])

    def test_la_limite_se_regle(self) -> None:
        sortie = self.rapport("--limite", "1")[1]
        self.assertIn("w_ar_test+hi.ytd", sortie)
        self.assertNotIn("orphelin.ytd", sortie)
        self.assertIn("2 autre(s)", sortie)
        sortie = self.rapport("--limite", "0")[1]
        self.assertIn("w_ar_test_mag1.ytd", sortie)
        self.assertNotIn("autre(s)", sortie)

    def test_suffixe_hi_des_modeles(self) -> None:
        """« _hi » et « +hi » sont la version proche du même modèle."""
        ecrire(self.base / "stream" / "w_ar_test_hi.ydr", rsc7(D_64, 0))
        ligne = next(x for x in self.rapport()[1].splitlines() if "w_ar_test_hi.ydr" in x)
        self.assertIn("WEAPON_TEST", ligne)

    def test_les_fichiers_illisibles_sont_signales(self) -> None:
        self.assertRegex(self.rapport()[1], r"llisible.*casse\.ytd")

    def test_totaux_par_palier(self) -> None:
        sortie = self.rapport()[1]
        self.assertIn("4 modèles, 0,2 Gio en mémoire", sortie)
        self.assertRegex(sortie, r"plus de 16 Mio : 3\b")
        self.assertRegex(sortie, r"plus de 32 Mio : 2\b")
        self.assertRegex(sortie, r"plus de 64 Mio : 0\b")

    def test_aucun_modele_est_une_erreur_claire(self) -> None:
        shutil.rmtree(self.base / "stream")
        code, _, erreurs = self.rapport()
        self.assertEqual(1, code)
        self.assertIn("Aucun modèle", erreurs)
        self.assertIn("--ressources", erreurs)

    def test_reglages_illisibles(self) -> None:
        self.fichier.write_text("{", encoding="utf-8")
        code, _, erreurs = self.rapport()
        self.assertEqual(1, code)
        self.assertIn("poids_modeles.json", erreurs)

    def test_copie_partielle_annoncee(self) -> None:
        absent = "[sol]/gf_vehicles/stream/auto.ytd"
        self.fichier.write_text(P.texte_reglages(reglages(**{absent: 60 * MIO})), encoding="utf-8")
        code, _, erreurs = self.rapport()
        self.assertEqual(0, code)
        self.assertIn("copie partielle", erreurs)

    def test_nettoyer_ecrit_le_fichier(self) -> None:
        orphelin, parti = f"{ARMES}/orphelin.ytd", f"{ARMES}/parti.ytd"
        depart = reglages(**{orphelin: 60 * MIO, parti: 60 * MIO})
        self.fichier.write_text(P.texte_reglages(depart), encoding="utf-8")
        code, sortie, _ = self.rapport("--nettoyer")
        self.assertEqual(0, code)
        self.assertEqual({orphelin: 48 * MIO}, P.lire_reglages(self.fichier).exceptions)
        self.assertIn(parti, sortie)
        self.assertIn(orphelin, sortie)

    def test_sans_nettoyer_rien_n_est_ecrit(self) -> None:
        avant = photo(self.racine)
        self.rapport()
        self.assertEqual(avant, photo(self.racine))


class AjoutArme(unittest.TestCase):
    """ajouter_arme.py refuse un fichier trop lourd avant d'écrire quoi que ce soit."""

    def setUp(self) -> None:
        self.tmp = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.module = charger("ajouter_arme")
        self.depot = self.tmp / "depot"
        base = self.depot / "gf_weapons"
        ecrire(base / "fxmanifest.lua", "files {\n    'data/index.json',\n}\n")
        ecrire(base / "data" / "index.json", "[]\n")
        config = "Config = {}\nConfig.Weapons = {\n}\n"
        config = ecrire(self.depot / "gf_core" / "config.lua", config)
        self.pack = self.tmp / "pack"
        ecrire(
            self.pack / "weapons.meta",
            "<Name>WEAPON_TEST</Name><Model>w_ar_test</Model><Group>GROUP_RIFLE</Group>",
        )
        self.reglages = ecrire(self.tmp / "poids_modeles.json", P.texte_reglages(reglages()))
        chemins = {
            "RESSOURCE": base,
            "MANIFESTE": base / "fxmanifest.lua",
            "INDEX": base / "data" / "index.json",
            "CONFIG_CORE": config,
            "PHOTOS": self.depot / "photos",
        }
        for nom, valeur in chemins.items():
            self.enterContext(mock.patch.object(self.module, nom, valeur))
        self.enterContext(mock.patch.object(P, "REGLAGES", self.reglages))

    def regler(self, regles: P.Reglages) -> None:
        self.reglages.write_text(P.texte_reglages(regles), encoding="utf-8")

    def ajouter(self, *options: str) -> tuple[int, str, str]:
        return lancer(self.module, str(self.pack), *options)

    def stream(self, nom: str, contenu: bytes) -> None:
        ecrire(self.pack / "stream" / nom, contenu)

    def test_arme_legere_ajoutee_sans_avertissement(self) -> None:
        self.stream("w_ar_test.ydr", rsc7(0, D_16))
        code, sortie, erreurs = self.ajouter()
        self.assertEqual((0, ""), (code, erreurs))
        self.assertNotIn("! w_ar_test.ydr", sortie)
        self.assertIn("1 fichier(s) 3D (16,0 Mio en mémoire)", sortie)
        self.assertTrue((self.depot / "gf_weapons" / "stream" / "w_ar_test.ydr").is_file())

    def test_entre_les_deux_seuils_averti_mais_ajoute(self) -> None:
        self.stream("w_ar_test.ydr", rsc7(D_512, D_16))
        code, sortie, _ = self.ajouter()
        self.assertEqual(0, code)
        self.assertRegex(sortie, r"! w_ar_test\.ydr : 16,0 Mio en mémoire")
        self.assertIn("textures lourdes", sortie)

    def test_exactement_au_refus_est_seulement_averti(self) -> None:
        self.stream("w_ar_test.ydr", rsc7(0, D_32))
        self.assertEqual(0, self.ajouter()[0])

    def test_trop_lourd_refuse_et_rien_n_est_ecrit(self) -> None:
        self.stream("w_ar_test.ydr", rsc7(D_512, 0))
        self.stream("w_ar_test.ytd", rsc7(D_512, D_32))
        avant = photo(self.depot)
        for options in ((), ("--essai",)):
            with self.subTest(options=options):
                code, sortie, erreurs = self.ajouter(*options)
                self.assertEqual(1, code)
                self.assertEqual(avant, photo(self.depot))
                self.assertEqual("", sortie)
                for mot in (
                    "Refusé", "w_ar_test.ytd", "32,0 Mio", "Que faire", "1024", "512",
                    "scripts/poids_modeles.json", f'"{ARMES}/w_ar_test.ytd": {32 * MIO + 512}',
                ):
                    self.assertIn(mot, erreurs)
                self.assertNotIn("w_ar_test.ydr", erreurs)

    def test_le_conseil_vise_ce_qui_pese(self) -> None:
        self.stream("w_ar_test.ydr", rsc7(D_64, D_512))
        erreurs = self.ajouter()[2]
        self.assertIn("simplifier la forme 3D", erreurs)
        self.assertNotIn("réduire les textures", erreurs)
        self.stream("w_ar_test.ydr", rsc7(D_512, D_64))
        erreurs = self.ajouter()[2]
        self.assertIn("réduire les textures", erreurs)
        self.assertNotIn("simplifier la forme 3D", erreurs)

    def test_taille_disque_petite_n_excuse_rien(self) -> None:
        """Comme w_pi_rmg40incognito_mag6.ytd (8,5 Mo sur le disque, 199 Mio en mémoire) : ici synthétique."""
        self.stream("w_ar_test.ydr", rsc7(0, D_64 | D_16))
        self.assertLess((self.pack / "stream" / "w_ar_test.ydr").stat().st_size, 100)
        self.assertEqual(1, self.ajouter()[0])

    def test_gros_sur_le_disque_mais_leger_en_memoire(self) -> None:
        self.stream("w_ar_test.ytd", rsc7(0, D_512, bytes(17 * MIO)))
        self.stream("w_ar_test.ydr", rsc7(0, D_512))
        code, sortie, _ = self.ajouter("--essai")
        self.assertEqual(0, code)
        # La limite de 4 Mo sur le disque (textures_lourdes) reste une règle à part.
        self.assertNotIn("forme 3D lourde", sortie)
        self.assertIn("--accepter-textures-lourdes", sortie)
        self.assertIn("refusé", sortie)
        self.assertEqual(1, self.ajouter()[0])
        self.assertEqual(0, self.ajouter("--accepter-textures-lourdes")[0])

    def test_modele_illisible_refuse(self) -> None:
        self.stream("w_ar_test.ydr", b"FXAP" + bytes(40))
        avant = photo(self.depot)
        code, _, erreurs = self.ajouter()
        self.assertEqual(1, code)
        for mot in ("w_ar_test.ydr : modèle illisible", "Que faire", "OpenIV"):
            self.assertIn(mot, erreurs)
        # Une exception de poids ne rend pas le fichier lisible : elle n'est pas proposée.
        self.assertNotIn("exceptions_octets", erreurs)
        self.assertEqual(avant, photo(self.depot))

    def test_le_seuil_se_regle(self) -> None:
        self.stream("w_ar_test.ydr", rsc7(0, D_16))
        self.regler(reglages(4, 8))
        code, _, erreurs = self.ajouter()
        self.assertEqual(1, code)
        self.assertIn("8 Mio", erreurs)

    def test_exception_ecrite_laisse_passer_avec_un_avertissement(self) -> None:
        self.stream("W_AR_TEST.ydr", rsc7(0, D_64))
        self.regler(reglages(**{f"{ARMES}/w_ar_test.ydr": 64 * MIO}))
        code, sortie, _ = self.ajouter()
        self.assertEqual(0, code)
        self.assertRegex(sortie, r"! w_ar_test\.ydr : 64,0 Mio")

    def test_exception_plus_petite_que_le_fichier(self) -> None:
        self.stream("w_ar_test.ydr", rsc7(0, D_64))
        self.regler(reglages(**{f"{ARMES}/w_ar_test.ydr": 64 * MIO - 1}))
        self.assertEqual(1, self.ajouter()[0])

    def test_reglages_casses(self) -> None:
        self.stream("w_ar_test.ydr", rsc7(0, D_16))
        self.reglages.write_text("{", encoding="utf-8")
        avant = photo(self.depot)
        code, _, erreurs = self.ajouter()
        self.assertEqual(1, code)
        self.assertIn("poids_modeles.json", erreurs)
        self.assertEqual(avant, photo(self.depot))


class AjoutVehicule(unittest.TestCase):
    """ajouter_vehicule.py a la même règle, avant sa première copie."""

    def setUp(self) -> None:
        self.tmp = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.module = charger("ajouter_vehicule")
        self.base = self.tmp / "gf_vehicles"
        ecrire(self.base / "fxmanifest.lua", "files {\n}\n")
        ecrire(self.base / "config.lua", "Config = {}\nConfig.Vehicles = {\n}\n")
        self.pack = self.tmp / "pack"
        ecrire(self.pack / "vehicles.meta", "<modelName>auto</modelName>")
        self.reglages = ecrire(self.tmp / "poids_modeles.json", P.texte_reglages(reglages()))
        chemins = {
            "RESSOURCE": self.base,
            "MANIFESTE": self.base / "fxmanifest.lua",
            "CONFIG": self.base / "config.lua",
        }
        for nom, valeur in chemins.items():
            self.enterContext(mock.patch.object(self.module, nom, valeur))
        self.enterContext(mock.patch.object(P, "REGLAGES", self.reglages))

    def ajouter(self, *options: str) -> tuple[int, str, str]:
        return lancer(self.module, str(self.pack), *options)

    def test_trop_lourd_refuse_et_rien_n_est_ecrit(self) -> None:
        ecrire(self.pack / "stream" / "auto.yft", rsc7(D_512, 0))
        ecrire(self.pack / "stream" / "auto.ytd", rsc7(0, D_64))
        avant = photo(self.base)
        for options in ((), ("--essai",)):
            with self.subTest(options=options):
                code, sortie, erreurs = self.ajouter(*options)
                self.assertEqual(1, code)
                self.assertEqual(avant, photo(self.base))
                self.assertEqual("", sortie)
                self.assertIn("Refusé", erreurs)
                self.assertIn(f'"{VOITURES}/auto.ytd": {64 * MIO}', erreurs)

    def test_entre_les_deux_seuils_averti(self) -> None:
        ecrire(self.pack / "stream" / "auto.yft", rsc7(D_32, 0))
        code, sortie, _ = self.ajouter()
        self.assertEqual(0, code)
        self.assertRegex(sortie, r"! auto\.yft : 32,0 Mio en mémoire")
        self.assertIn("1 fichier(s) 3D (32,0 Mio en mémoire)", sortie)
        self.assertTrue((self.base / "stream" / "auto.yft").is_file())

    def test_leger_sans_avertissement(self) -> None:
        ecrire(self.pack / "stream" / "auto.yft", rsc7(D_16, 0))
        code, sortie, _ = self.ajouter()
        self.assertEqual(0, code)
        self.assertNotIn("! auto.yft", sortie)

    def test_reglages_casses(self) -> None:
        ecrire(self.pack / "stream" / "auto.yft", rsc7(D_16, 0))
        self.reglages.write_text("{", encoding="utf-8")
        avant = photo(self.base)
        code, _, erreurs = self.ajouter()
        self.assertEqual(1, code)
        self.assertIn("poids_modeles.json", erreurs)
        self.assertEqual(avant, photo(self.base))


class ModelesDuDepot(unittest.TestCase):
    """Le vrai dépôt : c'est ce test qui bloque un nouveau modèle trop lourd."""

    def test_aucun_nouveau_modele_trop_lourd(self) -> None:
        controle = P.controler_depot(RACINE, P.lire_reglages())
        if controle.erreurs:
            liste = "\n".join(controle.erreurs)
            self.fail(f"{len(controle.erreurs)} problème(s) de poids :\n{liste}")
        if controle.non_verifies:
            self.skipTest(
                f"copie partielle : au moins {len(controle.non_verifies)} modèles NON contrôlés "
                f"(premier : {controle.non_verifies[0]})"
            )

    def test_fichier_de_reglages_range(self) -> None:
        texte = P.REGLAGES.read_text(encoding="utf-8")
        self.assertEqual(
            P.texte_reglages(P.lire_reglages()),
            texte,
            "range le fichier avec : py scripts/poids_modeles.py --nettoyer",
        )

    def test_chaque_exception_depasse_le_seuil(self) -> None:
        """Vérifiable même sans les modèles : une exception sous le seuil ne sert à rien."""
        lus = P.lire_reglages()
        inutiles = [nom for nom, octets in lus.exceptions.items() if octets <= lus.refuser]
        self.assertEqual([], inutiles)

    def test_la_ci_recoit_tous_les_modeles(self) -> None:
        """Une CI en copie partielle sauterait le contrôle."""
        texte = (RACINE / ".github" / "workflows" / "qualite.yml").read_text(encoding="utf-8")
        for mot in ("sparse-checkout", "filter:"):
            self.assertNotIn(mot, texte)


if __name__ == "__main__":
    unittest.main()
