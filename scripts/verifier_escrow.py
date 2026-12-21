"""Comparer une livraison SOL privée aux originaux et aux téléchargements Cfx.

Lecture seule, sans réseau. Les deux dossiers contiennent directement les
répertoires de ressources. L'export doit provenir du portail du propriétaire.
Cette comparaison ne vérifie ni la licence ni la signature de Cfx.
"""

from __future__ import annotations

import argparse
import codecs
import hashlib
import re
import sys
from pathlib import Path

if __package__:
    from . import preparer_escrow as escrow
else:
    import preparer_escrow as escrow

LOT_ARMES = re.compile(r"sol_armes_[0-9]{2,}")
MEDIAS_LOCAUX = re.compile(
    r"gf_lobby/html/audio/[\w-]+\.(?:ogg|mp3|wav)|gf_thumbs/thumbs/[\w-]+/[\w-]+\.png"
)
VARIABLES = {"gf_maps/data/maps.json", "gf_vehicles/custom/custom.json"}
MIGRATION = re.compile(r"""\bfichier\s*=\s*['"](migrations/[0-9]{4}_[a-z0-9_]+\.sql)['"]""")
FIXES = escrow.FORMATS_PUBLICS | {".lua", ".sql"}
INTERDITS = {".ytd", ".zip", ".rar", ".7z", ".bak", ".old", ".orig", ".tar", ".gz"}


def migrations(sol: Path) -> set[str]:
    """Seuls les chemins déclarés par le registre du serveur peuvent partir dans une image."""
    registre = sol / "gf_db/migrations.lua"
    if not registre.exists():
        return set()
    brut = registre.read_text(encoding="utf-8")
    texte = re.sub(r"--[^\n]*", "", brut)
    chemins = MIGRATION.findall(texte)
    if "--[" in brut or not chemins or len(chemins) != len(re.findall(r"\bfichier\b", texte)):
        raise ValueError("Registre SQL à vérifier")
    return {"gf_db/" + chemin for chemin in chemins}


def prive(nom: str, sql: set[str]) -> bool:
    """Ne pas réclamer une sauvegarde locale ni l'accepter dans la livraison."""
    cle = nom.lower()
    if cle.startswith("gf_lobby/data/"):
        return nom != "gf_lobby/data/.gitkeep"
    return cle.endswith(".sql") and nom not in sql


def empreinte(chemin: Path) -> bytes:
    if not chemin.stat().st_size:
        raise ValueError(f"Fichier vide : {chemin}")
    with chemin.open("rb") as flux:
        return hashlib.file_digest(flux, "sha256").digest()


def fichiers(racine: Path) -> set[str]:
    chemins = set()
    for chemin in racine.rglob("*"):
        if chemin.is_symlink() or chemin.resolve() != chemin:
            raise ValueError(f"Lien ou redirection : {chemin}")
        if chemin.is_file():
            chemins.add(chemin.relative_to(racine).as_posix())
    return chemins


def origine(chemin: str) -> str:
    # Le nombre de lots varie quand les modèles intègrent leurs textures.
    groupe, _, nom = chemin.partition("/")
    return "gf_weapons/" + nom if LOT_ARMES.fullmatch(groupe) and nom.startswith("stream/") else chemin


def controler_contenu(fichier: Path, source: Path) -> None:
    if empreinte(fichier) == empreinte(source):
        raise ValueError(f"Original en clair : {fichier}")
    if fichier.suffix == ".lua":
        # Deux copies identiques avec du texte Windows restent du code en clair.
        # Ne tester les encodages larges que si la marque d'ordre des octets est présente.
        contenu = fichier.read_bytes()
        encodages = ["utf-8", "cp1252"]
        if contenu.startswith((codecs.BOM_UTF32_LE, codecs.BOM_UTF32_BE)):
            encodages.append("utf-32")
        elif contenu.startswith((codecs.BOM_UTF16_LE, codecs.BOM_UTF16_BE)):
            encodages.append("utf-16")
        for encodage in encodages:
            try:
                texte = contenu.decode(encodage)
            except UnicodeDecodeError:
                continue
            if encodage == "utf-8" or all(c.isprintable() or c.isspace() for c in texte):
                raise ValueError(f"Lua encore lisible : {fichier}")
        return
    with fichier.open("rb") as flux:
        if flux.read(4) == b"RSC7":
            raise ValueError(f"Modèle encore lisible : {fichier}")


