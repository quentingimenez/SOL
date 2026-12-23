"""Tests du rejeu de scénarios console (scripts/scenario.py).

Tout est hors ligne : le rcon et le journal sont remplacés par des objets
factices, aucun Docker ni socket n'est utilisé. Les scénarios fournis
sont seulement chargés et validés, jamais exécutés.

Lancement local :  python -m unittest tests.test_scenario -v
"""

from __future__ import annotations

import importlib.util
import io
import json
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


scenario = charger_script("scenario")


class FauxRcon:
    """Répond aux commandes et ajoute des lignes au journal factice."""

    def __init__(self, journal: FauxJournal, lignes: list[str] | None = None) -> None:
        self.journal = journal
        self.lignes = lignes or []
        self.commandes: list[str] = []

    def __call__(self, commande: str) -> str | None:
        self.commandes.append(commande)
        for ligne in self.lignes:
            self.journal.ajouter(ligne)
        return f"ok {commande}\n"


class FauxJournal:
    """Journal en mémoire, initialement vide ou prérempli."""

    def __init__(self, lignes: list[str] | None = None) -> None:
        self.lignes = list(lignes or [])

    def ajouter(self, ligne: str) -> None:
        self.lignes.append(ligne)

    def __call__(self) -> list[str]:
        return list(self.lignes)


