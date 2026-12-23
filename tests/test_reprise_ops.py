"""Exercices de reprise avec des données synthétiques, sans démon Docker ni réseau."""

from __future__ import annotations

import gzip
import hashlib
import io
import json
import os
import re
import shutil
import subprocess
import tarfile
import tempfile
import unittest
from datetime import date, timedelta
from pathlib import Path

from outils import bash, exiger

RACINE = Path(__file__).resolve().parents[1]
REGISTRE = b"""CREATE TABLE `gf_schema_version` (
  `version` int(10) unsigned NOT NULL,
  `nom` varchar(190) NOT NULL,
  `somme` char(8) NOT NULL,
  `appliquee_le` timestamp NOT NULL DEFAULT current_timestamp(),
  PRIMARY KEY (`version`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
INSERT INTO `gf_schema_version` VALUES
""" + b",\n".join(
    f"({n},'gf_table_{n}','{n:08x}','2026-12-22 15:05:59')".encode()
    for n in range(1, 16)
) + b";\n"
TABLES = (
    "gf_admin_log", "gf_admin_roles", "gf_annuaire", "gf_avertissements", "gf_bans",
    "gf_character_imports", "gf_characters", "gf_coins", "gf_crate_openings", "gf_friends",
    "gf_match_events", "gf_pass_grants", "gf_pass_progress", "gf_player_loadout",
    "gf_player_vehicle_customs", "gf_player_vehicle_equipped", "gf_player_vehicles",
    "gf_player_weapons", "gf_shop_purchases", "gf_stats_players", "gf_trefles", "gf_weapon_accessories",
)
FIN_DUMP = b"-- Dump completed on 2026-12-22 15:06:13\n"
SQL = b"".join(f"CREATE TABLE `{nom}` (identifier varchar(64));\n".encode() for nom in TABLES) + REGISTRE + FIN_DUMP
ETAT = json.dumps({
    "compteur": 12,
    "reglementMessage": "1" * 18,
    "giveaways": [{
        "id": "2" * 18, "salonId": "3" * 18, "hoteId": "4" * 18,
        "prix": "temoin", "gagnants": 1, "finA": 1_900_000_000_000,
        "participants": ["5" * 18], "fini": False, "gagnantsTires": [],
    }],
}, separators=(",", ":")).encode()
POINT = {"x": 1, "y": 2, "z": 3}
REDZONE = {"name": "Ancienne", "id": "sections", "spawns": [POINT], "center": POINT, "radius": 110}
ATTAQUE = {"name": "Port", "id": "port", "attackSpawn": POINT, "defenseSpawn": POINT,
           "points": [POINT, {**POINT, "x": 7}, {**POINT, "y": 8}]}
CARTES = json.dumps({"attack": [], "redzone": [REDZONE]}).encode()
CUSTOM = "gf_vehicles/custom/custom.json"
PERSONNAGES = "gf_lobby/data/characters.json"
JEU = {
    PERSONNAGES: b'{"fivem:123":{"name":"Temoin","gender":"female","skin":2,"seed":3}}',
    "gf_thumbs/thumbs/vehicles/temoin.png": b"photo",
    CUSTOM: b'{"customs":{"modele":{"teinte":3}}}',
}


REPRISE = "gf_journal/reprise/a.json"
EN_ATTENTE = {
    "format": 1, "version": 2, "nombre": 1,
    "lots": [{"cle": "lot-17", "lignes": [{"mode": "attack", "type": "kill", "t_ms": 31, "donnees": "{}"}]}],
}


def dump_version(version: int, *, registre_jusqua: int | None = None) -> bytes:
    """Le dernier schéma utilise les quatre tables et la clé de reprise du journal admin."""
    registre = REGISTRE.removesuffix(b";\n")
    donnees = SQL.removesuffix(REGISTRE + FIN_DUMP)
    derniere = version if registre_jusqua is None else registre_jusqua
    for n in range(16, derniere + 1):
        registre += f",\n({n},'gf_table_{n}','{n:08x}','2026-12-22 15:05:59')".encode()
    cles = {
        16: "PRIMARY KEY (`identifier`),\n  UNIQUE KEY `ancienne_licence` (`ancienne_licence`)",
        17: "PRIMARY KEY (`cle`)",
        18: "PRIMARY KEY (`id`),\n  UNIQUE KEY `uq_gf_reglement` (`identifier`,`famille`)",
        20: "PRIMARY KEY (`cle`)",
    }
    for n, table, noms in (
        (16, "gf_comptes", ["identifier", "ancienne_licence", "cree_le"]),
        (17, "gf_stats_lots", ["cle", "applique_le"]),
        (18, "gf_reglements", ["id", "identifier", "famille", "demande", "resultat", "cree_le"]),
        (20, "gf_journal_lots", ["cle", "cree_le"]),
    ):
        if version >= n:
            colonnes = ",\n".join(f"  `{nom}` varchar(64)" for nom in noms)
            donnees += f"CREATE TABLE `{table}` (\n{colonnes},\n  {cles[n]}\n) ENGINE=InnoDB;\n".encode()
    if version >= 19:
        donnees = donnees.replace(
            b"CREATE TABLE `gf_admin_log` (identifier varchar(64));",
            b"CREATE TABLE `gf_admin_log` (\n  `id` int,\n  `cle` char(36),\n"
            b"  UNIQUE KEY `uq_gf_admin_log_cle` (`cle`)\n) ENGINE=InnoDB;",
        )
    return donnees + registre + b";\n" + FIN_DUMP


def tar(fichier: Path, donnees: dict[str, bytes]) -> None:
    with tarfile.open(fichier, "w:gz") as archive:
        for nom, contenu in donnees.items():
            entree = tarfile.TarInfo(nom)
            entree.size = len(contenu)
            archive.addfile(entree, io.BytesIO(contenu))


def txdata_vide(dossier: Path) -> None:
    with tarfile.open(dossier / "txdata.tar.gz", "w:gz") as archive:
        for nom in (".", "./default", "./default/data"):
            entree = tarfile.TarInfo(nom)
            entree.type = tarfile.DIRTYPE
            archive.addfile(entree)


def signer(dossier: Path) -> None:
    lignes = [
        f"{hashlib.sha256(chemin.read_bytes()).hexdigest()}  ./{chemin.name}\n"
        for chemin in sorted(dossier.iterdir())
        if chemin.name != "manifeste.sha256" and chemin.is_file()
    ]
    (dossier / "manifeste.sha256").write_text("".join(lignes), encoding="utf-8")


def sauvegarde(dossier: Path) -> None:
    dossier.mkdir(parents=True)
    (dossier / "base.sql.gz").write_bytes(gzip.compress(SQL))
    tar(dossier / "maps.tar.gz", {"./maps.json": CARTES})
    tar(dossier / "txdata.tar.gz", {"txAdmin.db": b"compte test"})
    tar(dossier / "jeu.tar.gz", JEU)
    signer(dossier)


DOCKER = r"""#!/usr/bin/env bash
set -eu
echo "$*" >> appels
case "$*" in
  *'exec -T mariadb '*)
    case "${PANNE:-}" in
      sql) exit 3 ;;
      vide) exit 0 ;;
    esac
    gzip -dc source/base.sql.gz ;;
  *'exec -T fxserver '*TXADMIN*)
    [ "${PANNE:-}" != txadmin ] || exit 4
    commande="${!#}"
    TXADMIN="${PANNEAU:-true}" sh -ec "${commande//\/opt\/fivem\/txData/txdata}" ;;
  *'exec -T fxserver '*txData*) cat source/txdata.tar.gz ;;
  *'exec -T fxserver '*gf_maps*) cat source/maps.tar.gz ;;
  *'exec -T fxserver '*gf_thumbs*)
    if [ "${PANNE:-}" = jeu ]; then echo corrompu; else cat source/jeu.tar.gz; fi ;;
  *ps*discord-bot*)
    [ "${PANNE:-}" != profil ] || exit 4
    if [ "${BOT:-}" = oui ]; then echo bot-actif; fi ;;
  *discord-bot*node*|*bot-actif*node*)
    [ "${PANNE:-}" != bot ] || exit 5
    DATA_DIR="$PWD" node -e "${!#}" ;;
  *) echo "Commande Docker inattendue : $*" >&2; exit 90 ;;
esac
"""

AGE = r"""#!/usr/bin/env bash
set -eu
echo "$1" >> age-appels
if [ "$1" = --encrypt ]; then
  cp -- "$6" "$5"
else
  cat "${!#}"
  case "${PANNE:-}" in
    decrypter) exit 1 ;;
    interruption) kill -TERM "$PPID" ;;
  esac
fi
"""