def verifier(sol: Path, portail: Path, livraison: Path) -> int:
    """Vérifie les ressources SOL du projet. Les autres packs sont hors périmètre."""
    sol, portail, livraison = sol.resolve(), portail.resolve(), livraison.resolve()
    if sol == portail or sol == livraison or portail == livraison:
        raise ValueError("Trois dossiers distincts sont nécessaires")
    lots, _ = escrow.planifier(sol, escrow.PLAFOND)
    attendus = {origine(f"{lot}/{nom}") for lot, contenu in lots.items()
                for nom in contenu if nom != "fxmanifest.lua"}
    export, livres = fichiers(portail), fichiers(livraison)
    groupes = {p.split("/")[0] for p in export}
    recus = set()
    for lot in sorted(groupes):
        if LOT_ARMES.fullmatch(lot):
            attendu = escrow.MANIFESTE
        elif lot in lots:
            attendu = (sol / lot / "fxmanifest.lua").read_bytes()
        else:
            raise ValueError(f"Ressource inattendue dans l'export : {lot}")
        if (portail / lot / "fxmanifest.lua").read_bytes() != attendu:
            raise ValueError(f"Manifeste différent des sources à examiner : {lot}")
        if f"{lot}/.fxap" not in export:
            raise ValueError(f"Fichier .fxap absent : {lot}")
    for nom in sorted(export):
        if nom not in livres or empreinte(portail / nom) != empreinte(livraison / nom):
            raise ValueError(f"Fichier absent ou différent du portail : {nom}")
        lot, _, relatif = nom.partition("/")
        if relatif in {".fxap", "fxmanifest.lua"}:
            continue
        cle = origine(nom)
        if cle not in attendus or cle in recus or (lot == "gf_weapons" and relatif.startswith("stream/")):
            raise ValueError(f"Fichier imprévu ou en double : {nom}")
        controler_contenu(portail / nom, sol / cle)
        recus.add(cle)
    if attendus != recus:
        raise ValueError(f"Fichier manquant dans l'export : {min(attendus - recus)}")
    # Les données des armes et les interfaces restent en clair. Vérifier aussi
    # ces fichiers pour ne pas y substituer une copie de travail ou un modèle.
    sources = fichiers(sol)
    sql = migrations(sol)
    fixes = {nom for nom in sources
             if nom.startswith("gf_") and not nom.startswith("gf_testbridge/")
             and Path(nom).suffix.lower() in FIXES and not MEDIAS_LOCAUX.fullmatch(nom)
             and nom not in VARIABLES and not prive(nom, sql) and not nom.endswith("/contrat.json")}
    manquants = (fixes | sql) - livres
    if manquants:
        raise ValueError(f"Fichier fixe manquant : {min(manquants)}")
    for nom in sorted(livres - export):
        chemin = Path(nom)
        extension = chemin.suffix.lower()
        if extension in INTERDITS | escrow.MODELES or chemin.name == ".fxap" or prive(nom, sql):
            raise ValueError(f"Fichier non couvert ou copie de secours : {nom}")
        if MEDIAS_LOCAUX.fullmatch(nom):
            continue
        if chemin.parts[0] == "gf_testbridge" or not (sol / nom).is_file():
            raise ValueError(f"Fichier supplémentaire dans la livraison : {nom}")
        if chemin.name == ".gitkeep" and (livraison / nom).stat().st_size == 0:
            continue
        if "stream" in chemin.parts and extension != ".ytyp":
            raise ValueError(f"Fichier stream non prévu : {nom}")
        if extension not in FIXES:
            raise ValueError(f"Format inconnu dans la livraison : {nom}")
        if nom not in VARIABLES and empreinte(livraison / nom) != empreinte(sol / nom):
            raise ValueError(f"Fichier hors export différent des sources : {nom}")
    return len(recus)


if __name__ == "__main__":
    analyseur = argparse.ArgumentParser(description=__doc__)
    analyseur.add_argument("portail", type=Path, help="ressources extraites des ZIP reçus de Cfx.re")
    analyseur.add_argument("livraison", type=Path, help="dossier [sol] de la livraison privée")
    args = analyseur.parse_args()
    try:
        total = verifier(escrow.RACINE / "server-data" / "resources" / "[sol]", args.portail, args.livraison)
    except (ValueError, OSError) as exc:
        sys.exit(f"Contrôle refusé : {exc}")
    print(f"{total} scripts ou modèles conformes à l'export. Licence et rendu à vérifier en jeu.")
