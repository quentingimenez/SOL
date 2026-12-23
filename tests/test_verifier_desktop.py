"""Le contrôle sous Docker Desktop ne doit demander aucun accès au poste."""

from __future__ import annotations

import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

from outils import bash, exiger

RACINE = Path(__file__).resolve().parents[1]
LANCEUR = "scripts/verifier-docker.sh"

# Reproduit l'entrée standard du conteneur dans un répertoire jetable.
# Même si la commande régresse, ce double n'appelle jamais le vrai Docker.
DOCKER = r"""#!/usr/bin/env bash
set -eu
printf '%s\n' "$*" >> "$JOURNAL"
if [ "$1" = info ]; then
    printf '%s\n' "${PLATEFORME:-Linux}"
    exit 0
fi
[ "$1" = run ] || exit 3
case " $* " in
    *" -v "*|*" --mount"*|*" --volume"*|*" --volumes-from"*) exit 32 ;;
esac
[ "${ERREUR_DOCKER:-0}" = 0 ] || exit 36
while [ "$#" -gt 0 ] && [ "$1" != "sol-verifier:essai" ]; do shift; done
shift
cd "$CIBLE"
if [ "${CASSER_ARCHIVE:-0}" = 1 ]; then
    cat >/dev/null
    printf 'incomplet' | "$@"
else
    exec "$@"
fi
"""

VERIFIER = r"""#!/usr/bin/env bash
set -eu
[ ! -e .git/config.worktree ]
git ls-files --error-unmatch scripts/verifier.sh >/dev/null
printf 'contrôle lancé\n'
exit "${ERREUR_TEST:-0}"
"""