class BancExploitation(unittest.TestCase):
    """Un dossier neuf par scénario, un environnement sans les secrets du poste."""

    def setUp(self) -> None:
        exiger(self, "bash", bash())
        temporaire = tempfile.TemporaryDirectory(prefix="sol-reprise-")
        self.addCleanup(temporaire.cleanup)
        self.racine = Path(temporaire.name)
        self.source = self.racine / "source"
        self.cible = self.racine / "extraction"
        self.backups = self.racine / "backups"
        self.tmp = self.racine / "tmp"
        self.bin = self.racine / "bin"
        self.tmp.mkdir()
        self.bin.mkdir()
        self.backups.mkdir()
        scripts = self.racine / "scripts"
        scripts.mkdir()
        for chemin in (RACINE / "scripts").iterdir():
            if chemin.suffix in (".sh", ".py"):
                shutil.copyfile(chemin, scripts / chemin.name)
        for nom in ("docker-compose.yml", "docker-compose.prod.yml"):
            shutil.copyfile(RACINE / nom, self.racine / nom)
        shutil.copytree(RACINE / "discord-bot/src/lib", self.racine / "src/lib")
        (self.racine / ".env").write_text("NOM=test\n", encoding="utf-8")
        (self.racine / "etat.json").write_bytes(ETAT)
        sauvegarde(self.source)
        (self.racine / "txdata").mkdir()
        (self.racine / "txdata" / "txAdmin.db").write_bytes(b"compte test")
        self.simuler("docker", DOCKER)
        self.simuler("age", AGE)
        self.simuler("date", r"""#!/bin/sh
if [ "$1" = +%Y%m%d-%H%M%S ]; then echo "$HORLOGE"; exit 0; fi
if [ "$1" = -d ] && [ "${DATE_BSD:-}" = oui ]; then exit 1; fi
exec /bin/date "$@"
""")
        for nom in ("curl", "wget", "rclone", "cosign"):
            self.simuler(nom, "#!/bin/sh\nexit 95\n")

    def simuler(self, nom: str, contenu: str) -> None:
        fichier = self.bin / nom
        fichier.write_text(contenu, encoding="utf-8", newline="\n")
        fichier.chmod(0o700)

    def lancer(self, script: str, *args: str, **variables: str) -> subprocess.CompletedProcess[str]:
        environnement = {
            "PATH": f"{self.bin}{os.pathsep}{os.environ['PATH']}",
            "TMPDIR": str(self.tmp),
            "LC_ALL": "C.UTF-8",
            "HORLOGE": "20261220-090000",
            **variables,
        }
        return subprocess.run(
            [bash(), f"scripts/{script}.sh", *args],
            cwd=self.racine, env=environnement,
            text=True, capture_output=True, timeout=30, check=False,
        )

    def succes(self, resultat: subprocess.CompletedProcess[str]) -> None:
        self.assertEqual(resultat.returncode, 0, resultat.stdout + resultat.stderr)

    def refus(self, resultat: subprocess.CompletedProcess[str]) -> None:
        self.assertNotEqual(resultat.returncode, 0, resultat.stdout + resultat.stderr)

    def extraire(self, destination: Path, **variables: str) -> subprocess.CompletedProcess[str]:
        return self.lancer(
            "restaurer", "--oui", "--force", "--destination", str(destination),
            str(self.source), **variables,
        )


class Restauration(BancExploitation):
    def test_refus_egalite_imbrications_et_alias_avant_toute_suppression(self) -> None:
        # L'ancien script veut retirer la source. Ce substitut ne supprime rien.
        self.simuler("rm", '#!/bin/sh\necho "$*" >> suppressions\nexit 1\n')
        parent = self.racine / "lots"
        parent.mkdir()
        self.source = self.source.rename(parent / "lot")
        alias = self.racine / "alias"
        alias.symlink_to(parent, target_is_directory=True)
        for cible in (self.source, parent, self.source / "fils", alias / "lot", alias / "lot" / "fils"):
            with self.subTest(cible=cible):
                resultat = self.extraire(cible)
                self.refus(resultat)
                self.assertIn("Destination refusée", resultat.stderr)
                self.assertFalse((self.racine / "suppressions").exists())
                self.assertTrue((self.source / "manifeste.sha256").exists())

    def test_refus_perte_de_fichier_remplacement_et_manifestes_ambigus(self) -> None:
        initial = self.source
        for cas in ("remplacement", "perte", "orphelin", "double", "chemin", "doublon", "lien"):
            with self.subTest(cas=cas):
                source = self.racine / cas
                shutil.copytree(initial, source)
                manifeste = source / "manifeste.sha256"
                base = source / "base.sql.gz"
                if cas == "remplacement":
                    base.write_bytes(gzip.compress(SQL + b"-- modifie\n"))
                elif cas == "perte":
                    (source / "jeu.tar.gz").unlink()
                elif cas == "orphelin":
                    tar(source / "discordbot.tar.gz", {"etat.json": ETAT})
                elif cas == "double":
                    shutil.copyfile(base, source / "base.sql.gz.age")
                    signer(source)
                elif cas == "chemin":
                    manifeste.write_text(manifeste.read_text().replace("./base", "../source/base"))
                elif cas == "doublon":
                    manifeste.write_text(manifeste.read_text() * 2)
                else:
                    base.unlink()
                    base.symlink_to(initial / base.name)
                self.refus(self.lancer("restaurer", "--verifier", str(source)))

    def test_refus_du_vide_et_du_tar_dangereux_meme_avec_empreinte_valide(self) -> None:
        for cas in ("vide", "commentaire", "hors", "lien", "famille", "carte", "repertoire"):
            with self.subTest(cas=cas):
                dossier = self.racine / cas
                shutil.copytree(self.source, dossier)
                if cas in ("vide", "commentaire"):
                    contenu = b"" if cas == "vide" else b"-- pas un dump\n"
                    (dossier / "base.sql.gz").write_bytes(gzip.compress(contenu))
                elif cas == "hors":
                    tar(dossier / "maps.tar.gz", {"../hors": b"x", "maps.json": b"{}"})
                elif cas == "lien":
                    with tarfile.open(dossier / "maps.tar.gz", "w:gz") as archive:
                        entree = tarfile.TarInfo("maps.json")
                        entree.type = tarfile.SYMTYPE
                        entree.linkname = "../exterieur"
                        archive.addfile(entree)
                elif cas == "famille":
                    tar(dossier / "jeu.tar.gz", {"gf_lobby/data/ok": b"ok"})
                elif cas == "repertoire":
                    with tarfile.open(dossier / "maps.tar.gz", "w:gz") as archive:
                        entree = tarfile.TarInfo("maps.json")
                        entree.type = tarfile.DIRTYPE
                        archive.addfile(entree)
                else:
                    tar(dossier / "maps.tar.gz", {"maps.json": b"{invalide"})
                signer(dossier)
                self.refus(self.lancer("restaurer", "--verifier", str(dossier)))

    def test_historique_sans_manifeste_signale(self) -> None:
        (self.source / "manifeste.sha256").unlink()
        (self.source / "jeu.tar.gz").unlink()
        resultat = self.lancer("restaurer", "--verifier", str(self.source))
        self.succes(resultat)
        self.assertIn("sans manifeste", resultat.stderr)

    def test_catalogue_livre_et_listes_vides_de_lua_restent_lisibles(self) -> None:
        catalogue = RACINE / "server-data/resources/[sol]/gf_maps/data/maps.json"
        for contenu in (catalogue.read_bytes(), b'{"attack":{},"redzone":[]}'):
            tar(self.source / "maps.tar.gz", {"maps.json": contenu})
            signer(self.source)
            self.succes(self.extraire(self.cible))
            self.assertEqual((self.cible / "maps/maps.json").read_bytes(), contenu)

    def test_le_lecteur_historique_refuse_aussi_un_catalogue_inutilisable(self) -> None:
        for catalogue in (b'{}', b'{"inconnu":[]}', b'{"attack":[],"redzone":[{}]}'):
            with self.subTest(catalogue=catalogue):
                tar(self.source / "maps.tar.gz", {"maps.json": catalogue})
                signer(self.source)
                self.refus(self.lancer("restaurer", "--verifier", str(self.source)))

    def test_refus_concours_endommage_meme_avec_une_empreinte_valide(self) -> None:
        (self.source / "format-sol-v2").write_text("discordbot=oui\n")
        for changements in ({"participants": ["invalide"]}, {"gagnantsTires": ["5" * 18]},
                            {"prix": "x" * 201}, {"id": None}, {"prix": " \ufeff "},
                            {"metadonnees": float("inf")}):
            with self.subTest(changements=changements):
                contenu = json.loads(ETAT)
                contenu["giveaways"][0].update(changements)
                tar(self.source / "discordbot.tar.gz", {"etat.json": json.dumps(contenu).encode()})
                signer(self.source)
                self.refus(self.lancer("restaurer", "--verifier", str(self.source)))

    def test_publications_acceptees_par_la_reprise_comme_par_le_bot(self) -> None:
        (self.source / "format-sol-v2").write_text("discordbot=oui\n")
        etat = json.loads(ETAT)
        concours = etat["giveaways"][0]
        inscrits = ["5" * 18, "6" * 18, "7" * 18]
        concours.update(fini=True, participants=inscrits, gagnantsTires=inscrits)
        premier = {"nonce": concours["id"], "reroll": False, "mentions": inscrits,
                   "annonce": True, "edition": False}
        suivant = {**premier, "nonce": "8" * 18, "reroll": True, "mentions": inscrits[1:], "apres": "9" * 18}
        cas = [
            (True, premier), (True, suivant), (False, None), (False, []),
            (False, {**premier, "annonce": 1}), (False, {**premier, "edition": None}),
            (False, {**premier, "reroll": 0}), (False, {**premier, "apres": "invalide"}),
            (False, {**premier, "nonce": "8" * 18}), (False, {**premier, "mentions": inscrits[1:]}),
            (False, {**suivant, "nonce": concours["id"]}), (False, {**suivant, "nonce": "invalide"}),
            (False, {**suivant, "mentions": []}), (False, {**suivant, "mentions": inscrits}),
            (False, {**suivant, "mentions": list(reversed(inscrits[1:]))}),
            (False, {**suivant, "mentions": inscrits[0:1]}), (False, {**suivant, "mentions": None}),
        ]
        for valide, publication in cas:
            with self.subTest(publication=publication):
                concours["publication"] = publication
                contenu = json.dumps(etat).encode()
                (self.racine / "etat.json").write_bytes(contenu)
                bot = subprocess.run(
                    ["node", "-e", 'require("./src/lib/stockage").ouvrir("etat.json")'],
                    cwd=self.racine, capture_output=True, check=False,
                )
                self.assertEqual(bot.returncode == 0, valide, bot.stderr)
                tar(self.source / "discordbot.tar.gz", {"etat.json": contenu})
                signer(self.source)
                resultat = self.lancer("restaurer", "--verifier", str(self.source))
                (self.succes if valide else self.refus)(resultat)
                self.assertNotIn("Traceback", resultat.stderr)
        inscrits = [str(10**17 + n) for n in range(22)]
        concours.update(participants=inscrits, gagnantsTires=inscrits)
        for nombre in (1, 20, 21):
            with self.subTest(nombre=nombre):
                concours["publication"] = {**suivant, "mentions": inscrits[-nombre:]}
                tar(self.source / "discordbot.tar.gz", {"etat.json": json.dumps(etat).encode()})
                signer(self.source)
                resultat = self.lancer("restaurer", "--verifier", str(self.source))
                (self.succes if nombre <= 20 else self.refus)(resultat)

    def test_tirage_sans_participants_et_ancien_concours_termine(self) -> None:
        (self.source / "format-sol-v2").write_text("discordbot=oui\n")
        etat = json.loads(ETAT)
        concours = etat["giveaways"][0]
        concours.update(fini=True, participants=[])
        for ancien in (True, False):
            if not ancien:
                concours["publication"] = {"nonce": concours["id"], "reroll": False, "mentions": [],
                                          "annonce": False, "edition": True}
            tar(self.source / "discordbot.tar.gz", {"etat.json": json.dumps(etat).encode()})
            signer(self.source)
            self.succes(self.extraire(self.cible))
            self.assertEqual(json.loads((self.cible / "discordbot/etat.json").read_bytes()), etat)

    def test_refus_txadmin_sans_donnees_avec_manifeste_valide(self) -> None:
        (self.source / "format-sol-v2").write_text("discordbot=non\n")
        for indice, vide in enumerate(("dossiers", "fichier de taille nulle")):
            if vide == "dossiers":
                txdata_vide(self.source)
            else:
                tar(self.source / "txdata.tar.gz", {"txAdmin.db": b""})
            signer(self.source)
            with self.subTest(cas=vide):
                self.refus(self.lancer("restaurer", "--verifier", str(self.source)))
            with self.subTest(cas=vide, action="publication"):
                horloge = f"20261220-09000{indice}"
                self.refus(self.lancer("sauvegarder", TXADMIN="false", HORLOGE=horloge))
                self.assertFalse((self.backups / horloge).exists())

    def test_echec_extraction_garde_destination_et_source(self) -> None:
        self.cible.mkdir()
        temoin = self.cible / "intact"
        temoin.write_text("intact")
        for fichiers in ({"un": b"x", "un/deux": b"y"}, {"un/deux": b"y", "un": b"x"}):
            tar(self.source / "txdata.tar.gz", fichiers)
            signer(self.source)
            self.refus(self.extraire(self.cible))
            with self.subTest(ordre=list(fichiers)):
                self.refus(self.lancer("restaurer", "--verifier", str(self.source)))
        self.assertEqual(temoin.read_text(), "intact")
        self.assertTrue((self.source / "base.sql.gz").is_file())
        self.assertEqual(list(self.cible.iterdir()), [temoin])

    def test_chiffrement_une_seule_lecture_nettoyee_meme_apres_interruption(self) -> None:
        for fichier in self.source.glob("*.gz"):
            fichier.rename(fichier.with_suffix(".gz.age"))
        signer(self.source)
        for panne in ("decrypter", "interruption", ""):
            with self.subTest(panne=panne):
                journal = self.racine / "age-appels"
                journal.write_text("")
                resultat = self.extraire(self.cible, AGE_IDENTITY="factice", PANNE=panne)
                if panne:
                    self.refus(resultat)
                    self.assertFalse(self.cible.exists())
                else:
                    self.succes(resultat)
                    self.assertEqual(journal.read_text().splitlines(), ["--decrypt"] * 4)
                    self.assertEqual((self.cible / "base.sql").read_bytes(), SQL)
                self.assertEqual(list(self.tmp.iterdir()), [])
                self.assertEqual(list(self.racine.glob(".restauration-*")), [])
        self.succes(self.lancer("restaurer", "--verifier", str(self.source), AGE_IDENTITY="factice"))
        self.assertEqual(list(self.tmp.iterdir()), [])


