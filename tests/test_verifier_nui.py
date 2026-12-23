"""Tests du pilote NUI (scripts/verifier_nui.py).

Le contexte est remplacé par un objet en mémoire : aucun rcon, aucun Docker,
aucune capture, aucun client FiveM et aucune attente réelle. Le script est
chargé par chemin, comme dans tests/test_scenario.py.

Lancement local :  python -m unittest tests.test_verifier_nui -v
"""

from __future__ import annotations

import importlib.util
import io
import sys
import tempfile
import unittest
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path
from unittest import mock

RACINE = Path(__file__).resolve().parents[1]
SCRIPTS = RACINE / "scripts"
sys.path.insert(0, str(SCRIPTS))


def charger_script(nom: str):
    chemin = SCRIPTS / f"{nom}.py"
    spec = importlib.util.spec_from_file_location(nom, chemin)
    module = importlib.util.module_from_spec(spec)
    sys.modules[nom] = module
    spec.loader.exec_module(module)
    return module


verifier = charger_script("verifier_nui")

PAGES_DEFAUT = ["gf_admin", "gf_maps", "gf_menu", "gf_screen"]
LIGNE_PRET = "[gf_testbridge] prêt (développement)"
LIGNE_CLIENT = "[gf_testbridge] client prêt"


def rapport_succes(page: str, action: str, requete: str) -> str:
    etat = f"ouvert calques=1 sommet={page}" if action == "open" else "ferme calques=0 sommet=aucun"
    return f"[gf_testbridge] page={page} action={action} etat={etat} requete={requete}"


class HorlogeFactice:
    """Remplace le module time de verifier_nui : seul dormir() la fait avancer.

    Une attente de 180 s ne prend aucun temps réel. Il n'y a pas de sleep ici :
    un appel réel échoue (AttributeError) au lieu d'attendre.
    """

    def __init__(self) -> None:
        self.maintenant = 0.0

    def monotonic(self) -> float:
        return self.maintenant


class ContexteFaux:
    """Contexte injectable, sans effet de bord hors du test."""

    def __init__(self, *, similarity: float = 0.5, client_actif: bool = True) -> None:
        self.journal: list[str] = []
        self.commandes: list[str] = []
        self.captures: list[str] = []
        self.fermetures_client = 0
        self.lancements_client = 0
        self.dormi: list[float] = []
        self.horloge = HorlogeFactice()
        self.erreurs: list[str] = []
        self.similarity = similarity
        self._client_actif = client_actif
        self._ouvertes: set[str] = set()
        self.rapports: dict[str, callable] = {}
        self.echec_capture = False
        self.echec_comparaison = False
        self.lignes_bridge = [LIGNE_PRET, LIGNE_CLIENT]
        self.lignes_dormi: list[list[str]] = []

    def envoyer_rcon(self, commande: str) -> str | None:
        self.commandes.append(commande)
        parties = commande.split()
        if parties[0] == "ensure" and len(parties) > 1:
            self.journal.extend(self.lignes_bridge)
        if parties[0] == "gf_bridge" and len(parties) in (3, 4):
            action, page = parties[1:3]
            requete = parties[3] if len(parties) == 4 else ""
            if action == "open":
                self._ouvertes.add(page)
            elif action == "close":
                self._ouvertes.discard(page)
            if (action, page) in self.rapports:
                self.journal.append(self.rapports[action, page](requete))
            else:
                self.journal.append(rapport_succes(page, action, requete))
        return f"ok {commande}\n"

    def lire_journal(self) -> list[str]:
        return list(self.journal)

    def capturer(self, destination) -> int:
        self.captures.append(str(destination))
        return 1 if self.echec_capture else 0

    def comparer(self, premiere, seconde) -> float:
        return self.similarity

    def client_actif(self) -> bool:
        return self._client_actif

    def lancer_client(self) -> bool:
        self.lancements_client += 1
        self._client_actif = True
        return True

    def fermer_client(self) -> None:
        self.fermetures_client += 1
        self._client_actif = False

    def erreurs_client(self) -> list[str]:
        return list(self.erreurs)

    def dormir(self, secondes: float) -> None:
        self.dormi.append(secondes)
        self.horloge.maintenant += secondes
        if self.lignes_dormi:
            requete = self.commandes[-1].split()[-1]
            self.journal.extend(ligne.replace("<requete>", requete) for ligne in self.lignes_dormi.pop(0))

    def activer_rapport(self, page: str, action: str, rapport: str) -> None:
        self.rapports[(action, page)] = lambda requete: rapport.replace("<requete>", requete)