class VerificationDesktop(unittest.TestCase):
    def setUp(self) -> None:
        self.bash = bash()
        exiger(self, "bash", self.bash)
        for outil in ("tar", "git"):
            exiger(self, outil, shutil.which(outil))
        dossier = tempfile.TemporaryDirectory(prefix="sol bureau ")
        self.addCleanup(dossier.cleanup)
        base = Path(dossier.name)
        self.depot = base / "poste"
        self.cible = base / "conteneur"
        self.journal = base / "docker.txt"
        self.bin = base / "bin"
        for p in (self.cible, self.bin, self.depot / "scripts"):
            p.mkdir(parents=True)
        self.outil("docker", DOCKER)
        shutil.copyfile(RACINE / LANCEUR, self.depot / LANCEUR)
        self.creer("scripts/verifier.sh", VERIFIER)
        self.creer(".gitignore", ".env\n.env.*\n!.env.example\nsecrets/\ncache/\n")
        self.creer(".env.example", "modele")
        self.creer(".env", "confidentiel")
        self.creer("secrets/db_password", "confidentiel")
        self.creer("cache/fichier", "temporaire")
        self.creer("suivi", "initial")
        efface = self.creer("effacé", "retiré")
        self.git("init", "--quiet")
        self.git("add", "--", ".")
        efface.unlink()
        self.creer("suivi", "nouveau")
        self.creer("-nouveau avec espaces", "nouveau")
        self.creer("server-data/resources/[sol]/répertoire/perso.lua", "return 1")
        self.creer("saut\nde ligne", "test")
        self.creer(".git/prive", "invisible")

    def creer(self, chemin: str, contenu: str) -> Path:
        p = self.depot / chemin
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(contenu, encoding="utf-8", newline="\n")
        return p

    def outil(self, nom: str, contenu: str) -> None:
        p = self.bin / nom
        p.write_text(contenu, encoding="utf-8", newline="\n")
        p.chmod(0o755)

    def git(self, *args: str) -> None:
        subprocess.run(["git", *args], cwd=self.depot, check=True, capture_output=True, timeout=15)

    def lancer(self, **options: str) -> subprocess.CompletedProcess[str]:
        env = os.environ.copy()
        for nom in ("GF_DANS_IMAGE_VERIFIER", "MSYSTEM", "WSL_DISTRO_NAME", "WSL_INTEROP", "OS"):
            env.pop(nom, None)
        env.update({
            "GF_VERIFIER_IMAGE": "sol-verifier:essai",
            "GF_GARDER_CACHE": "1",
            "PATH": os.pathsep.join([str(self.bin), env["PATH"]]),
            "JOURNAL": str(self.journal),
            "CIBLE": str(self.cible),
            "OS": "Windows_NT",
        })
        env.update(options)
        self.journal.write_text("", encoding="utf-8")
        return subprocess.run(
            [self.bash, LANCEUR], cwd=self.depot, check=False, capture_output=True,
            text=True, encoding="utf-8", errors="replace", timeout=30, env=env,
        )

    def verifier_copie(self, **options: str) -> None:
        resultat = self.lancer(**options)
        self.assertEqual(resultat.returncode, 0, resultat.stderr)
        self.assertIn("contrôle lancé", resultat.stdout)
        journal = self.journal.read_text(encoding="utf-8")
        self.assertIn("run ", journal)
        self.assertNotIn(str(self.depot), journal)
        self.assertNotIn(":/depot", journal)
        for p in ("suivi", "-nouveau avec espaces", "server-data/resources/[sol]/répertoire/perso.lua",
                  "saut\nde ligne", ".env.example"):
            self.assertEqual((self.cible / p).read_bytes(), (self.depot / p).read_bytes())
        for p in ("effacé", ".env", "secrets", "cache", ".git/prive"):
            self.assertFalse((self.cible / p).exists(), p)
        self.assertEqual((self.depot / ".env").read_text(encoding="utf-8"), "confidentiel")

    def test_windows(self) -> None:
        self.verifier_copie()

    def test_git_bash(self) -> None:
        self.verifier_copie(OS="", MSYSTEM="MINGW64")

    def test_wsl(self) -> None:
        self.verifier_copie(OS="", WSL_DISTRO_NAME="Ubuntu")

    def test_wsl_sans_nom_de_distribution(self) -> None:
        self.verifier_copie(OS="", WSL_INTEROP="/run/WSL/42_interop")

    def test_demon_desktop_sans_variable_windows(self) -> None:
        self.verifier_copie(OS="", PLATEFORME="Docker Desktop")

    def test_garde_le_code_de_sortie_des_tests(self) -> None:
        resultat = self.lancer(ERREUR_TEST="7")
        self.assertEqual(resultat.returncode, 7, resultat.stderr)
        self.assertIn("contrôle lancé", resultat.stdout)

    def test_erreur_du_demon(self) -> None:
        self.assertEqual(self.lancer(ERREUR_DOCKER="1").returncode, 36)

    def test_tar_incomplet(self) -> None:
        resultat = self.lancer(CASSER_ARCHIVE="1")
        self.assertNotEqual(resultat.returncode, 0)
        self.assertNotIn("contrôle lancé", resultat.stdout)

    def refuser_avant_transfert(self) -> None:
        resultat = self.lancer()
        self.assertNotEqual(resultat.returncode, 0, resultat.stdout)
        self.assertNotIn("run ", self.journal.read_text(encoding="utf-8"))
        self.assertFalse(list(self.cible.iterdir()))

    def test_secret_force_dans_git(self) -> None:
        self.git("add", "--force", ".env")
        self.refuser_avant_transfert()

    def test_meme_sans_regle_git_les_donnees_de_jeu_restent_privees(self) -> None:
        self.creer("server-data/resources/[sol]/gf_journal/reprise/a.json", "prive")
        self.refuser_avant_transfert()

    def test_lien_vers_un_secret(self) -> None:
        (self.depot / "alias").symlink_to(self.depot / ".env")
        self.refuser_avant_transfert()

    def test_parent_remplace_par_un_lien(self) -> None:
        p = self.creer("local/secret", "initial")
        self.git("add", "--", "local")
        p.unlink()
        p.parent.rmdir()
        autre = self.depot.parent / "exterieur"
        autre.mkdir()
        (autre / "secret").write_text("privé", encoding="utf-8")
        p.parent.symlink_to(autre, target_is_directory=True)
        self.refuser_avant_transfert()

    def test_git_indisponible(self) -> None:
        self.outil("git", "#!/usr/bin/env bash\nexit 1\n")
        self.refuser_avant_transfert()

    def test_liste_git_partielle(self) -> None:
        self.outil("git", "#!/usr/bin/env bash\n[ \"$1\" = rev-parse ] && exit 0\nprintf 'suivi\\0'\nexit 1\n")
        self.refuser_avant_transfert()

    def test_git_pour_windows_depuis_wsl(self) -> None:
        git = shutil.which("git")
        self.outil("git", "#!/usr/bin/env bash\n[ -f scripts/verifier-docker.sh ] && [ -f .git/prive ] && exit 1\n"
                          f"exec '{git}' \"$@\"\n")
        self.outil("git.exe", f"#!/usr/bin/env bash\nexec '{git}' \"$@\"\n")
        self.outil("wslpath", "#!/usr/bin/env bash\n[ \"$1\" = -w ] && printf '%s\\n' \"$2\"\n")
        self.verifier_copie(OS="", WSL_DISTRO_NAME="Ubuntu")

    def test_tar_signale_une_erreur_apres_transfert(self) -> None:
        tar = shutil.which("tar")
        self.outil("tar", f"#!/usr/bin/env bash\n'{tar}' \"$@\" || exit 1\n"
                          "if [ \"$1\" = -cf ]; then exit 31; fi\n")
        self.assertEqual(self.lancer().returncode, 31)

    def test_ne_pas_lire_un_tube(self) -> None:
        os.mkfifo(self.depot / "tube")
        self.git("update-index", "--add", "--cacheinfo", "100644," + self.objet() + ",tube")
        self.refuser_avant_transfert()

    def objet(self) -> str:
        return subprocess.check_output(
            ["git", "hash-object", "suivi"], cwd=self.depot, text=True, timeout=15,
        ).strip()