class RepriseComptes(BancExploitation):
    def publier(self, sql: bytes, donnees: dict[str, bytes] | None = None):
        (self.source / "base.sql.gz").write_bytes(gzip.compress(sql))
        tar(self.source / "jeu.tar.gz", donnees or JEU)
        return self.lancer("sauvegarder")

    def test_socles_historiques_et_version_actuelle(self):
        for version in range(15, 20):
            with self.subTest(version=version):
                self.succes(self.publier(dump_version(version)))
                shutil.rmtree(self.backups / "20261220-090000")
        jeu = {**JEU, REPRISE: json.dumps(EN_ATTENTE).encode()}
        self.succes(self.publier(dump_version(20), jeu))
        appels = (self.racine / "appels").read_text()
        self.assertIn("gf_journal/reprise", appels)
        self.assertLess(appels.index("gf_journal/reprise"), appels.index("mariadb-dump"))
        self.source = self.backups / "20261220-090000"
        self.succes(self.extraire(self.cible))
        self.assertEqual((self.cible / "jeu" / REPRISE).read_bytes(), jeu[REPRISE])
        self.assertEqual((self.cible / "base.sql").read_bytes(), dump_version(20))

    def test_versions_incompletes_et_manifeste_resigne(self):
        for version, marque in (
            (16, b"gf_comptes"), (17, b"gf_stats_lots"), (18, b"gf_reglements"),
            (18, b"`resultat`"), (19, b"  `cle` char(36)"), (19, b"UNIQUE KEY `uq_gf_admin_log_cle`"),
            (20, b"gf_journal_lots"),
        ):
            with self.subTest(version=version, manque=marque):
                sql = dump_version(version).replace(marque, b"absent")
                self.assertNotEqual(dump_version(version), sql)
                jeu = JEU if version < 20 else {**JEU, "gf_journal/reprise/.gitkeep": b""}
                self.refus(self.publier(sql, jeu))
                (self.source / "format-sol-v2").write_text("discordbot=non\n")
                signer(self.source)
                self.refus(self.lancer("restaurer", "--verifier", str(self.source)))

    def test_marqueurs_plus_recents_que_le_registre(self):
        jeu = {**JEU, REPRISE: json.dumps(EN_ATTENTE).encode()}
        tar(self.source / "jeu.tar.gz", jeu)
        (self.source / "format-sol-v2").write_text("discordbot=non\n")
        for version in range(16, 21):
            with self.subTest(version=version):
                sql = dump_version(version, registre_jusqua=version - 1)
                (self.source / "base.sql.gz").write_bytes(gzip.compress(sql))
                signer(self.source)
                self.refus(self.lancer("restaurer", "--verifier", str(self.source)))

    def test_marqueur_admin_isole_dans_une_table_historique(self):
        for recent in (False, True):
            if recent:
                (self.source / "format-sol-v2").write_text("discordbot=non\n")
            for marque in (b"`cle` char(36)", b"UNIQUE KEY `uq_gf_admin_log_cle` (`cle`)"):
                with self.subTest(recent=recent, marque=marque):
                    sql = dump_version(15).replace(
                        b"CREATE TABLE `gf_admin_log` (identifier varchar(64));",
                        b"CREATE TABLE `gf_admin_log` (\n  `id` int,\n  " + marque + b"\n) ENGINE=InnoDB;",
                    )
                    self.assertIn(marque, sql)
                    (self.source / "base.sql.gz").write_bytes(gzip.compress(sql))
                    signer(self.source)
                    self.refus(self.lancer("restaurer", "--verifier", str(self.source)))

    def test_contraintes_de_reprise_obligatoires(self):
        for version, marque in (
            (16, b"PRIMARY KEY (`identifier`)"),
            (16, b"UNIQUE KEY `ancienne_licence` (`ancienne_licence`)"),
            (17, b"PRIMARY KEY (`cle`)"),
            (18, b"PRIMARY KEY (`id`)"),
            (18, b"UNIQUE KEY `uq_gf_reglement` (`identifier`,`famille`)"),
            (20, b"PRIMARY KEY (`cle`)"),
        ):
            with self.subTest(version=version, cle=marque):
                sql = dump_version(version)
                prefixe, cle, suffixe = sql.rpartition(marque)
                self.assertEqual(cle, marque)
                sql = prefixe + b"KEY `simple` (`cle`)" + suffixe
                jeu = JEU if version < 20 else {**JEU, "gf_journal/reprise/.gitkeep": b""}
                self.refus(self.publier(sql, jeu))
                (self.source / "format-sol-v2").write_text("discordbot=non\n")
                signer(self.source)
                self.refus(self.lancer("restaurer", "--verifier", str(self.source)))

    def test_journal_requis_avec_le_schema_20(self):
        for fichier in (None, b"", b"{", b"[]", b'{"format":1,"version":3,"nombre":1,"lots":[]}',
                        json.dumps({**EN_ATTENTE, "lots": EN_ATTENTE["lots"] * 2, "nombre": 2}).encode()):
            with self.subTest(contenu=fichier):
                famille = JEU if fichier is None else {**JEU, REPRISE: fichier}
                self.refus(self.publier(dump_version(20), famille))
                (self.source / "format-sol-v2").write_text("discordbot=non\n")
                signer(self.source)
                self.refus(self.lancer("restaurer", "--verifier", str(self.source)))
        self.succes(self.publier(dump_version(20), {**JEU, "gf_journal/reprise/.gitkeep": b""}))

    def test_donnees_de_reprise_du_journal_strictement_json(self):
        (self.source / "format-sol-v2").write_text("discordbot=non\n")
        reprise = json.dumps(EN_ATTENTE).replace('"{}"', r'"{\"nombre\":NaN}"').encode()
        resultat = self.publier(dump_version(20), {**JEU, REPRISE: reprise})
        signer(self.source)
        with self.subTest(action="publication"):
            self.refus(resultat)
        with self.subTest(action="verification"):
            self.refus(self.lancer("restaurer", "--verifier", str(self.source)))

    def test_suppression_du_format_ne_rend_pas_un_dump_recent_historique(self):
        # Le lot de base n'a pas de volume de reprise. Supprimer le format
        # et refaire le manifeste ne doit pas dispenser du journal en v20.
        (self.source / "base.sql.gz").write_bytes(gzip.compress(dump_version(20)))
        for jeu in (True, False):
            with self.subTest(jeu=jeu):
                if not jeu:
                    (self.source / "jeu.tar.gz").unlink()
                signer(self.source)
                self.refus(self.lancer("restaurer", "--verifier", str(self.source)))

    def test_generations_vides_lua(self):
        a = b'{"format":1,"version":1,"lots":[],"nombre":0}'
        b = b'{"format":1,"version":2,"lots":{},"nombre":0}'
        self.succes(self.publier(dump_version(20), {**JEU, REPRISE: a, "gf_journal/reprise/b.json": b}))