class ExecutionScenario(unittest.TestCase):
    def jouer(self, reponses: list[list[str]], etapes: list[dict], rotation: bool = False) -> int:
        journal = FauxJournal(["ancienne confirmation", "ancienne erreur"])
        def envoyer(commande: str) -> str:
            if rotation:
                journal.lignes.clear()
            journal.lignes.extend(reponses.pop(0))
            return "ok"

        with redirect_stdout(io.StringIO()):
            return scenario.executer_scenario({"nom": "curseur", "etapes": etapes}, envoyer, journal)

    def test_chaque_commande_doit_obtenir_sa_confirmation(self) -> None:
        attente = {"attendre": "confirmation", "delai": 0}
        etapes = [{"rcon": "A"}, attente, {"rcon": "B"}, attente]
        self.assertEqual(1, self.jouer([["confirmation", "confirmation"], []], etapes))
        self.assertEqual(0, self.jouer([["confirmation"], ["confirmation"]], etapes))

    def test_completion_et_reapparition_apres_lecture_courte(self) -> None:
        c = "fxserver-1 | 2026-12-22T12:30:45.123456789Z confirmation"
        c2 = c.replace("fxserver-1", "fxserver")
        ancien = "fxserver-1 | 2026-12-22T12:30:44Z ancien"
        renomme = ancien.replace("fxserver-1", "fxserver")
        h = "en-tete"
        attente = {"attendre": "confirmation", "delai": 0}
        etapes = [{"rcon": "A"}, attente, {"rcon": "B"}, attente]
        for apres_a, avant_b, apres_b, code in (
            ([c], [c], [c + " terminee"], 1),
            ([c], [c], [c, c + " terminee"], 0),
            ([c], [c], [c2 + " terminee"], 1),
            ([c], [c], [c2, c2 + " terminee"], 0),
            ([ancien, c], [renomme], [renomme, c + " terminee"], 1),
            ([ancien, c], [renomme.replace("44Z", "44.000Z")], [renomme, c2 + " terminee"], 1),
            ([ancien, c], [renomme], [renomme, c2, c2 + " terminee"], 0),
            ([h, "confirmation"], [h], [h, "confirmation"], 1),
            ([h, "confirmation"], [h], [h, "confirmation", "confirmation"], 0),
            ([h, "confirmation", "fin"], [h], [h, "confirmation", "fin"], 1),
        ):
            journal = iter([[], [], apres_a, avant_b, apres_b])
            with self.subTest(lignes=apres_b), redirect_stdout(io.StringIO()):
                self.assertEqual(code, scenario.executer_scenario(
                    {"nom": "lecture courte", "etapes": etapes}, lambda _: "ok", journal.__next__,
                ))

    def test_erreur_ajoutee_a_la_derniere_confirmation_reste_visible(self) -> None:
        c = "fxserver-1 | 2026-12-22T12:30:45.123456789Z confirmation"
        etapes = [{"rcon": "A"}, {"attendre": "confirmation", "delai": 0}, {"rcon": "B"}, {"absent": "erreur"}]
        self.assertEqual(1, self.jouer([[c], [c + " erreur"]], etapes, rotation=True))

    def test_les_attentes_consomment_les_lignes_dans_l_ordre(self) -> None:
        attente = {"attendre": "confirmation", "delai": 0}
        etapes = [{"rcon": "A"}, attente, attente]
        self.assertEqual(1, self.jouer([["confirmation"]], etapes))
        self.assertEqual(0, self.jouer([["confirmation", "confirmation"]], etapes))
        etapes[-1] = {"attendre": "suite", "delai": 0}
        self.assertEqual(1, self.jouer([["suite", "confirmation"]], etapes))
        self.assertEqual(0, self.jouer([["confirmation", "suite"]], etapes))

    def test_rotation_et_absence_sur_toute_la_course(self) -> None:
        attente = {"attendre": "confirmation", "delai": 0}
        etapes = [{"rcon": "A"}, attente, {"rcon": "B"}, {"absent": "erreur"}]
        self.assertEqual(0, self.jouer([["confirmation"], ["suite"]], etapes, rotation=True))
        self.assertEqual(1, self.jouer([["erreur", "confirmation"], ["suite"]], etapes, rotation=True))
        self.assertEqual(1, self.jouer([["erreur", "confirmation"], ["suite"]], etapes))

    def test_rotation_partielle_ne_rejoue_pas_les_lignes_retenues(self) -> None:
        journal = FauxJournal(["début", "confirmation", "autre", "confirmation"])
        def envoyer(commande: str) -> str:
            journal.lignes[:] = ["confirmation", "autre", "confirmation", "nouveau"]
            return "OK"

        scenario_test = {"nom": "rotation", "etapes": [
            {"rcon": "test"}, {"attendre": "nouveau", "delai": 0}, {"absent": "confirmation"},
        ]}
        with redirect_stdout(io.StringIO()):
            self.assertEqual(0, scenario.executer_scenario(scenario_test, envoyer, journal))

    def test_une_derniere_ligne_partielle_ne_rejoue_pas_les_precedentes(self) -> None:
        confirmation = "fxserver-1 | 2026-12-22T12:30:45.123456789Z confirmation"
        attente = {"attendre": "confirmation", "delai": 0}
        etapes = [{"rcon": "A"}, attente, {"rcon": "B"}, attente]
        for suite in ([confirmation], [confirmation, "ligne terminée"]):
            with self.subTest(suite=suite):
                self.assertEqual(1, self.jouer([[confirmation, "ligne"], suite], etapes, rotation=True))

    def test_une_confirmation_reapparue_apres_une_lecture_vide_reste_ancienne(self) -> None:
        confirmation = "fxserver-1 | 2026-12-22T12:30:45.123456789Z confirmation"
        attente = {"attendre": "confirmation", "delai": 0}
        etapes = [{"rcon": "A"}, attente, {"rcon": "B"}, {"rcon": "C"}, attente]
        self.assertEqual(1, self.jouer([[confirmation], [], [confirmation]], etapes, rotation=True))
        suivante = confirmation.replace("45.", "46.")
        self.assertEqual(0, self.jouer([[confirmation], [], [confirmation, suivante]], etapes, rotation=True))

    def test_une_ligne_horodatee_en_double_ne_valide_pas_la_commande_suivante(self) -> None:
        confirmation = "fxserver-1 | 2026-12-22T12:30:45.123456789Z confirmation"
        attente = {"attendre": "confirmation", "delai": 0}
        etapes = [{"rcon": "A"}, attente, {"rcon": "B"}, attente]
        self.assertEqual(1, self.jouer([[confirmation], [confirmation]], etapes))
        suivante = confirmation.replace("6789Z", "6790Z")
        self.assertEqual(0, self.jouer([[confirmation], [suivante]], etapes))
        meme_instant = confirmation + " B"
        self.assertEqual(0, self.jouer([[confirmation], [meme_instant]], etapes))
        autre_prefixe = confirmation.replace("fxserver-1", "fxserver")
        self.assertEqual(1, self.jouer([[confirmation], [autre_prefixe]], etapes))
        self.assertEqual(1, self.jouer([[confirmation, confirmation]], [{"rcon": "A"}, attente, attente]))

    def test_une_ligne_ancienne_lue_en_retard_peut_signaler_une_erreur_sans_confirmer(self) -> None:
        depart = "fxserver-1 | 2026-12-22T12:30:45.123456789Z début"
        ancienne = "fxserver-1 | 2026-12-22T12:30:45.123456788Z erreur confirmation"
        etapes = [{"rcon": "A"}, {"rcon": "B"}]
        for controle in ({"attendre": "confirmation", "delai": 0}, {"absent": "erreur"}):
            with self.subTest(controle=controle):
                self.assertEqual(1, self.jouer([[depart], [ancienne]], [*etapes, controle]))

    def test_relecture_partielle_sans_horodatage_ne_confirme_pas_a_nouveau(self) -> None:
        attente = {"attendre": "confirmation", "delai": 0}
        etapes = [{"rcon": "A"}, attente, {"rcon": "B"}, attente]
        self.assertEqual(1, self.jouer([["confirmation", "fin"], ["confirmation"]], etapes, rotation=True))
        self.assertEqual(1, self.jouer([["confirmation", "fin"], ["nouvel en-tête", "confirmation"]],
                                       etapes, rotation=True))
        self.assertEqual(0, self.jouer([["confirmation", "fin"], ["confirmation"]], etapes))

    def test_une_lecture_longue_ne_valide_pas_une_confirmation_hors_delai(self) -> None:
        temps = 0
        journal = FauxJournal()

        def lire():
            nonlocal temps
            temps += 2
            return journal()

        donnees = {"nom": "lecture lente", "etapes": [{"rcon": "A"}, {"attendre": "suite", "delai": 1}]}
        with mock.patch.object(scenario.time, "monotonic", lambda: temps), redirect_stdout(io.StringIO()):
            code = scenario.executer_scenario(donnees, FauxRcon(journal, ["suite"]), lire)
        self.assertEqual(code, 1)

    def test_diagnostics_docker_exclus_des_confirmations(self) -> None:
        with mock.patch.object(scenario.subprocess, "run", return_value=mock.Mock(
            returncode=0, stdout="ok\nSCRIPT ERROR\n", stderr="time=123 level=warning confirmation\n"
        )) as lire:
            self.assertEqual(["ok", "SCRIPT ERROR"], scenario._lire_journal_commandes())
        self.assertEqual(lire.call_args.kwargs.get("stderr"), scenario.subprocess.PIPE)
        self.assertIn("--timestamps", lire.call_args.args[0])

    def test_ligne_intercalee_avant_une_confirmation_conservee_dans_l_historique(self) -> None:
        reponses = [["confirmation"], ["erreur de la course", "confirmation", "suite"]]
        etapes = [{"rcon": "A"}, {"attendre": "confirmation", "delai": 0}, {"rcon": "B"},
                  {"attendre": "suite", "delai": 0}]
        self.assertEqual(0, self.jouer(reponses.copy(), etapes, rotation=True))
        self.assertEqual(1, self.jouer(reponses.copy(), [*etapes, {"absent": "erreur"}], rotation=True))
        avant_la_commande = [*etapes[:-1], {"attendre": "erreur", "delai": 0}]
        self.assertEqual(1, self.jouer(reponses.copy(), avant_la_commande, rotation=True))

    def test_prefixe_variable_ne_rejoue_pas_une_confirmation(self) -> None:
        for repetitions, nouvelle_ligne in ((1, False), (2, False), (1, True), (2, True)):
            journal = FauxJournal(["avertissement 0"])
            def envoyer(commande: str, repetitions=repetitions, nouvelle_ligne=nouvelle_ligne, journal=journal):
                if commande == "A":
                    journal.lignes[:] = ["avertissement 1"] + ["confirmation A"] * repetitions
                else:
                    journal.lignes[0] = "avertissement 2"
                    if nouvelle_ligne:
                        journal.ajouter("confirmation A")
                return "OK"

            confirmation = {"attendre": "confirmation A", "delai": 0}
            test = {"nom": "préfixe variable", "etapes": [
                {"rcon": "A"}, confirmation, {"rcon": "B"}, confirmation,
            ]}
            with self.subTest(n=repetitions, nouvelle=nouvelle_ligne), redirect_stdout(io.StringIO()):
                self.assertEqual(int(not nouvelle_ligne), scenario.executer_scenario(test, envoyer, journal))

    def test_echec_de_la_commande_de_journal_refuse(self) -> None:
        with mock.patch.object(scenario.subprocess, "run", return_value=mock.Mock(
            returncode=1, stdout="", stderr="indisponible"
        )), redirect_stdout(io.StringIO()):
            envoyer = mock.Mock(return_value="OK")
            code = scenario.executer_scenario(
                {"nom": "docker", "etapes": [{"rcon": "A"}]},
                envoyer, scenario._lire_journal_commandes,
            )
        self.assertEqual(code, 1)
        envoyer.assert_not_called()

    def test_scenario_nominal(self) -> None:
        journal = FauxJournal(["ligne ancienne SCRIPT ERROR"])
        rcon = FauxRcon(journal, ["[gf_attack] Lancement forcé : 3 joueur(s) de la file rejoignent la partie."])
        donnees = {
            "nom": "manche",
            "etapes": [
                {"rcon": "startround"},
                {"attendre": "[gf_attack] Lancement forcé :", "delai": 1},
                {"absent": "SCRIPT ERROR"},
            ],
        }
        sortie = io.StringIO()
        with redirect_stdout(sortie):
            code = scenario.executer_scenario(donnees, rcon, journal)
        self.assertEqual(code, 0)
        self.assertEqual(rcon.commandes, ["startround"])
        self.assertEqual(sortie.getvalue().count("ok"), 3)
        # La ligne ancienne ne compte pas : l'étape 'absent' passe malgré elle.
        self.assertIn("absent 'SCRIPT ERROR' : ok", sortie.getvalue())

    def test_attente_jamais_satisfaite(self) -> None:
        journal = FauxJournal()
        rcon = FauxRcon(journal)
        donnees = {
            "nom": "attente vaine",
            "etapes": [{"attendre": "jamais écrit", "delai": 0.1}],
        }
        sortie = io.StringIO()
        with redirect_stdout(sortie):
            code = scenario.executer_scenario(donnees, rcon, journal)
        self.assertEqual(code, 1)
        self.assertIn("délai", sortie.getvalue())

    def test_absent_viole(self) -> None:
        journal = FauxJournal()
        rcon = FauxRcon(journal, ["SCRIPT ERROR: @gf_attack/server.lua:42"])
        donnees = {
            "nom": "erreur de script",
            "etapes": [
                {"rcon": "startround"},
                {"absent": "SCRIPT ERROR"},
            ],
        }
        sortie = io.StringIO()
        with redirect_stdout(sortie):
            code = scenario.executer_scenario(donnees, rcon, journal)
        self.assertEqual(code, 1)
        self.assertIn("absent 'SCRIPT ERROR' : échec", sortie.getvalue())

    def test_attentes_repetables(self) -> None:
        """Aucun état global ne doit faire passer la seconde attente."""
        journal = FauxJournal()
        rcon = FauxRcon(journal)

        def envoyer(commande: str) -> str:
            rcon(commande)
            journal.ajouter("première ligne")
            return "ok"

        donnees = {
            "nom": "attentes répétées",
            "etapes": [
                {"attendre": "première ligne", "delai": 0.2},
                {"attendre": "première ligne", "delai": 0.2},
                {"attendre": "seconde ligne", "delai": 0.2},
            ],
        }

        def sans_seconde() -> list[str]:
            return [ligne for ligne in journal() if ligne != "seconde ligne"]

        sortie = io.StringIO()
        with redirect_stdout(sortie):
            code = scenario.executer_scenario(donnees, envoyer, sans_seconde)
        self.assertEqual(code, 1)

    def test_delai_max_plafonne(self) -> None:
        journal = FauxJournal()
        rcon = FauxRcon(journal)
        donnees = {
            "nom": "plafond",
            "etapes": [{"attendre": "introuvable", "delai": 30}],
        }
        sortie = io.StringIO()
        with redirect_stdout(sortie):
            code = scenario.executer_scenario(donnees, rcon, journal, delai_max=0.1)
        self.assertEqual(code, 1)
        self.assertIn("délai de 0.1 s dépassé", sortie.getvalue())

    def test_journal_illisible_est_un_echec(self) -> None:
        def journal_casse() -> list[str]:
            raise OSError("journal indisponible")

        donnees = {
            "nom": "journal absent",
            "etapes": [{"rcon": "status"}],
        }
        sortie = io.StringIO()
        with redirect_stdout(sortie):
            code = scenario.executer_scenario(donnees, lambda commande: "ok", journal_casse)
        self.assertEqual(code, 1)
        self.assertIn("journal", sortie.getvalue())


