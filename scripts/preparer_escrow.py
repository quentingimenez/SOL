"""Prépare hors du dépôt les entrées de Cfx Asset Escrow, sans téléversement.

Les ZIP sont EN CLAIR. Garder les sources et les résultats du portail privés.
Voir docs/protection-addons.md pour le déploiement et les limites.
"""

from __future__ import annotations

import argparse
import json
import re
import sys
import tempfile
from pathlib import Path
from zipfile import ZIP_STORED, ZipFile

RACINE = Path(__file__).resolve().parents[1]
PLAFOND = 950_000_000  # limite du portail de 1 Go, marge pour le traitement
MANIFESTE = b"fx_version 'cerulean'\ngame 'gta5'\nlua54 'yes'\n"
MODELES = {".yft", ".ydd", ".ydr"}
CHEMIN = r"""(?:'[\w@./-]+'|"[\w@./-]+")"""
SCRIPTS = re.compile(
    rf"(?m)^[ \t]*(client|shared|server)_scripts?\s*"
    rf"(\{{\s*(?:{CHEMIN}\s*,\s*)*(?:{CHEMIN})?\s*\}}|{CHEMIN})[ \t]*$"
)
FICHIER = r"""(?:'[\w.*/-]+'|"[\w.*/-]+")"""
FICHIERS = re.compile(
    rf"(?m)^[ \t]*files\s*\{{\s*(?:{FICHIER}\s*,\s*)*(?:{FICHIER})?\s*\}}[ \t]*$"
)
FORMATS_PUBLICS = {
    ".html", ".js", ".css", ".woff2", ".txt", ".meta", ".json", ".png",
    ".jpg", ".svg", ".wav", ".mp3", ".ogg", ".rel", ".awc", ".ytyp",
}
Lot = dict[str, Path | bytes]
MEDIAS = {
    "html/audio/*": re.compile(r"[\w-]+\.(?:ogg|mp3|wav)"),
    "html/img/zones/*": re.compile(r"[\w-]+\.(?:png|svg)"),
}
DONNEES = re.compile(r"html/data/(?:tattoos|coloris)\.json|data/(?:index|(?:\*\*|[\w-]+)/names)\.json")
LICENCES = {"html/fonts/OFL-jetbrains-mono.txt", "html/fonts/OFL-saira-condensed.txt", "html/vendor/LICENSE-three.txt"}


def verifier_medias(base: Path, motif: str) -> None:
    """FiveM transmet aussi les fichiers locaux non suivis par Git."""
    dossier = base / Path(motif).parent
    if dossier.resolve() != dossier:
        raise ValueError(f"Dossier de médias redirigé : {dossier}")
    for chemin in base.glob(motif):
        if chemin.resolve() != chemin or not chemin.is_file():
            raise ValueError(f"Média absent ou redirigé : {chemin}")
        if chemin.name == ".gitkeep" and chemin.stat().st_size == 0:
            continue
        if not MEDIAS[motif].fullmatch(chemin.name):
            raise ValueError(f"Fichier non prévu dans les médias publics : {chemin}")


def verifier_donnees_armes(base: Path, motifs: list[str]) -> None:
    """Contrôler aussi les fichiers du poste que les motifs récursifs sélectionnent."""
    index = json.loads(fichier(base, "data/index.json").read_text(encoding="utf-8"))
    if not isinstance(index, list) or not all(isinstance(n, str) and re.fullmatch(r"WEAPON_\w+", n) for n in index):
        raise ValueError("Index des armes invalide")
    armes = set(index)
    for motif in motifs:
        for chemin in base.glob(motif):
            relatif = chemin.relative_to(base).as_posix()
            if chemin.resolve() != chemin or not chemin.is_file():
                raise ValueError(f"Donnée d'arme absente ou redirigée : {relatif}")
            if relatif == "data/GF_VANILLA_60/weaponcomponents.meta":
                continue
            parties = relatif.split("/")
            composant = re.fullmatch(r"components/(?:[\w-]+/)?weaponcomponents\.meta", "/".join(parties[2:]))
            if len(parties) >= 3 and parties[0] == "data" and parties[1] in armes and (len(parties) == 3 or composant):
                continue
            raise ValueError(f"Fichier d'arme hors catalogue ou mal placé : {relatif}")