class FichiersJeu(BancExploitation):
    def setUp(self):
        super().setUp()
        self.jeu = {**JEU, REPRISE: json.dumps(EN_ATTENTE).encode(), CUSTOM: b'{"customs":{}}'}
        (self.source / "base.sql.gz").write_bytes(gzip.compress(dump_version(20)))
        (self.source / "format-sol-v2").write_text("discordbot=non\n")
        tar(self.source / "maps.tar.gz", {"maps.json": b'{"attack":[],"redzone":[]}'})
        tar(self.source / "jeu.tar.gz", self.jeu)
        signer(self.source)

    def test_cartes_conformes_a_la_validation_lua(self):
        # Uniquement des constantes construites ci-dessous, sans chargement
        # de contenu des sauvegardes dans l'interpréteur.
        def table_lua(valeur):
            if isinstance(valeur, dict):
                contenu = (f"[{table_lua(k)}]={table_lua(v)}" for k, v in valeur.items())
            elif isinstance(valeur, list):
                contenu = map(table_lua, valeur)
            else:
                return json.dumps(valeur, ensure_ascii=False)
            return "{" + ",".join(contenu) + "}"

        croisement = [{**POINT, "x": x, "y": y} for x, y in ((0, 0), (3, 5), (0, 5), (6, 0))]
        # Le repli à la tolérance de Lua est interdit même sans intersection exacte.
        repli = [{**POINT, "x": x, "y": y} for x, y in ((0, 0), (1, 0), (.5, 5e-9), (0, 10))]
        cas = [
            {"redzone": {}, "attack": []},
            {"redzone": [REDZONE], "attack": [ATTAQUE]},
            {"redzone": [{**REDZONE, "garages": {}, "radius": "1.5e2"}], "attack": []},
            {"redzone": [{**REDZONE, "garages": [POINT], "enabled": False}], "attack": []},
            {}, {"redzone": []}, {"redzone": [], "attack": [], "sections": []},
            {"redzone": 42, "attack": []},
            {"redzone": [{}], "attack": []},
            {"redzone": [REDZONE], "attack": [{**ATTAQUE, "id": REDZONE["id"]}]},
        ]
        for changement in (
            {"id": "!"}, {"enabled": 1}, {"name": "< >"}, {"center": {"x": 1, "z": 2}},
            {"radius": False}, {"radius": "inf"}, {"spawns": []}, {"spawns": [POINT] * 17},
            {"spawns": [{}]}, {"garages": [POINT] * 17}, {"garages": [False]},
        ):
            cas.append({"redzone": [{**REDZONE, **changement}], "attack": []})
        for changement in (
            {"points": [POINT]}, {"points": [POINT] * 3}, {"points": croisement}, {"points": repli},
            {"points": [*ATTAQUE["points"], POINT]}, {"attackSpawn": {}}, {"defenseSpawn": False},
            {"points": [{**POINT, "x": x} for x in (0, 2, 1)] + [{**POINT, "y": 2}]},
        ):
            cas.append({"redzone": [], "attack": [{**ATTAQUE, **changement}]})
        code = "dofile('server-data/resources/[sol]/gf_maps/validation.lua')\n" + "\n".join(
            f"print(GfMapsValidation.catalogue({table_lua(catalogue)}))" for catalogue in cas
        )
        oracle = subprocess.run(["lua5.4", "-"], cwd=RACINE, input=code, capture_output=True, text=True, check=True)
        for catalogue, valide in zip(cas, oracle.stdout.splitlines(), strict=True):
            with self.subTest(carte=catalogue):
                tar(self.source / "maps.tar.gz", {"maps.json": json.dumps(catalogue).encode()})
                signer(self.source)
                resultat = self.lancer("restaurer", "--verifier", str(self.source))
                (self.succes if valide == "true" else self.refus)(resultat)
                self.assertNotIn("Traceback", resultat.stderr)

    def test_personnalisations_anciennes_et_actuelles(self):
        for contenu in (b'{"default":{}}', b'{"customs":[]}', b'{"base":"modele","baseVersion":2,"customs":{}}',
                        JEU[CUSTOM]):
            with self.subTest(contenu=contenu):
                tar(self.source / "jeu.tar.gz", {**self.jeu, CUSTOM: contenu})
                signer(self.source)
                self.succes(self.extraire(self.cible))
                self.assertEqual((self.cible / "jeu" / CUSTOM).read_bytes(), contenu)

    def test_personnalisations_manquantes_avec_volume_present(self):
        self.succes(self.lancer("sauvegarder"))
        matin = self.backups / "20261220-090000"
        jeu = {**self.jeu, "gf_vehicles/custom/.gitkeep": b""}
        del jeu[CUSTOM]
        tar(self.source / "jeu.tar.gz", jeu)
        signer(self.source)
        with self.subTest(action="extraction"):
            self.refus(self.extraire(self.cible))
        with self.subTest(action="publication"):
            self.refus(self.lancer("sauvegarder", HORLOGE="20261220-110000"))
        with self.subTest(action="rotation"):
            self.assertTrue(matin.exists())
        (self.source / "format-sol-v2").unlink()
        (self.source / "base.sql.gz").write_bytes(gzip.compress(SQL))
        signer(self.source)
        self.succes(self.extraire(self.cible))

    def test_import_ancien_des_personnages_conserve_les_entrees_valides(self):
        personnage = json.loads(JEU[PERSONNAGES])["fivem:123"]
        for entrees in ({}, [], {"STEAM:ff": personnage, "entree_rejetee": {}},
                        {"license:123": {**personnage, "seed": "1", "skin": 9}}):
            with self.subTest(entrees=entrees):
                contenu = json.dumps({"characters": entrees}).encode()
                tar(self.source / "jeu.tar.gz", {**self.jeu, PERSONNAGES: contenu})
                signer(self.source)
                self.succes(self.extraire(self.cible))
                self.assertEqual((self.cible / "jeu" / PERSONNAGES).read_bytes(), contenu)

    def test_aucune_rotation_avec_un_fichier_illisible_meme_resigne(self):
        self.succes(self.lancer("sauvegarder"))
        matin = self.backups / "20261220-090000"
        modele = self.racine / "modele"
        shutil.copytree(matin, modele)
        cas = (
            ("maps.json", b'{"attack":[],"redzone":[{}]}'), (CUSTOM, b"{"), (CUSTOM, b'{"customs":{"x":1}}'),
            (CUSTOM, b'{"customs":{},"baseVersion":3}'), (CUSTOM, b'{"default":true}'), (CUSTOM, b'{}'),
            (PERSONNAGES, b"{"), (PERSONNAGES, b'{"characters":42}'),
            (PERSONNAGES, b'{"nimporte":{}}'), (PERSONNAGES, b'{"fivem:123":{"name":"Nom"}}'),
            (PERSONNAGES, JEU[PERSONNAGES].replace(b'"seed":3', b'"seed":-1')),
            (PERSONNAGES, JEU[PERSONNAGES].replace(b'"skin":2', b'"skin":true')),
        )
        for i, (fichier, mauvais) in enumerate(cas):
            dossier = self.backups / f"20261220-10{i:02d}00"
            shutil.copytree(modele, dossier)
            for cible in (self.source, dossier):
                cartes = mauvais if fichier == "maps.json" else CARTES
                jeu = self.jeu if fichier == "maps.json" else {**self.jeu, fichier: mauvais}
                tar(cible / "maps.tar.gz", {"maps.json": cartes})
                tar(cible / "jeu.tar.gz", jeu)
                signer(cible)
            with self.subTest(fichier=fichier, valeur=mauvais, action="extraction"):
                cible = self.racine / f"destination-{i}"
                self.refus(self.lancer("restaurer", "--oui", "--destination", str(cible), str(dossier)))
                self.assertFalse(cible.exists())
            with self.subTest(fichier=fichier, valeur=mauvais, action="publication"):
                self.refus(self.lancer("sauvegarder", HORLOGE=f"20261220-11{i:02d}00"))
        tar(self.source / "jeu.tar.gz", self.jeu)
        self.succes(self.lancer("sauvegarder", HORLOGE="20261221-090000"))
        self.assertTrue((matin / "jeu.tar.gz").exists())
        self.assertEqual(len(list(self.backups.glob("20261220-*"))), len(cas) + 1)