class ValidationScenario(unittest.TestCase):
    def test_etape_inconnue(self) -> None:
        donnees = {"nom": "invalide", "etapes": [{"inconnu": 1}]}
        with self.assertRaises(scenario.ScenarioInvalide):
            scenario.valider_scenario(donnees)
        # La lecture du fichier est simulée : aucun fichier n'est écrit.
        with mock.patch.object(Path, "read_text", return_value=json.dumps(donnees)):
            sortie, erreur = io.StringIO(), io.StringIO()
            with redirect_stdout(sortie), redirect_stderr(erreur):
                code = scenario.main(["scenario-invalide.json"])
        self.assertEqual(code, 2)
        self.assertIn("étape inconnue", erreur.getvalue())

    def test_champs_manquants_et_types(self) -> None:
        for donnees in (
            {},
            {"nom": "", "etapes": [{"rcon": "x"}]},
            {"nom": "x", "etapes": []},
            {"nom": "x", "etapes": [{"rcon": 4}]},
            {"nom": "x", "etapes": [{"attendre": "x"}]},
            {"nom": "x", "etapes": [{"attendre": "x", "delai": "bientôt"}]},
            {"nom": "x", "etapes": [{"attendre": "x", "delai": float("inf")}]},
            {"nom": "x", "etapes": [{"pause": -1}]},
            {"nom": "x", "etapes": ["rcon"]},
        ):
            with self.subTest(donnees=donnees), self.assertRaises(scenario.ScenarioInvalide):
                scenario.valider_scenario(donnees)