def verifier_fichiers(base: Path, texte: str) -> None:
    """Restreint les déclarations de données au sous-ensemble SOL analysé en CI."""
    if re.search(r"\bfiles?\b", FICHIERS.sub("", texte)):
        raise ValueError("Déclaration files non littérale ou ambiguë")
    armes = []
    for bloc in FICHIERS.findall(texte):
        for motif in re.findall(r"""['"]([^'"]+)['"]""", bloc):
            if motif in MEDIAS:
                verifier_medias(base, motif)
                continue
            extension = Path(motif).suffix.lower()
            if (motif.startswith("/") or ".." in motif.split("/") or extension not in FORMATS_PUBLICS
                    or (extension == ".json" and not DONNEES.fullmatch(motif))
                    or (extension == ".txt" and motif not in LICENCES)):
                raise ValueError(f"Chemin de données non prévu : {motif}")
            if base.name == "gf_weapons" and "*" in motif:
                armes.append(motif)
    if armes:
        verifier_donnees_armes(base, armes)


def scripts(texte: str) -> tuple[set[str], set[str]]:
    """Déclarations littérales des manifestes SOL, sans exécuter de Lua."""
    if re.search(r"\b(?:client|shared|server)_scripts?\b", SCRIPTS.sub("", texte)):
        raise ValueError("Déclaration de script non littérale ou ambiguë")
    client, serveur = set(), set()
    for cote, bloc in SCRIPTS.findall(texte):
        cible = serveur if cote == "server" else client
        cible.update(re.findall(r"""['"]([^'"]+)['"]""", bloc))
    return client, serveur


def fichier(base: Path, nom: str) -> Path:
    chemin = base / nom
    if chemin.resolve() != chemin or not chemin.is_file():
        raise ValueError(f"{base.name}/{nom} absent ou redirigé")
    return chemin


def taille(nom: str, contenu: Path | bytes) -> int:
    # ZIP sans compression, sans extra ni commentaire, noms ASCII.
    octets = len(contenu) if isinstance(contenu, bytes) else contenu.stat().st_size
    return octets + 30 + 46 + 2 * len(nom)


def lots_armes(modeles: dict[str, Path], plafond: int) -> dict[str, Lot]:
    lots: dict[str, Lot] = {}
    cle = ""
    restant = 0
    for nom, chemin in modeles.items():
        if taille(cle + "/" + nom, chemin) > restant:
            cle = f"sol_armes_{len(lots) + 1:02d}"
            restant = plafond - 22 - taille(cle + "/fxmanifest.lua", MANIFESTE)
            if taille(cle + "/" + nom, chemin) > restant:
                raise ValueError(f"Modèle trop gros pour un lot : {nom}")
            lots[cle] = {"fxmanifest.lua": MANIFESTE}
        lots[cle][nom] = chemin
        restant -= taille(cle + "/" + nom, chemin)
    return lots