class Sauvegarde(BancExploitation):
    def test_registre_raccourci_ne_dispense_pas_du_journal_ni_ne_remplace_le_lot_sain(self):
        (self.source / "base.sql.gz").write_bytes(gzip.compress(dump_version(20)))
        tar(self.source / "jeu.tar.gz", {**JEU, REPRISE: json.dumps(EN_ATTENTE).encode()})
        self.succes(self.lancer("sauvegarder"))
        matin = self.backups / "20261220-090000"
        douteux = self.backups / "20261220-100000"
        shutil.copytree(matin, douteux)
        for dossier in (self.source, douteux):
            sql = dump_version(20, registre_jusqua=15)
            (dossier / "base.sql.gz").write_bytes(gzip.compress(sql))
            tar(dossier / "jeu.tar.gz", JEU)
        signer(douteux)
        with self.subTest(action="extraction"):
            self.refus(self.lancer("restaurer", "--oui", "--destination", str(self.cible), str(douteux)))
            self.assertFalse(self.cible.exists())
        with self.subTest(action="publication"):
            self.refus(self.lancer("sauvegarder", HORLOGE="20261220-110000"))
            self.assertFalse((self.backups / "20261220-110000").exists())
        with self.subTest(action="conservation"):
            self.assertTrue(matin.exists())
        (self.source / "base.sql.gz").write_bytes(gzip.compress(dump_version(20)))
        tar(self.source / "jeu.tar.gz", {**JEU, REPRISE: json.dumps(EN_ATTENTE).encode()})
        self.succes(self.lancer("sauvegarder", HORLOGE="20261221-090000"))
        with self.subTest(action="rotation"):
            self.assertTrue(matin.exists())
            self.assertTrue(douteux.exists())

    def test_retention_du_dernier_etat_discord_renseigne_meme_apres_un_redemarrage_a_vide(self):
        fichier = self.racine / "etat.json"
        for i, donnees in enumerate(({"compteur": 12}, {"reglementMessage": "1" * 18},
                                      {"giveaways": json.loads(ETAT)["giveaways"]}, {"compteur": 43})):
            with self.subTest(donnees=donnees, chiffre=i % 2):
                etat = {"compteur": 0, "giveaways": [], **donnees}
                fichier.write_text(json.dumps(etat))
                jour = f"202612{20+i}"
                matin = self.backups / (jour + "-090000")
                options = {"BOT": "oui", "AGE_RECIPIENT": "factice" if i % 2 else ""}
                self.succes(self.lancer("sauvegarder", HORLOGE=matin.name, **options))
                fichier.rename(self.racine / ("perdu-" + jour))
                self.succes(self.lancer("sauvegarder", HORLOGE=jour + "-110000", **options))
                self.assertTrue((self.backups / (jour + "-110000")).exists())
                self.assertTrue(matin.exists(), "le nouvel état vierge a évincé le dernier état renseigné")
                self.source = matin
                self.succes(self.extraire(self.cible, AGE_IDENTITY="factice"))
                self.assertEqual(json.loads((self.cible / "discordbot/etat.json").read_text()), etat)
                fichier.write_bytes(ETAT)
                self.succes(self.lancer("sauvegarder", HORLOGE=jour + "-120000", **options))
                self.assertFalse(matin.exists(), "le nouveau lot est lui aussi renseigné")

    def test_refus_registre_isole_incomplet_ou_dump_tronque(self) -> None:
        (self.source / "format-sol-v2").write_text("discordbot=non\n")
        exemples = {
            "registre seul": REGISTRE + FIN_DUMP,
            "tronque apres le registre": SQL.removesuffix(FIN_DUMP),
            "derniere ligne tronquee": SQL[:-8],
            "registre sans date": SQL.replace(b"`appliquee_le`", b"`xxx`"),
            "registre sans contrainte": SQL.replace(b"PRIMARY KEY (`version`)", b"KEY (`version`)"),
            "registre sans somme": SQL.replace(b"'00000001'", b"''"),
            "registre troue": SQL.replace(b"(3,'gf_table_3'", b"(4,'gf_table_3'"),
            "registre incomplet": SQL.replace(REGISTRE, REGISTRE.split(b",\n(15,")[0] + b";\n"),
        }
        for nom in ("gf_coins", "gf_trefles", "gf_stats_players", "gf_player_vehicles", "gf_characters"):
            exemples[nom] = SQL.replace(f"`{nom}`".encode(), b"`autre`")
        for indice, (cas, donnees) in enumerate(exemples.items()):
            (self.source / "base.sql.gz").write_bytes(gzip.compress(donnees))
            signer(self.source)
            with self.subTest(cas=cas, action="publication"):
                self.refus(self.lancer("sauvegarder", HORLOGE=f"20261220-0900{indice:02d}"))
            with self.subTest(cas=cas, action="verification"):
                self.refus(self.lancer("restaurer", "--verifier", str(self.source)))
        self.assertFalse([x for x in self.backups.iterdir() if x.is_dir()])

    def test_retention_conserve_le_dernier_lot_discord(self) -> None:
        self.succes(self.lancer("sauvegarder", BOT="oui", AGE_RECIPIENT="factice"))
        matin = self.backups / "20261220-090000"
        self.succes(self.lancer("sauvegarder", HORLOGE="20261220-100000"))
        self.assertTrue((matin / "discordbot.tar.gz.age").is_file())
        self.succes(self.lancer("sauvegarder", BOT="oui", HORLOGE="20261220-110000"))
        self.assertFalse(matin.exists())
        self.assertTrue((self.backups / "20261220-110000/discordbot.tar.gz").is_file())

    def test_retention_chiffree_sans_cle_privee_et_manifeste_recalcule(self) -> None:
        self.succes(self.lancer("sauvegarder", BOT="oui", AGE_RECIPIENT="factice"))
        matin = self.backups / "20261220-090000"
        douteux = self.backups / "20261220-100000"
        shutil.copytree(matin, douteux)
        trace = self.backups / ".controle-age-20261220-090000"
        historique = self.backups / "20261220-093000"
        shutil.copytree(matin, historique)
        lien = self.backups / "20261220-094000"
        shutil.copytree(matin, lien)
        (self.backups / ".controle-age-20261220-094000").symlink_to(trace)
        shutil.copyfile(trace, self.backups / ".controle-age-20261220-100000")
        (douteux / "discordbot.tar.gz.age").write_bytes(b"remplace")
        signer(douteux)
        self.succes(self.lancer("sauvegarder", HORLOGE="20261221-090000", AGE_RECIPIENT="factice"))
        self.assertTrue((matin / "discordbot.tar.gz.age").is_file())
        self.assertTrue(douteux.is_dir())
        self.assertNotIn("--decrypt", (self.racine / "age-appels").read_text())
        self.succes(self.lancer("sauvegarder", HORLOGE="20261220-110000", BOT="oui", AGE_RECIPIENT="factice"))
        self.assertFalse(matin.exists())
        self.assertFalse(trace.exists())
        self.assertTrue(douteux.is_dir())
        self.assertTrue(historique.is_dir())
        self.assertTrue(lien.is_dir())
        self.succes(self.lancer("restaurer", "--verifier", str(historique), AGE_IDENTITY="factice"))

    def test_publication_chiffree_interrompue_ne_laisse_pas_de_trace_de_controle(self) -> None:
        self.simuler("mv", "#!/bin/sh\nexit 4\n")
        self.refus(self.lancer("sauvegarder", AGE_RECIPIENT="factice"))
        self.assertFalse((self.backups / ".controle-age-20261220-090000").exists())
        self.assertFalse((self.backups / "20261220-090000").exists())
        self.assertEqual(list(self.backups.glob(".sauvegarde.????????")), [])

    def test_lot_resigne_mais_inutilisable_ne_prend_aucune_place_dans_la_retention(self) -> None:
        self.succes(self.lancer("sauvegarder", BOT="oui"))
        matin = self.backups / "20261220-090000"
        familles = ("txdata", "bot", "journal", "sql", "gzip", "deflate", "json")
        for heure, famille in enumerate(familles, 10):
            dossier = self.backups / f"20261220-{heure}0000"
            shutil.copytree(matin, dossier)
            if famille == "txdata":
                txdata_vide(dossier)
            elif famille == "bot":
                etat = json.loads(ETAT)
                etat["giveaways"][0].update(fini=True, gagnantsTires=["5" * 18], publication={})
                tar(dossier / "discordbot.tar.gz", {"etat.json": json.dumps(etat).encode()})
            elif famille == "journal":
                (dossier / "base.sql.gz").write_bytes(gzip.compress(dump_version(20)))
            elif famille == "deflate":
                # L'en-tête gzip est intact mais le premier bloc DEFLATE a un type interdit.
                (dossier / "base.sql.gz").write_bytes(b"\x1f\x8b\x08" + bytes(7) + b"\x07" + bytes(8))
            elif famille == "json":
                tar(dossier / "maps.tar.gz", {"maps.json": b'{"a":' * 2000 + b"0" + b"}" * 2000})
            else:
                (dossier / "base.sql.gz").write_bytes(gzip.compress(b"") if famille == "sql" else b"invalide")
            signer(dossier)
            with self.subTest(famille=famille):
                controle = self.lancer("restaurer", "--verifier", str(dossier))
                self.refus(controle)
                self.assertNotIn("Traceback", controle.stderr)
        resultat = self.lancer("sauvegarder", HORLOGE="20261221-090000")
        self.succes(resultat)
        self.assertTrue((matin / "discordbot.tar.gz").is_file())
        self.assertEqual(resultat.stderr.count("hors rétention"), len(familles))
        self.assertEqual(len(list(self.backups.glob("20261220-*"))), len(familles) + 1)

    def test_publication_refusee_avec_ancien_bot_et_publication_incoherente(self) -> None:
        (self.racine / "src/lib/stockage.js").write_text("module.exports = {};")
        etat = json.loads(ETAT)
        etat["giveaways"][0].update(fini=True, gagnantsTires=["5" * 18], publication={})
        (self.racine / "etat.json").write_text(json.dumps(etat))
        self.refus(self.lancer("sauvegarder", BOT="oui"))
        self.assertFalse((self.backups / "20261220-090000").exists())

    def test_txadmin_desactive_conserve_les_comptes_existants_et_refuse_un_doute(self) -> None:
        self.refus(self.lancer("sauvegarder", PANNE="txadmin"))
        self.succes(self.lancer("sauvegarder", PANNEAU="false"))
        self.source = self.backups / "20261220-090000"
        self.succes(self.extraire(self.cible))
        self.assertTrue((self.cible / "txdata/txAdmin.db").is_file())
        self.assertEqual((self.cible / "txdata/txAdmin.db").read_bytes(), b"compte test")

    def test_refus_concours_incomplet_ou_etat_temporaire_orphelin(self) -> None:
        etat = self.racine / "etat.json"
        etat.write_bytes(b'{"compteur":12,"giveaways":[{"nom":"temoin"}]}')
        with self.subTest(cas="concours incomplet"):
            self.refus(self.lancer("sauvegarder", BOT="oui"))
        etat.rename(self.racine / "etat.json.tmp")
        with self.subTest(cas="temporaire orphelin"):
            self.refus(self.lancer("sauvegarder", BOT="oui", HORLOGE="20261220-090001"))
        self.assertFalse([x for x in self.backups.iterdir() if x.is_dir()])

    def test_un_refus_du_module_de_stockage_du_bot_est_bloquant(self) -> None:
        (self.racine / "src/lib/stockage.js").write_text(
            'module.exports = {ouvrir() { throw new Error("etat refuse par le bot"); }};'
        )
        resultat = self.lancer("sauvegarder", BOT="oui")
        self.refus(resultat)
        self.assertIn("etat refuse par le bot", resultat.stderr)

    def test_bot_neuf_et_refus_etat_perdu_ou_corrompu(self) -> None:
        etat = self.racine / "etat.json"
        etat.unlink()
        (self.racine / "etat.json.bak").write_bytes(ETAT)
        self.refus(self.lancer("sauvegarder", BOT="oui"))
        (self.racine / "etat.json.bak").unlink()
        etat.write_bytes(b"{")
        self.refus(self.lancer("sauvegarder", BOT="oui"))
        etat.unlink()
        self.succes(self.lancer("sauvegarder", BOT="oui"))
        self.source = self.backups / "20261220-090000"
        self.succes(self.extraire(self.cible))
        contenu = json.loads((self.cible / "discordbot/etat.json").read_text())
        self.assertEqual(contenu, {"compteur": 0, "giveaways": []})

    def test_aucune_publication_sur_erreur_ou_flux_vide(self) -> None:
        for i, panne in enumerate(("vide", "sql", "jeu", "profil", "bot")):
            with self.subTest(panne=panne):
                self.refus(self.lancer("sauvegarder", BOT="oui", PANNE=panne, HORLOGE=f"20261220-09000{i}"))
                self.assertFalse([x for x in self.backups.iterdir() if x.is_dir()])

    def test_collision_puis_echec_et_retention_ignorent_les_tentatives_ratees(self) -> None:
        self.succes(self.lancer("sauvegarder"))
        premier = self.backups / "20261220-090000"
        avant = (premier / "base.sql.gz").read_bytes()
        self.refus(self.lancer("sauvegarder", PANNE="sql"))
        self.assertEqual((premier / "base.sql.gz").read_bytes(), avant)
        self.refus(self.lancer("sauvegarder", HORLOGE="20261220-100000", PANNE="sql"))
        self.assertFalse((self.backups / "20261220-100000").exists())
        incomplet = self.backups / "20261220-110000"
        incomplet.mkdir()
        (incomplet / "manifeste.sha256").write_text("")
        corrompu = self.backups / "20261220-120000"
        shutil.copytree(premier, corrompu)
        (corrompu / "base.sql.gz").write_bytes(b"")
        self.succes(self.lancer("sauvegarder", HORLOGE="20261221-090000"))
        self.assertEqual((premier / "base.sql.gz").read_bytes(), avant)
        self.assertTrue(incomplet.is_dir())
        self.assertTrue(corrompu.is_dir())
        self.succes(self.lancer("sauvegarder", HORLOGE="20261221-100000"))
        self.assertFalse((self.backups / "20261221-090000").exists())

    def test_retention_avec_date_bsd_ne_touche_pas_un_dossier_voisin(self) -> None:
        for nom in ("archives-images", "20261111-083000"):
            dossier = self.backups / nom
            dossier.mkdir()
            (dossier / "temoin").write_text("ok")
            os.utime(dossier, (1, 1))
        self.succes(self.lancer("sauvegarder", DATE_BSD="oui"))
        for nom in ("archives-images", "20261111-083000"):
            self.assertTrue((self.backups / nom / "temoin").is_file())

    def test_retention_14_jours_4_semaines_iso_et_historiques_preserves(self) -> None:
        self.succes(self.lancer("sauvegarder", HORLOGE="20260101-090000"))
        debut = date(2026, 1, 1)
        modele = self.backups / "20260101-090000"
        for i in range(1, 40):
            shutil.copytree(modele, self.backups / f"{debut + timedelta(days=i):%Y%m%d}-090000")
        ancien = self.backups / "20250101-090000"
        sauvegarde(ancien)
        self.succes(self.lancer("sauvegarder", HORLOGE="20260210-090000", DATE_BSD="oui"))
        # Mardi 10 février 2026. Le 25 janvier est le dernier lot de la
        # quatrième semaine ISO et se trouve hors des quatorze derniers jours.
        attendus = {f"{debut + timedelta(days=i):%Y%m%d}-090000" for i in range(27, 41)}
        attendus.update(("20260125-090000", ancien.name))
        self.assertEqual({x.name for x in self.backups.iterdir() if x.is_dir()}, attendus)

    def test_toutes_les_familles_avec_bot_chiffrees_et_restaurees(self) -> None:
        self.succes(self.lancer("sauvegarder", BOT="oui", AGE_RECIPIENT="factice"))
        self.source = self.backups / "20261220-090000"
        self.assertFalse(list(self.source.glob("*.gz")))
        self.assertIn("discordbot.tar.gz.age", (self.source / "manifeste.sha256").read_text())
        self.cible.mkdir()
        (self.cible / "ancien").touch()
        self.succes(self.extraire(self.cible, AGE_IDENTITY="factice"))
        self.assertFalse((self.cible / "ancien").exists())
        self.assertEqual((self.cible / "base.sql").read_bytes(), SQL)
        self.assertEqual((self.cible / "txdata" / "txAdmin.db").read_bytes(), b"compte test")
        catalogue = (self.cible / "maps" / "maps.json").read_bytes()
        self.assertEqual(catalogue, CARTES)
        self.assertIn("sections", [m["id"] for m in json.loads(catalogue)["redzone"]])
        etat = self.cible / "discordbot" / "etat.json"
        self.assertEqual(json.loads(etat.read_bytes()), json.loads(ETAT))
        lecture = subprocess.run(
            ["node", "-e", 'console.log(JSON.stringify(require("./src/lib/stockage").lire(process.argv[1])))',
             str(etat)],
            text=True, capture_output=True, check=True, cwd=self.racine,
        )
        self.assertEqual(json.loads(lecture.stdout), json.loads(ETAT))
        for nom, contenu in JEU.items():
            self.assertEqual((self.cible / "jeu" / nom).read_bytes(), contenu)
        self.assertEqual(self.cible.stat().st_mode & 0o077, 0)
        (self.source / "manifeste.sha256").unlink()
        self.refus(self.lancer("restaurer", "--verifier", str(self.source), AGE_IDENTITY="factice"))