class InterfaceLigneDeCommande(unittest.TestCase):
    def test_json_invalide(self) -> None:
        with tempfile.NamedTemporaryFile(
            mode="w", suffix=".json", prefix="scenario-invalide-",
            dir=RACINE, delete=False, encoding="utf-8",
        ) as fichier:
            chemin = Path(fichier.name)
            fichier.write("{ ceci n'est pas du JSON")
        self.addCleanup(chemin.unlink, missing_ok=True)
        sortie, erreur = io.StringIO(), io.StringIO()
        with redirect_stdout(sortie), redirect_stderr(erreur):
            code = scenario.main([str(chemin)])
        self.assertEqual(code, 2)
        self.assertIn("JSON", erreur.getvalue())
        self.assertEqual(sortie.getvalue(), "")

    def test_fichier_absent(self) -> None:
        sortie, erreur = io.StringIO(), io.StringIO()
        with redirect_stdout(sortie), redirect_stderr(erreur):
            code = scenario.main([str(RACINE / "tests" / "gf-scenario-absent.json")])
        self.assertEqual(code, 2)
        self.assertIn("impossible de lire", erreur.getvalue())


class ScenariosFournis(unittest.TestCase):
    def verifier_refus_attaque(self, fichier: str, message: str) -> None:
        donnees = scenario.charger_scenario(SCRIPTS / "scenarios" / fichier)
        self.assertTrue(donnees["nom"].strip())
        etapes = donnees["etapes"]
        self.assertEqual(len(etapes), 3)
        self.assertEqual(etapes[0], {"rcon": "startround"})
        # Le texte attendu doit exister dans le code : un message renommé dans
        # gf_attack casserait le scénario sans que personne ne le voie.
        attendu = etapes[1]["attendre"]
        self.assertTrue(attendu.startswith("[gf_attack] "), attendu)
        self.assertEqual(attendu, f"[gf_attack] {message}")
        self.assertEqual(etapes[1]["delai"], 30)
        source = (
            RACINE / "server-data" / "resources" / "[sol]" / "gf_attack" / "server.lua"
        ).read_text(encoding="utf-8")
        self.assertIn(
            attendu.removeprefix("[gf_attack] "), source, "message absent de gf_attack"
        )
        self.assertEqual(etapes[2], {"absent": "SCRIPT ERROR"})

    def test_manche_attaque(self) -> None:
        self.verifier_refus_attaque(
            "manche-attaque.json", "Aucun joueur dans le mode Attaque."
        )

    def test_manche_attaque_avec_confirmation(self) -> None:
        self.verifier_refus_attaque(
            "manche-attaque-confirmation.json",
            "Rejoins le lobby avec ton escouade pour lancer le vote.",
        )

    def test_redemarrage_attack(self) -> None:
        donnees = scenario.charger_scenario(
            SCRIPTS / "scenarios" / "redemarrage-attack.json"
        )
        self.assertTrue(donnees["nom"].strip())
        etapes = donnees["etapes"]
        self.assertEqual(len(etapes), 3)
        self.assertEqual(etapes[0], {"rcon": "restart gf_attack"})
        self.assertEqual(etapes[1]["attendre"], "Started resource gf_attack")
        self.assertEqual(etapes[1]["delai"], 60)
        self.assertEqual(etapes[2], {"absent": "SCRIPT ERROR"})

    def test_json_valides(self) -> None:
        for nom in (
            "manche-attaque.json",
            "manche-attaque-confirmation.json",
            "redemarrage-attack.json",
        ):
            with self.subTest(nom=nom):
                chemin = SCRIPTS / "scenarios" / nom
                with chemin.open(encoding="utf-8") as flux:
                    self.assertIsInstance(json.load(flux), dict)


if __name__ == "__main__":
    unittest.main()