def options(**modifications):
    valeurs = {
        "sans_client": False,
        "garder_client": False,
        "seuil": 0.98,
        "delai": 0.2,
        "verbeux": False,
        "racine": RACINE,
    }
    valeurs.update(modifications)
    return valeurs


class ExecutionNui(unittest.TestCase):
    def lancer(self, contexte, dossier, pages=None, **modifications):
        sortie = io.StringIO()
        with redirect_stdout(sortie), redirect_stderr(sortie), mock.patch.object(
            verifier, "time", contexte.horloge
        ):
            code = verifier.executer(
                contexte,
                pages if pages is not None else PAGES_DEFAUT,
                options(**modifications),
                dossier,
            )
        return code, sortie.getvalue()

    def test_succes_quatre_pages(self) -> None:
        self.assertEqual(list(verifier.PAGES_DEFAUT), PAGES_DEFAUT)
        avec = tempfile.TemporaryDirectory()
        self.addCleanup(avec.cleanup)
        contexte = ContexteFaux()
        code, sortie = self.lancer(contexte, Path(avec.name))
        self.assertEqual(code, 0, sortie)
        self.assertEqual(
            contexte.commandes[:2], ["stop gf_testbridge", "ensure gf_testbridge"]
        )
        self.assertEqual(len(contexte.captures), 2 * len(PAGES_DEFAUT))
        self.assertEqual(contexte.fermetures_client, 0)
        requetes = set()
        for page in PAGES_DEFAUT:
            for action in ("open", "close"):
                prefixe = f"gf_bridge {action} {page} "
                commandes = [c for c in contexte.commandes if c.startswith(prefixe)]
                self.assertEqual(len(commandes), 1)
                requete = commandes[0].removeprefix(prefixe)
                self.assertRegex(requete, r"^[0-9a-f]{32}$")
                self.assertNotIn(requete, requetes)
                requetes.add(requete)
            self.assertIn(page, sortie)
        self.assertIn("SSIM", sortie)
        self.assertIn(avec.name, sortie)

    def test_arret_final_independant_du_journal_et_du_client(self) -> None:
        for actif in (False, True):
            for debut in ([], ["ancienne ligne"]):
                with self.subTest(actif=actif, debut=debut), tempfile.TemporaryDirectory() as dossier:
                    contexte = ContexteFaux(client_actif=actif)
                    contexte.journal.extend(debut)
                    code, sortie = self.lancer(contexte, Path(dossier), ["gf_menu"])
                    self.assertEqual(0, code, sortie)
                    self.assertEqual(contexte.commandes[-1], "stop gf_testbridge")
                    self.assertEqual(contexte.commandes.count("stop gf_testbridge"), 2)
                    self.assertEqual(contexte.fermetures_client, int(not actif))

    def test_journal_docker_ignore_les_diagnostics_et_refuse_un_code_erreur(self) -> None:
        resultat = mock.Mock(returncode=0, stdout="SCRIPT ERROR\n", stderr="time=123 level=warning " + LIGNE_PRET)
        with mock.patch.object(verifier.subprocess, "run", return_value=resultat) as lire:
            self.assertEqual(["SCRIPT ERROR"], verifier._lire_journal_commandes())
            self.assertEqual(lire.call_args.kwargs.get("stderr"), verifier.subprocess.PIPE)
            self.assertIn("--timestamps", lire.call_args.args[0])
            resultat.returncode = 1
            with self.assertRaises(OSError):
                verifier._lire_journal_commandes()

    def test_prefixe_variable_et_page_sans_seconde_reponse(self) -> None:
        contexte = ContexteFaux()
        contexte.journal = ["avertissement 1"]
        envoyer = contexte.envoyer_rcon
        def prefixe_change(commande):
            if commande.startswith("gf_bridge open gf_menu") and contexte.captures:
                contexte.journal[0] = "avertissement 2"
                return "ok"
            return envoyer(commande)

        contexte.envoyer_rcon = prefixe_change
        with tempfile.TemporaryDirectory() as dossier:
            code, sortie = self.lancer(contexte, Path(dossier), ["gf_menu", "gf_menu"])
        self.assertEqual(2, code, sortie)
        self.assertIn("Délai", sortie)

    def test_arret_meme_si_ensure_perd_sa_reponse(self) -> None:
        contexte = ContexteFaux()
        envoyer = contexte.envoyer_rcon

        def perdre_reponse(commande):
            resultat = envoyer(commande)
            if commande.startswith("ensure"):
                raise OSError("réponse perdue")
            return resultat

        contexte.envoyer_rcon = perdre_reponse
        with tempfile.TemporaryDirectory() as dossier:
            code, sortie = self.lancer(contexte, Path(dossier), ["gf_menu"])
        self.assertEqual(2, code, sortie)
        self.assertEqual(contexte.commandes[-1], "stop gf_testbridge")

    def test_echec_arret_signale_et_fermeture_client_maintenue(self) -> None:
        contexte = ContexteFaux(client_actif=False)
        envoyer = contexte.envoyer_rcon

        def arret_refuse(commande):
            if commande.startswith("stop") and contexte.captures:
                raise OSError("arrêt impossible")
            return envoyer(commande)

        contexte.envoyer_rcon = arret_refuse
        with tempfile.TemporaryDirectory() as dossier:
            code, sortie = self.lancer(contexte, Path(dossier), ["gf_menu"])
        self.assertNotEqual(0, code)
        self.assertIn("arrêt impossible", sortie)
        self.assertEqual(contexte.fermetures_client, 1)

    def test_exception_en_fermant_la_page_ne_bloque_pas_l_arret(self) -> None:
        contexte = ContexteFaux(client_actif=False)
        contexte.echec_capture = True
        envoyer = contexte.envoyer_rcon

        def fermeture_impossible(commande):
            if commande.startswith("gf_bridge close"):
                raise RuntimeError("fermeture impossible")
            return envoyer(commande)

        contexte.envoyer_rcon = fermeture_impossible
        with tempfile.TemporaryDirectory() as dossier:
            code, sortie = self.lancer(contexte, Path(dossier), ["gf_menu"])
        self.assertEqual(1, code, sortie)
        self.assertIn("fermeture impossible", sortie)
        self.assertEqual("stop gf_testbridge", contexte.commandes[-1])
        self.assertEqual(1, contexte.fermetures_client)

    def test_double_ouverture_exige_de_nouveaux_rapports(self) -> None:
        for action in ("open", "close"):
            with self.subTest(action=action), tempfile.TemporaryDirectory() as dossier:
                contexte = ContexteFaux()
                rapports = iter([rapport_succes("gf_menu", action, "<requete>"), "silence"])
                contexte.rapports[(action, "gf_menu")] = lambda requete, rapports=rapports: next(
                    rapports, "silence"
                ).replace("<requete>", requete)
                code, sortie = self.lancer(contexte, Path(dossier), ["gf_menu", "gf_menu"])
                self.assertEqual(2, code, sortie)
                self.assertIn("Délai", sortie)
                self.assertEqual(contexte.commandes[-1], "stop gf_testbridge")

    def test_rapport_complet_avec_horodatage_et_couleurs(self) -> None:
        contexte = ContexteFaux()
        for action in ("open", "close"):
            ligne = rapport_succes("gf_menu", action, "<requete>").replace("calques=1", "calques=2")
            prefixe = "fxserver-1 | 2026-12-22T12:30:45.123456789Z [script:gf_testbridge] "
            contexte.activer_rapport("gf_menu", action, f"{prefixe}\x1b[32m{ligne}\x1b[0m")
        with tempfile.TemporaryDirectory() as dossier:
            code, sortie = self.lancer(contexte, Path(dossier), ["gf_menu"])
        self.assertEqual(code, 0, sortie)

    def test_un_prefixe_de_rapport_ou_un_mauvais_calque_ne_confirme_pas_la_page(self) -> None:
        for action, etat in (
            ("open", "ouvert"),
            ("open", "ouvertement calques=1 sommet=gf_menu"),
            ("open", "ouvert calques=0 sommet=gf_menu"),
            ("open", "ouvert calques=33 sommet=gf_menu"),
            ("open", "ouvert calques=1 sommet=gf_admin"),
            ("close", "ferme calques=0"),
            ("close", "ouvert calques=0 sommet=aucun"),
            ("close", "ferme calques=1 sommet=aucun"),
            ("close", "ferme calques=01 sommet=aucun"),
            ("close", "ferme calques=0 sommet=gf_menu"),
        ):
            with self.subTest(etat=etat), tempfile.TemporaryDirectory() as dossier:
                contexte = ContexteFaux()
                contexte.activer_rapport("gf_menu", action,
                                         f"[gf_testbridge] page=gf_menu action={action} etat={etat} requete=<requete>")
                code, sortie = self.lancer(contexte, Path(dossier), ["gf_menu"])
                self.assertNotEqual(code, 0, sortie)
                self.assertEqual(len(contexte.captures), int(action == "close"))
                self.assertEqual(contexte.commandes[-1], "stop gf_testbridge")

    def test_erreur_de_la_passerelle_apres_confirmation(self) -> None:
        for action, etat in (("open", "refus"), ("close", "echec")):
            with self.subTest(action=action), tempfile.TemporaryDirectory() as dossier:
                contexte = ContexteFaux()
                ligne = f"[gf_testbridge] page=gf_menu action={action} etat={etat} calques=1 sommet=gf_menu"
                retard = [ligne + " requete=<requete>"]
                contexte.lignes_dormi = [retard] if action == "open" else [[], retard]
                code, sortie = self.lancer(contexte, Path(dossier), ["gf_menu"])
                self.assertEqual(code, 1, sortie)
                self.assertIn(ligne, sortie)
                self.assertEqual(contexte.commandes[-1], "stop gf_testbridge")

    def test_lecture_terminee_hors_delai_ne_confirme_pas_une_page(self) -> None:
        contexte = ContexteFaux()
        lire = contexte.lire_journal

        def lecture_lente():
            if contexte.commandes and contexte.commandes[-1].startswith("gf_bridge open gf_menu"):
                contexte.horloge.maintenant += 1
            return lire()

        contexte.lire_journal = lecture_lente
        with tempfile.TemporaryDirectory() as dossier:
            code, sortie = self.lancer(contexte, Path(dossier), ["gf_menu"])
        self.assertEqual(code, 2, sortie)
        self.assertIn("Délai", sortie)
        self.assertEqual(contexte.captures, [])
        self.assertEqual(contexte.commandes[-1], "stop gf_testbridge")

    def test_succes_tardif_d_une_autre_commande_refuse(self) -> None:
        for action in ("open", "close"):
            with self.subTest(action=action), tempfile.TemporaryDirectory() as dossier:
                contexte = ContexteFaux()
                precedentes = []

                def repondre(requete, action=action, precedentes=precedentes):
                    precedentes.append(requete)
                    return rapport_succes("gf_menu", action, precedentes[0])

                contexte.rapports[action, "gf_menu"] = repondre
                code, sortie = self.lancer(contexte, Path(dossier), ["gf_menu", "gf_menu"])
                self.assertEqual(code, 2, sortie)
                self.assertIn("Délai", sortie)
                self.assertNotEqual(precedentes[0], precedentes[1])
                self.assertEqual(contexte.commandes[-1], "stop gf_testbridge")

    def test_succes_manuel_ou_requete_tronquee_non_acceptes(self) -> None:
        for suffixe in ("", " requete=<requete>0", " requete=01234"):
            with self.subTest(suffixe=suffixe), tempfile.TemporaryDirectory() as dossier:
                contexte = ContexteFaux()
                manuel = "[gf_testbridge] page=gf_menu action=open etat=ouvert calques=1 sommet=gf_menu"
                contexte.activer_rapport("gf_menu", "open", manuel + suffixe)
                code, sortie = self.lancer(contexte, Path(dossier), ["gf_menu"])
                self.assertEqual(code, 2, sortie)
                self.assertEqual(contexte.captures, [])

    def test_refus_tardif_d_une_autre_course_ignore(self) -> None:
        contexte = ContexteFaux()
        contexte.lignes_dormi = [[
            "[gf_testbridge] page=gf_menu action=open etat=refus calques=1 sommet=gf_menu requete=" + "a" * 32,
        ]]
        with tempfile.TemporaryDirectory() as dossier:
            code, sortie = self.lancer(contexte, Path(dossier), ["gf_menu"])
        self.assertEqual(code, 0, sortie)

    def test_le_numero_de_requete_ne_suffit_pas_sans_la_page_et_l_action(self) -> None:
        for ligne in (
            rapport_succes("gf_admin", "open", "<requete>"),
            rapport_succes("gf_admin", "open", "<requete>").replace("sommet=gf_admin", "sommet=gf_menu"),
            rapport_succes("gf_menu", "close", "<requete>"),
            rapport_succes("gf_menu", "open", "<requete>").replace("etat=ouvert", "etat=ferme"),
            rapport_succes("gf_menu", "open", "<requete>").replace("action=open", "action=status"),
        ):
            with self.subTest(ligne=ligne), tempfile.TemporaryDirectory() as dossier:
                contexte = ContexteFaux()
                contexte.activer_rapport("gf_menu", "open", ligne)
                code, sortie = self.lancer(contexte, Path(dossier), ["gf_menu"])
                self.assertEqual(code, 2, sortie)
                self.assertEqual(contexte.captures, [])

    def test_un_refus_etranger_ne_supprime_pas_la_confirmation_attendue(self) -> None:
        contexte = ContexteFaux()
        contexte.activer_rapport("gf_menu", "open",
                                 "[gf_testbridge] page=gf_menu action=open etat=refus calques=1 sommet=gf_menu "
                                 "requete=" + "a" * 32)
        contexte.lignes_dormi = [[rapport_succes("gf_menu", "open", "<requete>")]]
        with tempfile.TemporaryDirectory() as dossier:
            code, sortie = self.lancer(contexte, Path(dossier), ["gf_menu"], delai=1)
        self.assertEqual(code, 0, sortie)
        self.assertEqual(len(contexte.captures), 2)

    def test_rotation_du_journal_conserve_les_erreurs(self) -> None:
        for erreur in (False, True):
            with self.subTest(erreur=erreur), tempfile.TemporaryDirectory() as dossier:
                contexte = ContexteFaux()
                contexte.journal.extend(["vieille", "ligne"])
                if erreur:
                    contexte.lignes_bridge.append("SCRIPT ERROR de la course")
                envoyer = contexte.envoyer_rcon

                def rotation(commande, contexte=contexte, envoyer=envoyer):
                    if commande.startswith("gf_bridge"):
                        contexte.journal.clear()
                    return envoyer(commande)

                contexte.envoyer_rcon = rotation
                code, sortie = self.lancer(contexte, Path(dossier), ["gf_menu"])
                self.assertEqual(int(erreur), code, sortie)
                self.assertEqual("SCRIPT ERROR de la course" in sortie, erreur)

    def test_detection_windows_sans_ambiguite(self) -> None:
        resultat = mock.Mock(returncode=0, stdout="False\r\n")
        with mock.patch.object(verifier.subprocess, "run", return_value=resultat):
            self.assertFalse(verifier._client_actif())
            resultat.stdout = "True\n"
            self.assertTrue(verifier._client_actif())
            for code, reponse in ((1, "False"), (0, "diagnostic True"), (0, "")):
                resultat.returncode, resultat.stdout = code, reponse
                with self.subTest(code=code, reponse=reponse), self.assertRaises(verifier.PrerequisManquant):
                    verifier._client_actif()

    def test_lancement_par_explorateur_et_propriete_du_client(self) -> None:
        resultat = mock.Mock(returncode=0, stdout="lance\r\n")
        with mock.patch.object(verifier.subprocess, "run", return_value=resultat) as lancer:
            self.assertIs(verifier._lancer_client(), True)
            commande = lancer.call_args.args[0]
            self.assertIn("-NonInteractive", commande)
            powershell = commande[-1]
            for valeur in ("GF_FIVEM_EXE", "explorer.exe", "CreateShortcut", ".lnk", "WorkingDirectory",
                           "+connect 127.0.0.1:30120", "-WindowStyle Hidden", "finally", "Remove-Item -LiteralPath"):
                self.assertIn(valeur, powershell)
            self.assertNotIn("Start-Process -FilePath $exe", powershell)
            resultat.stdout = "existant\n"
            self.assertIs(verifier._lancer_client(), False)
            for code, reponse in ((1, "lance"), (0, ""), (0, "erreur")):
                resultat.returncode, resultat.stdout = code, reponse
                with self.subTest(code=code, reponse=reponse), self.assertRaises(verifier.PrerequisManquant):
                    verifier._lancer_client()

    def test_course_au_demarrage_ne_ferme_pas_un_autre_client(self) -> None:
        for refuse in (False, True):
            with self.subTest(refuse=refuse), tempfile.TemporaryDirectory() as dossier:
                contexte = ContexteFaux(client_actif=False)

                def lancer(refuse=refuse, contexte=contexte):
                    if refuse:
                        raise verifier.PrerequisManquant("Impossible de lancer FiveM.")
                    contexte._client_actif = True
                    return False  # ouvert entre la détection et le lancement

                contexte.lancer_client = lancer
                code, sortie = self.lancer(contexte, Path(dossier), pages=["gf_admin"])
                self.assertEqual(code, 2 if refuse else 0, sortie)
                self.assertEqual(contexte.fermetures_client, 0)
                self.assertEqual(contexte.commandes[-1], "stop gf_testbridge")

    def test_client_lance_puis_ferme(self) -> None:
        avec = tempfile.TemporaryDirectory()
        self.addCleanup(avec.cleanup)
        contexte = ContexteFaux(client_actif=False)
        code, sortie = self.lancer(contexte, Path(avec.name), pages=["gf_admin"])
        self.assertEqual(code, 0, sortie)
        self.assertEqual(contexte.lancements_client, 1)
        self.assertEqual(contexte.fermetures_client, 1)

    def test_garder_client(self) -> None:
        avec = tempfile.TemporaryDirectory()
        self.addCleanup(avec.cleanup)
        contexte = ContexteFaux(client_actif=False)
        code, sortie = self.lancer(
            contexte, Path(avec.name), pages=["gf_admin"], garder_client=True
        )
        self.assertEqual(code, 0, sortie)
        self.assertEqual(contexte.fermetures_client, 0)

    def test_refus_ouverture(self) -> None:
        avec = tempfile.TemporaryDirectory()
        self.addCleanup(avec.cleanup)
        contexte = ContexteFaux()
        contexte.activer_rapport(
            "gf_admin",
            "open",
            '[gf_testbridge] page=gf_admin action=open etat=refus calques=0 sommet=aucun '
            'requete=<requete> detail="admin requis"',
        )
        code, sortie = self.lancer(contexte, Path(avec.name), pages=["gf_admin"])
        self.assertEqual(code, 1)
        self.assertIn("refus", sortie)
        self.assertIn("admin requis", sortie)

    def test_echec_ouverture(self) -> None:
        avec = tempfile.TemporaryDirectory()
        self.addCleanup(avec.cleanup)
        contexte = ContexteFaux()
        contexte.activer_rapport(
            "gf_admin",
            "open",
            '[gf_testbridge] page=gf_admin action=open etat=echec calques=0 sommet=aucun '
            'requete=<requete> detail="NUI absent"',
        )
        code, sortie = self.lancer(contexte, Path(avec.name), pages=["gf_admin"])
        self.assertEqual(code, 1)
        self.assertIn("echec", sortie)
        self.assertIn("NUI absent", sortie)

    def test_echec_fermeture(self) -> None:
        avec = tempfile.TemporaryDirectory()
        self.addCleanup(avec.cleanup)
        contexte = ContexteFaux()
        contexte.activer_rapport(
            "gf_admin",
            "close",
            '[gf_testbridge] page=gf_admin action=close etat=echec calques=1 sommet=gf_admin '
            'requete=<requete> detail="calques Bloques"',
        )
        code, sortie = self.lancer(contexte, Path(avec.name), pages=["gf_admin"])
        self.assertEqual(code, 1)
        self.assertIn("calques Bloques", sortie)

    def test_similarite_superieure_au_seuil(self) -> None:
        avec = tempfile.TemporaryDirectory()
        self.addCleanup(avec.cleanup)
        contexte = ContexteFaux(similarity=0.99)
        code, sortie = self.lancer(contexte, Path(avec.name), pages=["gf_admin"])
        self.assertEqual(code, 1)
        self.assertIn("n'a pas modifié le rendu", sortie)
        self.assertIn("0.9900", sortie)

    def test_bridge_desactive(self) -> None:
        avec = tempfile.TemporaryDirectory()
        self.addCleanup(avec.cleanup)
        contexte = ContexteFaux()
        contexte.lignes_bridge = ["[gf_testbridge] désactivé"]
        code, sortie = self.lancer(contexte, Path(avec.name))
        self.assertEqual(code, 2)
        self.assertIn("désactivé", sortie)
        self.assertIn("stop gf_testbridge", contexte.commandes)

    def test_client_absent_sans_client(self) -> None:
        avec = tempfile.TemporaryDirectory()
        self.addCleanup(avec.cleanup)
        contexte = ContexteFaux(client_actif=False)
        code, sortie = self.lancer(
            contexte, Path(avec.name), pages=["gf_admin"], sans_client=True
        )
        self.assertEqual(code, 2)
        self.assertIn("client", sortie)
        self.assertEqual(contexte.lancements_client, 0)
        self.assertIn("stop gf_testbridge", contexte.commandes)

    def test_timeout_rapport(self) -> None:
        avec = tempfile.TemporaryDirectory()
        self.addCleanup(avec.cleanup)
        contexte = ContexteFaux()
        contexte.lignes_bridge = [LIGNE_PRET]
        code, sortie = self.lancer(contexte, Path(avec.name), pages=["gf_admin"])
        self.assertEqual(code, 2)
        self.assertIn("Délai", sortie)
        self.assertIn("connecté", sortie)
        # Le délai se mesure sur l'horloge simulée : 180 s d'attente donnent
        # environ 900 pas de INTERVALLE_JOURNAL, pas des millions d'appels.
        appels = len(contexte.dormi)
        self.assertLessEqual(
            appels,
            verifier.DELAI_CLIENT / verifier.INTERVALLE_JOURNAL + 2,
            f"dormir() appelé {appels} fois : l'attente du délai se fait sur "
            "l'horloge réelle, pas sur l'horloge simulée",
        )
        self.assertAlmostEqual(
            sum(contexte.dormi),
            verifier.DELAI_CLIENT,
            delta=verifier.INTERVALLE_JOURNAL,
        )

    def test_sortie_dans_depot_refusee(self) -> None:
        contexte = ContexteFaux()
        code, sortie = self.lancer(contexte, RACINE / "captures")
        self.assertEqual(code, 2)
        self.assertIn("dépôt", sortie)
        self.assertEqual(contexte.commandes, [])

    def test_erreur_client(self) -> None:
        avec = tempfile.TemporaryDirectory()
        self.addCleanup(avec.cleanup)
        contexte = ContexteFaux()
        contexte.erreurs = ["SCRIPT ERROR: @gf_menu/client.lua:12"]
        code, sortie = self.lancer(contexte, Path(avec.name), pages=["gf_admin"])
        self.assertEqual(code, 1)
        self.assertIn("SCRIPT ERROR", sortie)

    def test_erreur_serveur_nouvelle_ligne(self) -> None:
        avec = tempfile.TemporaryDirectory()
        self.addCleanup(avec.cleanup)
        contexte = ContexteFaux()
        contexte.journal.insert(0, "SCRIPT ERROR: ancienne ligne")
        code, sortie = self.lancer(contexte, Path(avec.name), pages=["gf_admin"])
        self.assertEqual(code, 0, sortie)

    def test_page_invalide(self) -> None:
        avec = tempfile.TemporaryDirectory()
        self.addCleanup(avec.cleanup)
        contexte = ContexteFaux()
        code, sortie = self.lancer(
            contexte, Path(avec.name), pages=["gf_inconnue", "mauvaise-page!"]
        )
        self.assertEqual(code, 2)
        self.assertIn("invalide", sortie)

    def test_finally_ferme_pages_et_bridge(self) -> None:
        avec = tempfile.TemporaryDirectory()
        self.addCleanup(avec.cleanup)
        contexte = ContexteFaux()
        contexte.activer_rapport(
            "gf_admin",
            "close",
            '[gf_testbridge] page=gf_admin action=close etat=refus calques=1 sommet=gf_admin '
            'requete=<requete> detail="occupation"',
        )
        code, _sortie = self.lancer(contexte, Path(avec.name), pages=["gf_admin"])
        self.assertEqual(code, 1)
        fermetures = [
            c for c in contexte.commandes if c.startswith("gf_bridge close")
        ]
        self.assertEqual(len(fermetures), 2)
        for commande in fermetures:
            self.assertRegex(commande, r"^gf_bridge close gf_admin [0-9a-f]{32}$")
        self.assertEqual(contexte.commandes[-1], "stop gf_testbridge")

    def test_capture_en_echec(self) -> None:
        avec = tempfile.TemporaryDirectory()
        self.addCleanup(avec.cleanup)
        contexte = ContexteFaux()
        contexte.echec_capture = True
        code, sortie = self.lancer(contexte, Path(avec.name), pages=["gf_admin"])
        self.assertEqual(code, 1)
        self.assertIn("capture", sortie.lower())

    def test_rcon_injoignable(self) -> None:
        avec = tempfile.TemporaryDirectory()
        self.addCleanup(avec.cleanup)

        class ContexteRconCasse(ContexteFaux):
            def envoyer_rcon(self, commande):
                self.commandes.append(commande)

        contexte = ContexteRconCasse()
        code, sortie = self.lancer(contexte, Path(avec.name), pages=["gf_admin"])
        self.assertEqual(code, 2)
        self.assertIn("rcon", sortie)

    def test_espacement_captures(self) -> None:
        avec = tempfile.TemporaryDirectory()
        self.addCleanup(avec.cleanup)
        contexte = ContexteFaux()
        code, sortie = self.lancer(contexte, Path(avec.name), pages=["gf_admin"])
        self.assertEqual(code, 0, sortie)
        self.assertIn(2.0, contexte.dormi)
        self.assertIn(3.5, contexte.dormi)