class Volumes(BancExploitation):
    """Les volumes sont de simples dossiers jetables, les changements d'UID sont simulés."""

    def setUp(self) -> None:
        super().setUp()
        self.simuler("chown", '#!/bin/sh\necho "$*" >> droits\n')
        self.simuler("mountpoint", '#!/bin/sh\n[ "${PANNE:-}" != montage ]\n')
        self.simuler("find", r"""#!/bin/sh
case "$*" in
  *-uid*)
    echo "$*" >> controles
    if [ "${PANNE:-}" = droits ]; then echo mauvais-proprietaire; fi ;;
  *) exec /usr/bin/find "$@" ;;
esac
""")
        self.succes(self.lancer("sauvegarder", BOT="oui"))
        self.source = self.backups / "20261220-090000"
        self.succes(self.extraire(self.cible))
        self.volumes = self.racine / "volumes"
        self.contenu = {
            "txdata/txAdmin.db": b"compte test",
            "maps/maps.json": CARTES,
            "characters/characters.json": JEU["gf_lobby/data/characters.json"],
            "thumbs/vehicles/temoin.png": JEU["gf_thumbs/thumbs/vehicles/temoin.png"],
            "vehicles/custom.json": JEU["gf_vehicles/custom/custom.json"],
            "discordbot/etat.json": ETAT,
        }
        for chemin in self.contenu:
            (self.volumes / chemin.split("/")[0]).mkdir(parents=True)

    def copier(self, *args: str, **variables: str):
        return self.lancer("recopier-volumes", str(self.cible), str(self.volumes), *args, **variables)

    def test_inventaire_extraction_exige_chaque_volume_et_chaque_fichier_avant_remplacement(self):
        (self.source / "base.sql.gz").write_bytes(gzip.compress(dump_version(20)))
        tar(self.source / "jeu.tar.gz", {**JEU, REPRISE: json.dumps(EN_ATTENTE).encode()})
        signer(self.source)
        (self.volumes / "journal").mkdir()
        for nom in ("jeu", "discordbot", "jeu/gf_journal/reprise", "jeu/" + REPRISE, "jeu/" + CUSTOM,
                    "jeu/" + PERSONNAGES, "base.sql", "inventaire-sol", "modification"):
            self.succes(self.extraire(self.cible))
            if nom == "modification":
                (self.cible / "discordbot/etat.json").write_text("{}")
            elif (self.cible / nom).exists():
                (self.cible / nom).rename(self.racine / ("ecart-" + nom.replace("/", "-")))
            for mode in ("--verifier", "--remplacer"):
                with self.subTest(perte=nom, operation=mode):
                    temoin = self.volumes / "txdata/temoin"
                    temoin.write_text("ancien")
                    self.refus(self.copier(mode))
                    self.assertTrue(temoin.exists())
                    self.assertEqual(temoin.read_text(), "ancien")
                    self.assertFalse((self.racine / "droits").exists())

    def test_reprise_explicite_de_txdata_historique_vide_preserve_la_cible(self):
        temoin = self.volumes / "txdata/temoin"
        temoin.write_text("compte existant")
        for recent in (True, False):
            with self.subTest(recent=recent):
                if not recent:
                    for nom in ("format-sol-v2", "jeu.tar.gz", "discordbot.tar.gz"):
                        (self.source / nom).unlink()
                txdata_vide(self.source)
                signer(self.source)
                self.refus(self.lancer("restaurer", "--verifier", str(self.source)))
                options = ("--txadmin-desactive", str(self.source))
                self.succes(self.lancer("restaurer", "--verifier", *options))
                self.succes(self.lancer("restaurer", "--oui", "--force", "--destination", str(self.cible), *options))
                self.assertFalse((self.cible / "txdata").exists())
                self.assertTrue((self.cible / "sans-txadmin").is_file())
                self.succes(self.copier("--verifier"))
                self.succes(self.copier("--remplacer"))
                self.assertEqual(temoin.read_text(), "compte existant")
                self.assertEqual((self.volumes / "maps/maps.json").read_bytes(), CARTES)
                self.refus(self.lancer("restaurer", "--verifier", str(self.source)))

    def test_recuperation_explicite_ni_compte_efface_ni_archive_absente_ou_tronquee(self):
        for contenu in (b"comptes existants", b"", None):
            with self.subTest(taille=contenu):
                if contenu is None:
                    (self.source / "txdata.tar.gz").unlink()
                else:
                    tar(self.source / "txdata.tar.gz", {"txAdmin.db": contenu})
                signer(self.source)
                self.refus(self.lancer("restaurer", "--verifier", "--txadmin-desactive", str(self.source)))

    def test_txadmin_historique_chiffre_et_essai_avec_chemins_reels(self):
        txdata_vide(self.source)
        photo = "gf_thumbs/thumbs/vehicles/Été en ville.png"
        tar(self.source / "jeu.tar.gz", {**JEU, photo: b"temoin", "gf_lobby/data/.gitkeep": b""})
        for fichier in self.source.glob("*.gz"):
            fichier.rename(fichier.with_suffix(".gz.age"))
        signer(self.source)
        self.succes(self.lancer("restaurer", "--oui", "--force", "--txadmin-desactive",
                                "--destination", str(self.cible), str(self.source), AGE_IDENTITY="factice"))
        self.assertEqual((self.racine / "age-appels").read_text().splitlines(), ["--decrypt"] * 5)
        for nom in ("restore-compose.yml", "fxserver.log"):
            (self.cible / nom).write_text("contenu de l'essai")
        self.succes(self.copier("--verifier"))
        self.succes(self.copier("--remplacer"))
        self.assertEqual((self.volumes / "thumbs/vehicles/Été en ville.png").read_bytes(), b"temoin")
        self.assertFalse((self.volumes / "txdata/txAdmin.db").exists())

    def test_txadmin_desactive_et_volume_neuf_ne_remplacent_pas_les_comptes(self) -> None:
        precedent = self.source
        (self.racine / "txdata/txAdmin.db").unlink()
        txdata_vide(self.racine / "source")
        self.succes(self.lancer("sauvegarder", HORLOGE="20261220-100000", BOT="oui", PANNEAU="false"))
        self.source = self.backups / "20261220-100000"
        self.assertIn("txadmin=non", (self.source / "format-sol-v2").read_text())
        self.assertTrue((precedent / "txdata.tar.gz").is_file())
        self.succes(self.extraire(self.cible))
        temoin = self.volumes / "txdata/temoin"
        temoin.write_text("ancien")
        self.succes(self.copier("--remplacer"))
        self.assertEqual(temoin.read_text(), "ancien")
        self.assertEqual((self.volumes / "maps/maps.json").read_bytes(), self.contenu["maps/maps.json"])

    def test_perte_du_fichier_txadmin_apres_extraction_bloque_la_recopie(self) -> None:
        (self.cible / "txdata/txAdmin.db").unlink()
        temoin = self.volumes / "txdata/temoin"
        temoin.write_text("ancien")
        self.refus(self.copier("--remplacer"))
        self.assertEqual(temoin.read_text(), "ancien")
        self.assertFalse((self.volumes / "maps/maps.json").exists())

    def test_septieme_volume_si_present_et_protection_des_generations(self):
        # Refaire une véritable extraction, avec l'inventaire des sept volumes.
        ancienne = self.source
        self.source = self.racine / "avec-journal"
        shutil.copytree(ancienne, self.source)
        tar(self.source / "jeu.tar.gz", {**JEU, REPRISE: json.dumps(EN_ATTENTE).encode()})
        signer(self.source)
        self.succes(self.extraire(self.cible))
        journal = self.cible / "jeu" / REPRISE
        self.refus(self.copier("--remplacer"))
        self.assertFalse((self.volumes / "maps" / "maps.json").exists())
        (self.volumes / "journal").mkdir()
        self.succes(self.copier())
        self.assertEqual((self.volumes / "journal" / "a.json").read_bytes(), journal.read_bytes())
        self.assertEqual((self.racine / "droits").read_text().count("10001:10001"), 6)
        shutil.rmtree(journal.parent)
        self.refus(self.copier("--remplacer"))
        self.source = ancienne
        self.succes(self.extraire(self.cible))
        self.succes(self.copier("--remplacer"))
        self.assertEqual(json.loads((self.volumes / "journal/a.json").read_bytes()), EN_ATTENTE)

    def test_six_volumes_et_controle_des_proprietaires(self) -> None:
        self.succes(self.copier())
        for chemin, contenu in self.contenu.items():
            self.assertEqual((self.volumes / chemin).read_bytes(), contenu)
        droits = (self.racine / "droits").read_text()
        self.assertEqual(droits.count("10001:10001"), 5)
        self.assertIn("1000:1000", droits)
        controles = (self.racine / "controles").read_text()
        self.assertEqual(controles.count("-uid 10001"), 5)
        self.assertIn("-gid 1000", controles)
        self.refus(self.copier())
        self.refus(self.copier("--remplacer", PANNE="droits"))
        self.succes(self.copier("--remplacer"))

    def test_precontrole_sur_volumes_non_vides_sans_ecriture(self) -> None:
        temoin = self.volumes / "txdata" / "temoin"
        temoin.write_text("ancien")
        self.succes(self.copier("--verifier"))
        self.assertEqual(temoin.read_text(), "ancien")
        self.assertFalse((self.volumes / "maps" / "maps.json").exists())
        self.assertFalse((self.racine / "droits").exists())

    def test_aucun_ecrasement_sur_dossier_manquant_ou_recouvrement(self) -> None:
        temoin = self.volumes / "txdata" / "temoin"
        temoin.write_text("ancien")
        self.refus(self.copier("--remplacer", PANNE="montage"))
        self.assertEqual(temoin.read_text(), "ancien")
        (self.volumes / "vehicles").rmdir()
        self.refus(self.copier("--remplacer"))
        self.assertEqual(temoin.read_text(), "ancien")
        (self.volumes / "vehicles").symlink_to(self.cible / "txdata", target_is_directory=True)
        self.refus(self.copier("--remplacer"))
        self.assertEqual(temoin.read_text(), "ancien")
        self.assertTrue((self.cible / "txdata" / "txAdmin.db").exists())

    def test_refus_une_source_remplacee_par_un_lien(self) -> None:
        carte = self.cible / "maps/maps.json"
        carte.unlink()
        carte.symlink_to(self.racine / "etat.json")
        temoin = self.volumes / "txdata" / "temoin"
        temoin.write_text("ancien")
        self.refus(self.copier("--remplacer"))
        self.assertEqual(temoin.read_text(), "ancien")


