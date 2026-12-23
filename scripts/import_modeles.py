"""Préparation et publication réversible des ajouts d'armes et de véhicules."""

from __future__ import annotations

import os
import re
import shutil
import sys
import tempfile
from pathlib import Path


def libelle_lua(nom: str) -> str:
    """Valeur d'une chaîne Lua délimitée par des apostrophes, sur une ligne."""
    if not nom.strip() or re.search(r"[\x00-\x1f\x7f]", nom):
        raise ValueError(f"Nom affiché invalide : {nom!r}")
    return nom.replace("\\", "\\\\").replace("'", "\\'")


def _identiques(a: Path | bytes, b: Path | bytes) -> bool:
    if isinstance(a, bytes):
        return a == (b if isinstance(b, bytes) else b.read_bytes())
    if isinstance(b, bytes):
        return _identiques(b, a)
    if a.stat().st_size != b.stat().st_size:
        return False
    with a.open("rb") as premier, b.open("rb") as second:
        while bloc := premier.read(1024 * 1024):
            if bloc != second.read(len(bloc)):
                return False
        return not second.read(1)


def par_nom(fichiers: list[Path], notes: list[str]) -> dict[str, Path]:
    """Fichiers réunis dans un même dossier, avant les mesures et le tri HD."""
    resultat: dict[str, Path] = {}
    for fichier in sorted(fichiers):
        nom = fichier.name.lower()
        if nom in resultat:
            if not _identiques(fichier, resultat[nom]):
                raise ValueError(f"Collision dans le pack pour {nom} : contenus différents")
            notes.append(f"{nom} en double dans le pack, contenu identique conservé une fois")
        else:
            resultat[nom] = fichier
    return resultat


def verifier_chemin(chemin: Path) -> None:
    """Les chemins fournis par un pack doivent rester des littéraux du manifeste."""
    for dossier in chemin.parts[:-1]:
        if dossier.casefold().startswith((".import-", ".carspack-")):
            raise ValueError(f"Dossier réservé aux copies de secours : {dossier!r}")
    for partie in chemin.parts:
        if (partie in (".", "..") or partie.endswith((" ", "."))
                or re.search(r"""['"\\:<>\x00-\x1f\x7f|?*]""", partie)):
            raise ValueError(f"Nom de fichier invalide dans le pack : {partie!r}")


