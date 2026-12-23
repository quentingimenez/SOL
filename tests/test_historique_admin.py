"""Exécute les requêtes réellement émises par le panneau avant et après migration."""

import shutil
import sqlite3
import subprocess
import unittest
from pathlib import Path

RACINE = Path(__file__).resolve().parents[1]


def concat(*parties):
    return None if None in parties else "".join(parties)


class HistoriqueAdmin(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        resultat = subprocess.run(
            [shutil.which("lua5.4") or "lua", "tests/lua/admin_annuaire_test.lua", "--requetes"],
            cwd=RACINE,
            text=True,
            encoding="utf-8",
            stdout=subprocess.PIPE,
            check=True,
        )
        cls.requetes = dict(ligne.split("=", 1) for ligne in resultat.stdout.splitlines())

    def setUp(self):
        self.base = sqlite3.connect(":memory:")
        self.addCleanup(self.base.close)
        self.base.create_function("CONCAT", -1, concat)
        self.base.create_function("UNIX_TIMESTAMP", 0, lambda: 100)
        self.base.create_function("UNIX_TIMESTAMP", 1, int)
        self.base.row_factory = sqlite3.Row
        self.base.executescript(
            """
            CREATE TABLE gf_annuaire(uid, identifier, pseudo, avatar);
            CREATE TABLE gf_comptes(identifier, ancienne_licence);
            CREATE TABLE gf_bans(id, cree_ts, raison, auteur_nom, expire_ts, levee_ts,
                                 levee_par_nom, nom_joueur, fivem, license);
            CREATE TABLE gf_admin_log(id, created_at, details, admin_name,
                                      target_identifier, target_name, action);
            CREATE TABLE gf_avertissements(id, uid, cree_ts, raison, auteur);
            INSERT INTO gf_annuaire VALUES (8, 'license:aa', 'Joueur', NULL);
            INSERT INTO gf_bans VALUES (11, 1, 'jeu', 'Modo', NULL, NULL, NULL, 'Joueur', '123', 'aa');
            INSERT INTO gf_admin_log VALUES (12, 2, 'jeu', 'Modo', 'license:aa', 'Joueur', 'kick');
            """
        )

    def verifier(self, uid):
        fiche = self.base.execute(self.requetes["fiche"], (uid,)).fetchone()
        self.assertEqual(fiche["banni"], 1)
        for nom, numero in (("bans", 11), ("kicks", 12)):
            lignes = self.base.execute(self.requetes[nom], (uid, 0))
            self.assertEqual([ligne["numero"] for ligne in lignes], [numero])
        liste = self.base.execute(self.requetes["global"], (0,))
        self.assertEqual([(ligne["numero"], ligne["uid"]) for ligne in liste], [(12, uid), (11, uid)])

    def rattacher(self, compte):
        self.base.execute("INSERT INTO gf_comptes VALUES (?, 'license:aa')", (compte,))
        self.base.execute("UPDATE gf_annuaire SET identifier=? WHERE uid=8", (compte,))

    def test_mixte_avant_et_apres(self):
        self.verifier(8)
        self.rattacher("fivem:123")
        self.verifier(8)

    def test_ancienne_licence_seule(self):
        self.base.execute("UPDATE gf_bans SET fivem=NULL")
        self.verifier(8)
        self.rattacher("fivem:123")
        self.verifier(8)

    def test_un_ban_cfx_ne_change_pas_de_destinataire(self):
        self.rattacher("fivem:777")
        self.base.execute("INSERT INTO gf_annuaire VALUES (9, 'fivem:123', 'Autre', NULL)")
        self.assertEqual(self.base.execute(self.requetes["fiche"], (8,)).fetchone()["banni"], 0)
        self.assertEqual(self.base.execute(self.requetes["fiche"], (9,)).fetchone()["banni"], 1)
        liste = self.base.execute(self.requetes["global"], (0,))
        self.assertEqual([(ligne["numero"], ligne["uid"]) for ligne in liste], [(12, 8), (11, 9)])

    def test_licence_seule_puis_cfx_distinct_sans_fiche(self):
        self.rattacher("fivem:777")
        self.assertEqual(list(self.base.execute(self.requetes["bans"], (8, 0))), [])
        liste = self.base.execute(self.requetes["global"], (0,))
        self.assertEqual([(ligne["numero"], ligne["uid"]) for ligne in liste], [(12, 8), (11, None)])
