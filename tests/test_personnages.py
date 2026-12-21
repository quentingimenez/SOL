"""Tests de l'assemblage des personnages en base (gf_lobby, ADR 0017).

Les règles sont testées en Lua (``tests/lua/character_store_test.lua`` et
``tests/lua/lobby_characters_test.lua``). Ici : l'ordre de démarrage, le
manifeste, la migration, les tailles et les volumes restent d'accord entre eux.

Lancement local :  python -m unittest discover -s tests -v
En CI          :  python3 -m unittest discover -s tests -v
"""

from __future__ import annotations

import re
import unittest
from pathlib import Path

RACINE = Path(__file__).resolve().parents[1]
SOL = RACINE / "server-data" / "resources" / "[sol]"
LOBBY = SOL / "gf_lobby"
MIGRATION = "migrations/0013_gf_characters.sql"


def lire(chemin: Path) -> str:
    return chemin.read_text(encoding="utf-8")


def sans_commentaires(texte: str) -> str:
    """Retire les commentaires Lua d'une ligne (assez pour chercher un appel)."""
    return re.sub(r"--[^\n]*", "", texte)


class Personnages(unittest.TestCase):
    def test_ordre_de_demarrage(self) -> None:
        lignes = re.findall(r"^ensure (\S+)", lire(RACINE / "server-data" / "server.cfg"), re.MULTILINE)
        for avant in ("oxmysql", "gf_db", "gf_core"):
            with self.subTest(ressource=avant):
                self.assertLess(lignes.index(avant), lignes.index("gf_lobby"))

    def test_manifeste(self) -> None:
        manifeste = lire(LOBBY / "fxmanifest.lua")
        dependances = re.search(r"dependencies\s*\{([^}]*)\}", manifeste).group(1)
        for nom in ("oxmysql", "gf_core"):
            self.assertIn(f"'{nom}'", dependances)
        self.assertNotIn("'gf_db'", dependances)
        self.assertIn("GetResourceState('gf_db')", sans_commentaires(lire(LOBBY / "characters.lua")))
        # Sans cette option, une erreur SQL ne rappelle jamais (pieges-fivem § 8).
        self.assertRegex(manifeste, r"(?m)^mysql_option 'return_callback_errors'$")

        scripts = re.findall(r"'([^']+)'", re.search(r"server_scripts\s*\{([^}]*)\}", manifeste).group(1))
        ordre = [
            scripts.index(nom)
            for nom in (
                "@oxmysql/lib/MySQL.lua",
                "etat.lua",
                "character_store.lua",
                "characters.lua",
                "escouade.lua",
                "server.lua",
            )
        ]
        self.assertEqual(ordre, sorted(ordre), "ordre des scripts serveur")

    def test_ancien_fichier_jamais_ecrit(self) -> None:
        for fichier in sorted(LOBBY.rglob("*.lua")):
            with self.subTest(fichier=fichier.name):
                self.assertNotIn("SaveResourceFile", sans_commentaires(lire(fichier)))

    def test_migration(self) -> None:
        declaration = lire(SOL / "gf_db" / "migrations.lua")
        self.assertRegex(
            declaration,
            r"version = 13, nom = 'gf_characters', fichier = '" + re.escape(MIGRATION) + "'",
        )
        sql = lire(SOL / "gf_db" / MIGRATION)
        tables = re.findall(r"CREATE TABLE IF NOT EXISTS (\w+)", sql)
        self.assertEqual(tables, ["gf_characters", "gf_character_imports"])

        module = lire(LOBBY / "character_store.lua")
        # Aucune table oubliée entre les requêtes et la migration.
        self.assertEqual(
            set(re.findall(r"(?:FROM|INTO) (gf_\w+)", module)), set(tables)
        )
        longueur = re.search(r"M\.IDENTIFIER_MAX = (\d+)", module).group(1)
        self.assertIn(f"identifier VARCHAR({longueur}) NOT NULL", sql)
        # NULL = personnage réinitialisé (la ligne reste).
        self.assertIn("character_data TEXT NULL", sql)

    def test_taille_maximale_tient_dans_la_colonne(self) -> None:
        taille = int(re.search(r"maxBytes = (\d+)", lire(LOBBY / "config_serveur.lua")).group(1))
        self.assertLessEqual(taille, 65535, "TEXT de MariaDB : 65 535 octets")

    def test_requetes_parametrees(self) -> None:
        """Aucune valeur collée dans le SQL : `..` n'assemble que des « ? »."""
        module = lire(LOBBY / "character_store.lua")
        for nom in ("importInsertSql", "importCheckSql"):
            corps = re.search(rf"function M\.{nom}\(count\)(.*?)\nend", module, re.DOTALL).group(1)
            restes = re.sub(r"'[^']*'", "", corps)
            self.assertEqual(
                re.sub(r"\s+", "", restes),
                "return.." + "():rep(count-1).." + ("...." if nom == "importInsertSql" else ""),
            )

    def test_volumes_gardes(self) -> None:
        """L'ancien fichier (source de l'import, puis secours) reste monté."""
        cible = "/opt/fivem/server-data/resources/[sol]/gf_lobby/data"
        for nom in ("docker-compose.prod.yml", "docker-compose.staging.yml"):
            with self.subTest(fichier=nom):
                self.assertIn(f"- characters:{cible}\n", lire(RACINE / nom))
        self.assertIn("gf_lobby/data gf_thumbs", lire(RACINE / "scripts" / "sauvegarder.sh"))


if __name__ == "__main__":
    unittest.main()