class CibleReprise(BancExploitation):
    def test_digest_base_et_compte_de_l_essai_exiges_avant_et_apres_bascule(self) -> None:
        image = "exemple.invalid/sol@sha256:" + "a" * 64
        self.simuler("docker", r"""#!/usr/bin/env bash
set -eu
case "$*" in
  *" config --format json") cat modele ;;
  *" exec -T mariadb sh "*)
    while [ "$1" != sh ]; do shift; done
    MARIADB_DATABASE="$BASE" MARIADB_USER="$COMPTE" "$@" ;;
  *" ps -q fxserver") echo fx ;;
  "image inspect "*) echo image-attendue ;;
  "inspect "*"Config.Image"*) echo "$REFERENCE" ;;
  "inspect "*".Image"*) echo "$IMAGE" ;;
  *) exit 90 ;;
esac
""")
        for cas in ("ok", "tag", "image", "base", "compte", "hote", "base active", "compte actif", "id", "digest"):
            with self.subTest(cas=cas):
                services = {
                    nom: {"environment": {"MARIADB_DATABASE": "base_demo", "MARIADB_USER": "agent_demo"}}
                    for nom in ("mariadb", "fxserver")
                }
                services["fxserver"]["image"] = image if cas != "image" else image[:-1] + "b"
                services["fxserver"]["environment"]["DB_HOST"] = "autre" if cas == "hote" else "mariadb"
                if cas == "base":
                    services["fxserver"]["environment"]["MARIADB_DATABASE"] = "autre"
                if cas == "compte":
                    services["mariadb"]["environment"]["MARIADB_USER"] = "autre"
                (self.racine / "modele").write_text(json.dumps({"services": services}))
                variables = {
                    "BASE": "autre" if cas == "base active" else "base_demo",
                    "COMPTE": "autre" if cas == "compte actif" else "agent_demo",
                    "IMAGE": "autre" if cas == "id" else "image-attendue",
                    "REFERENCE": "autre" if cas == "digest" else image,
                }
                commande = ("verifier-cible-reprise", "exemple.invalid/sol:main" if cas == "tag" else image,
                            "base_demo", "agent_demo")
                avant = self.lancer(*commande, **variables)
                apres = self.lancer(*commande, "--demarree", **variables)
                (self.succes if cas in ("ok", "id", "digest") else self.refus)(avant)
                (self.succes if cas == "ok" else self.refus)(apres)
        guide = (RACINE / "docs/runbooks/restauration.md").read_text(encoding="utf-8")
        controle = 'bash scripts/verifier-cible-reprise.sh "$image_essai" "$base_essai" "$compte_essai"'
        self.assertIn(controle, guide.split("DROP DATABASE")[0])
        self.assertIn(controle + " --demarree", guide.split("prod up -d --wait mariadb fxserver")[-1])