def planifier(sol: Path, plafond: int) -> tuple[dict[str, Lot], list[str]]:
    lots: dict[str, Lot] = {}
    exclus = []
    imports: set[str] = set()
    for base in sorted(sol.glob("gf_*")):
        if base.name == "gf_testbridge":
            continue
        if not re.fullmatch(r"gf_[a-z0-9_]+", base.name):
            raise ValueError(f"Nom de ressource invalide : {base.name}")
        manifeste = fichier(base, "fxmanifest.lua")
        brut = manifeste.read_text(encoding="utf-8")
        texte = re.sub(r"--[^\n]*", "", brut)
        if "--[" in brut or "escrow_ignore" in texte:
            raise ValueError(f"Manifeste Escrow à vérifier : {base.name}")
        if re.search(r"\bserver_only\b", texte):
            if not re.search(r"""(?m)^\s*server_only\s+['"]yes['"]\s*$""", texte):
                raise ValueError(f"Directive server_only ambiguë : {base.name}")
            continue
        if texte.count("lua54") != 1 or not re.search(r"""(?m)^\s*lua54\s+['"]yes['"]\s*$""", texte):
            raise ValueError(f"Directive lua54 à vérifier : {base.name}")
        verifier_fichiers(base, texte)
        client, serveur = scripts(texte)
        lot: Lot = {"fxmanifest.lua": manifeste}
        for nom in sorted(client):
            if nom.startswith("@"):
                imports.add(nom[1:])
                continue
            if (not re.fullmatch(r"[a-zA-Z0-9_]+\.lua", nom) or nom in serveur
                    or nom.startswith("server") or nom in {"config_serveur.lua", "fxmanifest.lua", "menu_state.lua"}):
                raise ValueError(f"Script ambigu : {base.name}/{nom}")
            lot[nom] = fichier(base, nom)

        modeles = {}
        stream = base / "stream"
        if stream.resolve() != stream:
            raise ValueError(f"Dossier stream redirigé : {base.name}")
        for source in sorted(stream.rglob("*")):
            if source.resolve() != source:
                raise ValueError(f"Contenu stream redirigé : {source.name}")
            if source.is_dir() or source.name == ".gitkeep":
                continue
            nom = source.relative_to(base).as_posix()
            if source.suffix.lower() not in MODELES:
                exclus.append(f"{base.name}/{nom}")
                continue
            if not re.fullmatch(r"stream/[\w.+/-]+", nom, re.ASCII):
                raise ValueError(f"Nom de modèle invalide : {nom}")
            modeles[nom] = fichier(base, nom)
        if base.name == "gf_weapons":
            lots.update(lots_armes(modeles, plafond))
        else:
            lot.update(modeles)
        if len(lot) > 1:
            lots[base.name] = lot
    for chemin in sorted(imports):
        ressource, _, nom = chemin.partition("/")
        if not nom.endswith(".lua") or nom == "fxmanifest.lua" or nom not in lots.get(ressource, {}):
            raise ValueError(f"Import client sans entrée protégée : {chemin}")
    if not lots:
        raise ValueError("Aucun fichier compatible dans les ressources SOL")
    return lots, exclus


def preparer(racine: Path, sortie: Path, plafond: int = PLAFOND) -> tuple[int, int]:
    racine, sortie = racine.resolve(), sortie.resolve()
    if sortie.is_relative_to(racine):
        raise ValueError("Choisir un dossier de sortie hors du dépôt")
    if sortie.exists():
        raise FileExistsError(f"Sortie déjà présente : {sortie}")
    lots, exclus = planifier(racine / "server-data" / "resources" / "[sol]", plafond)
    bilan = [
        "SOURCES NON CHIFFRÉES — ne jamais publier ni installer ces ZIP.",
        "Entrées du portail Cfx.re, une ressource par ZIP. Voir docs/protection-addons.md.",
        "Les fichiers serveur, les NUI, les données et les YTD séparés sont exclus.",
        "Les textures intégrées aux modèles restent dans ces ZIP en clair.",
        "",
    ]
    with tempfile.TemporaryDirectory(dir=sortie.parent) as tmp:
        dossier = Path(tmp) / "lots"
        dossier.mkdir(mode=0o700)
        for cle, lot in lots.items():
            archive = dossier / f"{cle}.zip"
            with ZipFile(archive, "x", ZIP_STORED) as z:
                for nom, source in lot.items():
                    if isinstance(source, bytes):
                        z.writestr(f"{cle}/{nom}", source)
                    else:
                        z.write(source, f"{cle}/{nom}")
            poids = archive.stat().st_size
            if poids > plafond:
                raise ValueError(f"Archive trop grande : {archive.name}")
            with ZipFile(archive) as z:
                if z.testzip() is not None:
                    raise ValueError(f"Archive illisible : {archive.name}")
            bilan.append(f"{archive.name} — {len(lot)-1} fichier(s) hors manifeste, {poids} octets")
        bilan.extend(["", "Fichiers stream hors Escrow", *exclus])
        (dossier / "inventaire.txt").write_text("\n".join(bilan) + "\n", encoding="utf-8")
        dossier.rename(sortie)
    return len(lots), len(exclus)


if __name__ == "__main__":
    analyseur = argparse.ArgumentParser(description=__doc__)
    analyseur.add_argument("sortie", type=Path, help="nouveau dossier privé hors dépôt")
    try:
        total, reste = preparer(RACINE, analyseur.parse_args().sortie)
        print(f"{total} ZIP en clair. Fichiers stream non couverts par Escrow – {reste}. Voir inventaire.txt.")
    except (ValueError, OSError) as exc:
        sys.exit(f"Préparation refusée : {exc}")