class PlanImport:
    """Les fichiers du pack sont immuables. Seuls les catalogues générés se remplacent."""

    def __init__(self, racine: Path, notes: list[str]) -> None:
        self.racine = racine
        self.notes = notes
        self._prevus: dict[str, Path | bytes] = {}
        self._nouveaux: dict[Path, Path | bytes] = {}
        self._references: dict[Path, bytes | None] = {}
        self._dossiers: dict[Path, dict[str, list[Path]]] = {}

    def lire_texte(self, cible: Path, *, defaut: str | None = None) -> str:
        """Conserver les octets qui servent au calcul, y compris l'absence de l'index."""
        if cible not in self._references:
            if cible.is_symlink():
                raise ValueError(f"Lien de destination refusé : {cible}")
            try:
                self._references[cible] = cible.read_bytes()
            except FileNotFoundError:
                if defaut is None:
                    raise
                self._references[cible] = None
        reference = self._references[cible]
        if reference is None:
            if defaut is None:
                raise FileNotFoundError(cible)
            return defaut
        return reference.decode("utf-8").replace("\r\n", "\n").replace("\r", "\n")

    def _verifier_reference(self, cible: Path) -> None:
        if cible.is_symlink():
            raise ValueError(f"Lien de destination refusé : {cible}")
        try:
            actuel = cible.read_bytes()
        except FileNotFoundError:
            actuel = None
        if actuel != self._references[cible]:
            raise ValueError(f"Fichier modifié pendant l'import : {cible}")

    def ajouter(self, cible: Path, source: Path | str, *, remplacer: bool = False) -> None:
        relatif = cible.relative_to(self.racine)
        verifier_chemin(relatif)
        if remplacer:
            if cible not in self._references:
                raise ValueError(f"Version initiale inconnue : {cible}")
            self._verifier_reference(cible)
        if cible.resolve() != self.racine.resolve() / relatif or cible.is_symlink():
            raise ValueError(f"Lien de destination refusé : {cible}")
        for parent in relatif.parents:
            dossier = self.racine / parent
            if dossier.exists() and not dossier.is_dir():
                raise ValueError(f"Dossier de destination invalide : {dossier}")

        donnees = source.encode("utf-8") if isinstance(source, str) else source
        cle = relatif.as_posix().casefold()
        if cle in self._prevus:
            if not _identiques(donnees, self._prevus[cle]):
                raise ValueError(f"Collision dans le pack pour {relatif} : contenus différents")
            self.notes.append(f"{relatif} en double dans le pack, contenu identique")
            return
        self._prevus[cle] = donnees
        # FiveM et Windows réunissent des noms que Linux distingue. Indexer
        # une seule fois les grands répertoires de modèles.
        if cible.parent.is_dir():
            if cible.parent not in self._dossiers:
                index: dict[str, list[Path]] = {}
                for entree in cible.parent.iterdir():
                    index.setdefault(entree.name.casefold(), []).append(entree)
                self._dossiers[cible.parent] = index
            variantes = self._dossiers[cible.parent].get(cible.name.casefold(), [])
            if len(variantes) > 1:
                raise ValueError(f"Collision de casse pour {relatif} : plusieurs fichiers existants")
            if variantes and variantes[0] != cible:
                variante = variantes[0]
                if (cible.parent.name != "stream" or variante.is_symlink() or not variante.is_file()
                        or not _identiques(donnees, variante)):
                    raise ValueError(f"Collision de casse pour {relatif} : {variante.name} existe déjà")
                self.notes.append(f"{variante.name} déjà installé, contenu identique conservé")
                return
        if cible.exists():
            if not cible.is_file():
                raise ValueError(f"Destination invalide : {cible}")
            if _identiques(donnees, cible):
                if not remplacer:
                    self.notes.append(f"{relatif} déjà installé, contenu identique conservé")
                return
            if not remplacer:
                raise ValueError(f"Collision pour {relatif} : fichier déjà présent avec un contenu différent")
        self._nouveaux[cible] = donnees

    def publier(self, *, essai: bool = False) -> None:
        """Tout préparer à part. En cas d'échec, défaire les publications dans l'ordre inverse."""
        for cible in self._references:
            self._verifier_reference(cible)
        if essai or not self._nouveaux:
            return
        travail = Path(tempfile.mkdtemp(dir=self.racine, prefix=".import-"))
        publier = travail / "nouveau"
        secours = travail / "secours"
        publies: list[Path] = []
        crees: list[Path] = []
        incidents: list[str] = []
        termine = False
        try:
            for cible, source in self._nouveaux.items():
                relatif = cible.relative_to(self.racine)
                copie = publier / relatif
                copie.parent.mkdir(parents=True, exist_ok=True)
                if isinstance(source, bytes):
                    copie.write_bytes(source)
                else:
                    shutil.copyfile(source, copie)
                if not _identiques(source, copie):
                    raise OSError(f"Copie incomplète ou altérée : {relatif}")
                if (ancienne := self._references.get(cible)) is not None:
                    sauvegarde = secours / relatif
                    sauvegarde.parent.mkdir(parents=True, exist_ok=True)
                    sauvegarde.write_bytes(ancienne)
                    shutil.copystat(cible, sauvegarde)
                    shutil.copymode(cible, copie)

            for cible in self._references:
                self._verifier_reference(cible)
            for cible in self._nouveaux:
                relatif = cible.relative_to(self.racine)
                for parent in reversed(relatif.parents):
                    dossier = self.racine / parent
                    if not dossier.exists():
                        dossier.mkdir()
                        crees.append(dossier)
                copie = publier / relatif
                if self._references.get(cible) is not None:
                    self._verifier_reference(cible)
                    try:
                        copie.replace(cible)
                    finally:
                        # Une interruption peut arriver juste après le renommage.
                        if not copie.exists():
                            publies.append(cible)
                else:
                    # Même volume. La création exclusive protège aussi un fichier
                    # apparu entre le contrôle et la publication.
                    try:
                        os.link(copie, cible)
                    finally:
                        if cible.is_file() and copie.samefile(cible):
                            publies.append(cible)
        except BaseException as erreur:
            for cible in reversed(publies):
                try:
                    if cible.is_symlink() or (cible.exists() and not _identiques(self._nouveaux[cible], cible)):
                        raise OSError(f"Fichier modifié après publication, conservé : {cible}")
                    if self._references.get(cible) is not None:
                        (secours / cible.relative_to(self.racine)).replace(cible)
                    else:
                        cible.unlink(missing_ok=True)
                except OSError as incident:
                    incidents.append(str(incident))
            for dossier in reversed(crees):
                try:
                    dossier.rmdir()
                except OSError as incident:
                    incidents.append(str(incident))
            if incidents:
                raise OSError(f"{erreur}. Restauration incomplète. " + ", ".join(incidents)) from erreur
            termine = True
            raise
        else:
            termine = True
        finally:
            if termine:
                try:
                    shutil.rmtree(travail)
                except OSError as incident:
                    print(f"Nettoyage impossible de {travail} : {incident}", file=sys.stderr)
            else:
                print(f"Copies de secours conservées dans {travail}", file=sys.stderr)