class ComposeReprise(unittest.TestCase):
    """La CLI Compose normalise des modèles isolés sans démarrage ni accès au démon."""

    def config(self, modele: str, **variables: str) -> dict:
        exiger(self, "docker", shutil.which("docker"))
        with tempfile.TemporaryDirectory(prefix="sol-modele-") as temporaire:
            dossier = Path(temporaire)
            (dossier / "compose.yml").write_text(modele, encoding="utf-8")
            resultat = subprocess.run(
                ["docker", "compose", "-f", "compose.yml", "--profile", "*", "config", "--format", "json"],
                cwd=dossier, capture_output=True, text=True, timeout=20, check=False,
                env={"PATH": os.environ["PATH"], "HOME": temporaire, **variables},
            )
        self.assertEqual(resultat.returncode, 0, resultat.stderr)
        return json.loads(resultat.stdout)

    def test_preproduction_conserve_les_droits_de_demarrage_mariadb(self) -> None:
        modele = (RACINE / "docker-compose.staging.yml").read_text(encoding="utf-8")
        services = self.config(modele, STAGING_IMAGE_REF="exemple.invalid/sol:test")["services"]
        self.assertEqual(services["fxserver"]["cap_drop"], ["ALL"])
        self.assertIn("no-new-privileges:true", services["mariadb"]["security_opt"])
        self.assertNotIn("ALL", services["mariadb"].get("cap_drop", []))

    def test_demarrage_preproduction_sans_panneau_ni_alerte_de_production(self) -> None:
        modele = (RACINE / "docker-compose.staging.yml").read_text(encoding="utf-8")
        services = self.config(modele, STAGING_IMAGE_REF="exemple.invalid/sol:test")["services"]
        self.assertEqual(services["fxserver"]["environment"].get("TXADMIN"), "false")
        self.assertEqual(services["fxserver"]["environment"].get("MAX_PLAYERS"), "48")
        guide = (RACINE / "docs/runbooks/mise-a-jour.md").read_text(encoding="utf-8")
        lancement = guide.split("docker compose -f docker-compose.staging.yml up")[0]
        self.assertIn("TXADMIN=false MAX_PLAYERS=48", lancement)
        self.assertIn("SANTE_STATE_FILE=backups/.sante-staging", guide)
        self.assertIn("ALERT_WEBHOOK=", guide)

    def test_reprise_par_defaut_et_noms_personnalises_avec_tous_les_volumes(self) -> None:
        guide = (RACINE / "docs/runbooks/restauration.md").read_text(encoding="utf-8")
        modele = re.search(r"```yaml\n(.*?)\n```", guide, re.DOTALL)[1]
        socle = (RACINE / "docker-compose.yml").read_text(encoding="utf-8")
        image = re.search(r"image: (mariadb:11\.4@sha256:[0-9a-f]{64})", socle)[1]
        for valeurs in ({}, {"MARIADB_DATABASE": "base_demo", "MARIADB_USER": "agent_demo"}):
            with self.subTest(valeurs=valeurs):
                pile = self.config(modele, RESTORE_IMAGE_REF="exemple.invalid/sol:test", **valeurs)
                services = pile["services"]
                for nom in ("MARIADB_DATABASE", "MARIADB_USER"):
                    for service in ("mariadb", "fxserver"):
                        self.assertEqual(services[service]["environment"].get(nom), valeurs.get(nom, "sol"))
                self.assertEqual(services["mariadb"]["image"], image)
                self.assertEqual(services["outils"]["image"], image)
                montages = {v["target"] for v in services["fxserver"]["volumes"]}
                for nom in ("gf_maps/data", "gf_lobby/data", "gf_thumbs/thumbs", "gf_vehicles/custom", "gf_journal/reprise"):
                    self.assertIn(f"/opt/fivem/server-data/resources/[sol]/{nom}", montages)
                self.assertIn("/opt/fivem/txData", montages)
                self.assertIn("/volumes/journal", [v["target"] for v in services["outils"]["volumes"]])
                self.assertIn("sol-restore-journal", [v["name"] for v in pile["volumes"].values()])
                self.assertFalse(services["fxserver"].get("ports"))
                self.assertFalse(any("sol-prod" in v["name"] for v in pile["volumes"].values()))
                self.assertIn("sol-restore-discordbot", [v["name"] for v in pile["volumes"].values()])
        for attendu in ("10001:10001", "1000:1000", "sol-prod-thumbs", "sol-prod-vehicles", "sol-prod-discordbot", "sol-prod-journal"):
            self.assertIn(attendu, guide)

    def test_bascule_relance_uniquement_le_bot_qui_tournait(self) -> None:
        guide = (RACINE / "docs/runbooks/restauration.md").read_text(encoding="utf-8")
        avant = guide.find("prod --profile discord ps --status running -q discord-bot")
        arret = guide.find("prod --profile discord stop fxserver discord-bot")
        reprise = guide.find("prod up -d --wait mariadb fxserver")
        self.assertGreaterEqual(avant, 0)
        self.assertLess(avant, arret)
        self.assertLess(arret, reprise)
        self.assertRegex(guide[reprise:], r'if \[ -n "\$bot_actif" \]; then\s+prod --profile discord up -d --wait discord-bot')