class InterfaceLigneDeCommande(unittest.TestCase):
    def test_delai_et_seuil_doivent_etre_finis(self) -> None:
        for option, limite in (("--delai", "nan"), ("--delai", "inf"), ("--seuil", "nan")):
            with self.subTest(option=option, limite=limite), mock.patch.object(verifier, "ContexteReel") as creer, \
                    mock.patch.object(verifier, "executer", return_value=0), redirect_stderr(io.StringIO()):
                self.assertEqual(2, verifier.main([option, limite]))
                creer.assert_not_called()

    def test_option_sans_client_transmise(self) -> None:
        """--sans-client est accepté par le CLI ; executer décide du prérequis."""
        with tempfile.TemporaryDirectory() as dossier, mock.patch.object(
            verifier, "ContexteReel"
        ), mock.patch.object(verifier, "executer", return_value=0) as executer_mock:
            code = verifier.main(["--sans-client", "--sortie", dossier])
        self.assertEqual(code, 0)
        self.assertTrue(executer_mock.call_args.args[2]["sans_client"])

    def test_pages_invalides_refusees(self) -> None:
        sortie, erreur = io.StringIO(), io.StringIO()
        with redirect_stdout(sortie), redirect_stderr(erreur):
            code = verifier.main(
                ["--pages", "gf_admin mauvaise-page!", "--sortie", "C:\\temp\\gf-nui-test"]
            )
        self.assertEqual(code, 2)
        self.assertIn("invalide", erreur.getvalue())


if __name__ == "__main__":
    unittest.main()
