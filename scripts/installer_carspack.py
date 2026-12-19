#!/usr/bin/env python3
"""Installe les voitures d'un gros pack dans la ressource `carspack`, hors Git.

Usage :
    py scripts/installer_carspack.py <pack.zip | dossier> [--selection FICHIER] [--cible DOSSIER] [--essai]

Un pack de plusieurs Go ne peut pas entrer dans le dépôt (ADR 0009) : ses
voitures vivent dans server-data/resources/carspack/, ignoré par Git
et par Docker, et monté en production. Le script :
  1. lit le pack (archive .zip ou dossier extrait), sans rien exécuter ;
  2. garde les voitures de la sélection (scripts/carspack_selection.txt par
     défaut : un modèle par mot, « # » pour un commentaire) ;
  3. copie leurs modèles dans stream/<marque>/<dossier>/, leurs réglages dans
     data/<dossier>/, et seulement les sons qu'elles utilisent (audioNameHash) ;
  4. écrit un fxmanifest.lua explicite (une ligne par fichier de réglages) et
     vehicules.json : liste lue par gf_vehicles (nom, marque, caisse, rareté,
     version = taille du .yft).

Le dossier cible n'est remplacé que s'il a été écrit par ce script (fichier
témoin) : jamais un dossier qui contiendrait autre chose. Guide :
docs/ajouter-un-modele.md, section « Gros pack de voitures ».
"""

from __future__ import annotations

import argparse
import json
import re
import shutil
import sys
import tempfile
import zipfile
from dataclasses import dataclass, field
from pathlib import Path, PurePosixPath

RACINE = Path(__file__).resolve().parent.parent
CIBLE = RACINE / "server-data" / "resources" / "carspack"
SELECTION = Path(__file__).resolve().parent / "carspack_selection.txt"
TEMOIN = ".genere-par-installer_carspack"

MODELES = {".yft", ".ytd", ".ydr", ".ydd", ".ybn", ".ycd"}
# Réglages gardés et leur type de data_file ; les autres .meta (dlctext,
# shop_vehicle, contentunlocks…) ne servent qu'au jeu solo.
REGLAGES = {
    "vehicles.meta": "VEHICLE_METADATA_FILE",
    "handling.meta": "HANDLING_FILE",
    "carcols.meta": "CARCOLS_FILE",
    "carvariations.meta": "VEHICLE_VARIATION_FILE",
}
LAYOUTS = re.compile(r"^vehiclelayouts[\w-]*\.meta$")
AUDIO = re.compile(r"^(?P<nom>.+)_(?P<type>game|sounds|amp)\.dat(?:151|54|10)\.(?:rel|nametable)$")
AUDIO_DATA = {"amp": "AUDIO_SYNTHDATA", "game": "AUDIO_GAMEDATA", "sounds": "AUDIO_SOUNDDATA"}
MODELE_VALIDE = re.compile(r"^[a-z0-9_]+$")
# Ordre de chargement des réglages : le jeu ignore une variante (carvariations,
# lien voiture -> kit de pièces) déclarée avant la fiche de sa voiture
# (vehicles.meta). Sans cet ordre, la voiture n'a aucun kit (65535) et donc
# aucune pièce. Même ordre que les manifestes de packs habituels.
ORDRE_REGLAGES = ["VEHICLE_LAYOUTS_FILE", "HANDLING_FILE", "VEHICLE_METADATA_FILE", "CARCOLS_FILE",
                  "VEHICLE_VARIATION_FILE"]
TAILLE_LOURDE = 16 * 1024 * 1024

# Rareté dans la caisse Voitures, selon la marque (défaut : rare).
RARETE_MARQUE = {
    "legendaire": {"bugatti", "koenigsegg", "pagani", "rolls royce"},
    "epique": {"ferrari", "lamborghini", "mclaren", "bentley", "aston martin"},
    "commun": {"toyota", "nissan", "honda", "mazda", "vw", "mini", "mitsubishi", "renault",
               "autres", "ford", "jeep", "camaro", "chevrolet", "tesla"},
}
MARQUES = {"others": "Autres", "camarao": "Camaro"}


class ErreurPack(Exception):
    """Pack illisible ou dangereux : rien n'est écrit."""


# ---------------------------------------------------------------- Lecture
class Pack:
    """Fichiers d'un pack (zip ou dossier), chemins relatifs à sa racine."""

    def __init__(self, source: Path) -> None:
        self.source = source
        self.zip: zipfile.ZipFile | None = None
        if source.is_dir():
            noms = [p.relative_to(source).as_posix() for p in source.rglob("*") if p.is_file()]
            self.origine = {n: n for n in noms}
        elif zipfile.is_zipfile(source):
            self.zip = zipfile.ZipFile(source)
            noms = [i.filename for i in self.zip.infolist() if not i.is_dir()]
            self.origine = {n: n for n in noms}
        else:
            raise ErreurPack(f"ni dossier ni archive .zip : {source}")
        for nom in noms:
            verifier_chemin(nom)
        # Racine commune (« carspack1/… ») retirée : chemins vus depuis le manifeste.
        prefixe = commun(noms)
        self.fichiers = {n[len(prefixe):]: n for n in noms}

    def lire(self, relatif: str) -> bytes:
        nom = self.fichiers[relatif]
        if self.zip:
            return self.zip.read(nom)
        return (self.source / nom).read_bytes()

    def taille(self, relatif: str) -> int:
        nom = self.fichiers[relatif]
        if self.zip:
            return self.zip.getinfo(nom).file_size
        return (self.source / nom).stat().st_size

    def copier(self, relatif: str, destination: Path) -> None:
        destination.parent.mkdir(parents=True, exist_ok=True)
        nom = self.fichiers[relatif]
        if self.zip:
            with self.zip.open(nom) as src, destination.open("wb") as dst:
                shutil.copyfileobj(src, dst, 1024 * 1024)
        else:
            shutil.copyfile(self.source / nom, destination)


def verifier_chemin(nom: str) -> None:
    chemin = PurePosixPath(nom.replace("\\", "/"))
    if chemin.is_absolute() or ".." in chemin.parts or re.match(r"^[A-Za-z]:", nom):
        raise ErreurPack(f"chemin hors du pack refusé : {nom}")


def commun(noms: list[str]) -> str:
    premiers = {n.split("/", 1)[0] for n in noms}
    if len(premiers) == 1 and all("/" in n for n in noms):
        return next(iter(premiers)) + "/"
    return ""


# ---------------------------------------------------------------- Analyse
@dataclass
class Voiture:
    modele: str
    label: str
    marque: str
    dossier: str           # chemin du dossier de la voiture dans le pack
    sons: set[str] = field(default_factory=set)


def balise(texte: str, nom: str) -> list[str]:
    return [v.strip() for v in re.findall(rf"<{nom}>\s*([^<]*?)\s*</{nom}>", texte, re.I)]


def voitures_du_pack(pack: Pack) -> dict[str, Voiture]:
    voitures: dict[str, Voiture] = {}
    for relatif in sorted(pack.fichiers):
        if PurePosixPath(relatif).name.lower() != "vehicles.meta":
            continue
        dossier = str(PurePosixPath(relatif).parent)
        parties = PurePosixPath(dossier).parts
        crochets = [p[1:-1] for p in parties if p.startswith("[") and p.endswith("]")]
        marque_brute = crochets[-1] if crochets else "Autres"
        marque = MARQUES.get(marque_brute.lower(), marque_brute)
        texte = pack.lire(relatif).decode("utf-8", "replace")
        sons = {s.lower() for s in balise(texte, "audioNameHash") if s}
        noms_jeu = balise(texte, "gameName")
        for i, modele in enumerate(balise(texte, "modelName")):
            modele = modele.lower()
            if not MODELE_VALIDE.match(modele) or modele in voitures:
                continue
            nom_jeu = noms_jeu[i] if i < len(noms_jeu) else ""
            voitures[modele] = Voiture(modele, libelle(marque, nom_jeu, modele), marque, dossier, sons)
    return voitures


def libelle(marque: str, nom_jeu: str, modele: str) -> str:
    nom = nom_jeu if nom_jeu and nom_jeu.lower() != "null" else modele
    nom = nom.replace("_", " ").strip()
    if nom.lower().startswith(marque.lower()):
        return nom
    return f"{marque} {nom}" if marque != "Autres" else nom


def rarete(marque: str) -> str:
    for niveau, marques in RARETE_MARQUE.items():
        if marque.lower() in marques:
            return niveau
    return "rare"


def lire_selection(fichier: Path) -> list[str]:
    texte = fichier.read_text(encoding="utf-8")
    mots = []
    for ligne in texte.splitlines():
        ligne = ligne.split("#", 1)[0]
        mots += [m.lower() for m in re.split(r"[\s,;]+", ligne) if m]
    return list(dict.fromkeys(mots))


# ---------------------------------------------------------------- Pièces
BALISE_ITEM = re.compile(r"<Item\b[^>]*?(/?)>|</Item>")


def blocs_items(zone: str) -> list[tuple[int, int]]:
    """Positions (début, fin) des <Item> de premier niveau d'une zone XML."""
    blocs, profondeur, debut = [], 0, 0
    for m in BALISE_ITEM.finditer(zone):
        if m.group(0).startswith("</"):
            profondeur -= 1
            if profondeur == 0:
                blocs.append((debut, m.end()))
        elif m.group(1) == "/":
            if profondeur == 0:
                blocs.append((m.start(), m.end()))
        else:
            if profondeur == 0:
                debut = m.start()
            profondeur += 1
    return blocs


def retirer_pieces_absentes(texte: str, presents: set[str]) -> tuple[str, int]:
    """Retire des kits (<visibleMods>) les pièces dont le modèle manque au pack.

    Le jeu « pose » une telle pièce sans rien afficher : le menu de custom la
    proposerait pour rien. Une pièce sans modèle (bascule d'os) est gardée.
    """
    retirees = 0

    def filtrer(m: re.Match) -> str:
        nonlocal retirees
        zone = m.group(2)
        morceaux, fin = [], 0
        for debut, stop in blocs_items(zone):
            bloc = zone[debut:stop]
            nom = re.search(r"<modelName>\s*([^<]*?)\s*</modelName>", bloc)
            if nom and nom.group(1) and nom.group(1).lower() not in presents:
                morceaux.append(zone[fin:debut].rstrip(" \t"))
                fin = stop
                retirees += 1
        morceaux.append(zone[fin:])
        return m.group(1) + "".join(morceaux) + m.group(3)

    nouveau = re.sub(r"(<visibleMods>)(.*?)(</visibleMods>)", filtrer, texte, flags=re.S)
    return nouveau, retirees


# ---------------------------------------------------------------- Plan
@dataclass
class Plan:
    voitures: list[Voiture]
    copies: dict[str, str]          # relatif dans le pack -> relatif dans la cible
    reglages: list[tuple[str, str]]  # (type data_file, chemin cible)
    audio: list[tuple[str, str]]     # (type data_file, chemin cible)
    fichiers_audio: list[str]
    lourds: list[tuple[str, int]]
    collisions: list[str]
    sans_modele: list[str] = field(default_factory=list)
    pieces_retirees: int = 0


def dossier_cible(nom: str) -> str:
    return re.sub(r"[^a-z0-9_-]+", "-", nom.lower()).strip("-") or "x"


def planifier(pack: Pack, voitures: list[Voiture]) -> Plan:
    copies: dict[str, str] = {}
    reglages: list[tuple[str, str]] = []
    lourds: list[tuple[str, int]] = []
    vus: dict[str, str] = {}
    collisions: list[str] = []
    dossiers = {}
    for v in voitures:
        dossiers.setdefault(v.dossier, v)
    for dossier, v in dossiers.items():
        nom_dossier = dossier_cible(PurePosixPath(dossier).name)
        prefixe = dossier + "/"
        for relatif in sorted(f for f in pack.fichiers if f.startswith(prefixe)):
            chemin = PurePosixPath(relatif)
            nom = chemin.name.lower()
            if chemin.suffix.lower() in MODELES:
                # Un modèle vide peut masquer la pièce d'origine sans la remplacer.
                taille = pack.taille(relatif)
                if taille == 0:
                    continue
                cible = f"stream/{dossier_cible(v.marque)}/{nom_dossier}/{nom}"
                if nom in vus and vus[nom] != cible:
                    collisions.append(f"{nom} ({vus[nom]} et {cible})")
                    continue
                vus[nom] = cible
                copies[relatif] = cible
                if taille > TAILLE_LOURDE:
                    lourds.append((cible, taille))
            elif nom in REGLAGES or LAYOUTS.match(nom):
                cible = f"data/{nom_dossier}/{nom}"
                copies[relatif] = cible
                reglages.append((REGLAGES.get(nom, "VEHICLE_LAYOUTS_FILE"), cible))

    sons = set().union(*(v.sons for v in voitures)) if voitures else set()
    audio: list[tuple[str, str]] = []
    fichiers_audio: list[str] = []
    types: dict[str, set[str]] = {}
    for relatif in sorted(pack.fichiers):
        chemin = PurePosixPath(relatif)
        if chemin.parts[0].lower() == "audioconfig" and len(chemin.parts) == 2:
            m = AUDIO.match(chemin.name)
            if m and m.group("nom").lower() in sons:
                copies[relatif] = f"audioconfig/{chemin.name}"
                fichiers_audio.append(f"audioconfig/{chemin.name}")
                types.setdefault(m.group("nom"), set()).add(m.group("type"))
        elif chemin.parts[0].lower() == "sfx" and len(chemin.parts) == 3 and chemin.suffix.lower() == ".awc":
            paquet = chemin.parts[1]
            if paquet.lower().startswith("dlc_") and paquet[4:].lower() in sons:
                copies[relatif] = f"sfx/{paquet}/{chemin.name}"
                fichiers_audio.append(f"sfx/{paquet}/{chemin.name}")
                types.setdefault(paquet[4:], set()).add("wave")
    for nom in sorted(types):
        for t in ("amp", "game", "sounds"):
            if t in types[nom]:
                audio.append((AUDIO_DATA[t], f"audioconfig/{nom}_{t}.dat"))
        if "wave" in types[nom]:
            audio.append(("AUDIO_WAVEPACK", f"sfx/dlc_{nom}"))
    # Variante déclarée par un vehicles.meta sans son modèle 3D dans le pack : le
    # jeu ne peut pas la charger (photo du studio en échec, en boucle). Ignorée.
    modeles_3d = {PurePosixPath(c).name for c in copies.values() if c.startswith("stream/")}
    sans_modele = [v.modele for v in voitures if f"{v.modele}.yft" not in modeles_3d]
    gardees = [v for v in voitures if v.modele not in sans_modele]
    plan = Plan(gardees, copies, reglages, audio, fichiers_audio, lourds, collisions, sans_modele)
    presents = modeles_installes(plan)
    for relatif, cible in copies.items():
        if cible.endswith("/carcols.meta"):
            plan.pieces_retirees += retirer_pieces_absentes(lire_texte(pack, relatif), presents)[1]
    return plan


def lire_texte(pack: Pack, relatif: str) -> str:
    return pack.lire(relatif).decode("utf-8", "replace")


def modeles_installes(plan: Plan) -> set[str]:
    return {PurePosixPath(f).stem for f in plan.copies.values() if f.endswith(".yft")}


# ---------------------------------------------------------------- Écriture
def manifeste(plan: Plan) -> str:
    lignes = [
        "-- Généré par scripts/installer_carspack.py : ne pas modifier à la main.",
        "-- Voitures d'un pack hors Git (ADR 0009), lues par gf_vehicles (vehicules.json).",
        "fx_version 'cerulean'",
        "game 'gta5'",
        "",
        "name 'carspack'",
        f"description 'SOL PVP : {len(plan.voitures)} voitures (pack hors Git)'",
        "",
        "files {",
        "    'vehicules.json',",
    ]
    lignes += [f"    '{c}'," for _, c in plan.reglages]
    lignes += [f"    '{c}'," for c in plan.fichiers_audio]
    lignes.append("}")
    lignes.append("")
    par_type = sorted(plan.reglages, key=lambda r: ORDRE_REGLAGES.index(r[0]))
    lignes += [f"data_file '{t}' '{c}'" for t, c in par_type]
    lignes += [f"data_file '{t}' '{c}'" for t, c in plan.audio]
    return "\n".join(lignes) + "\n"


def liste_json(pack: Pack, plan: Plan) -> str:
    sortie = []
    tailles = {PurePosixPath(c).name: pack.taille(r) for r, c in plan.copies.items()}
    for v in plan.voitures:
        sortie.append({
            "model": v.modele,
            "label": v.label,
            "marque": v.marque,
            "caisse": True,
            "rarete": rarete(v.marque),
            "version": str(tailles.get(f"{v.modele}.yft", 0)),
        })
    return json.dumps(sortie, ensure_ascii=False, indent=1) + "\n"


def ecrire(pack: Pack, plan: Plan, cible: Path) -> None:
    if cible.exists() and any(cible.iterdir()) and not (cible / TEMOIN).is_file():
        raise ErreurPack(f"{cible} existe et n'a pas été écrit par ce script : rien n'est remplacé")
    cible.parent.mkdir(parents=True, exist_ok=True)
    travail = Path(tempfile.mkdtemp(prefix=".carspack-", dir=cible.parent))
    try:
        presents = modeles_installes(plan)
        for relatif, destination in plan.copies.items():
            if destination.endswith("/carcols.meta"):
                texte, _ = retirer_pieces_absentes(lire_texte(pack, relatif), presents)
                (travail / destination).parent.mkdir(parents=True, exist_ok=True)
                (travail / destination).write_text(texte, encoding="utf-8", newline="")
            else:
                pack.copier(relatif, travail / destination)
        (travail / "fxmanifest.lua").write_text(manifeste(plan), encoding="utf-8", newline="\n")
        (travail / "vehicules.json").write_text(liste_json(pack, plan), encoding="utf-8", newline="\n")
        (travail / TEMOIN).write_text("Dossier généré : il est remplacé à chaque installation.\n", encoding="utf-8")
        if cible.exists():
            shutil.rmtree(cible)
        travail.rename(cible)
    except BaseException:
        shutil.rmtree(travail, ignore_errors=True)
        raise


# ---------------------------------------------------------------- Main
def main(argv: list[str] | None = None) -> int:
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8")
        sys.stderr.reconfigure(encoding="utf-8")
    parser = argparse.ArgumentParser(description="Installe les voitures d'un gros pack dans la ressource carspack (hors Git).")
    parser.add_argument("source", type=Path, help="archive .zip du pack, ou dossier extrait")
    parser.add_argument("--selection", type=Path, default=SELECTION, help="liste des modèles à garder")
    parser.add_argument("--cible", type=Path, default=CIBLE, help="dossier de la ressource carspack")
    parser.add_argument("--essai", action="store_true", help="affiche ce qui serait fait sans rien écrire")
    args = parser.parse_args(argv)

    try:
        pack = Pack(args.source.resolve())
        connues = voitures_du_pack(pack)
        voulues = lire_selection(args.selection)
        inconnues = [m for m in voulues if m not in connues]
        if inconnues:
            raise ErreurPack("modèles absents du pack : " + ", ".join(inconnues))
        plan = planifier(pack, [connues[m] for m in voulues])
    except (ErreurPack, OSError, zipfile.BadZipFile) as erreur:
        print(f"Erreur : {erreur}", file=sys.stderr)
        return 1

    poids = sum(pack.taille(r) for r in plan.copies)
    print(f"{len(plan.voitures)} voitures, {len(plan.copies)} fichiers, {poids / 1024 ** 3:.2f} Go")
    print(f"{sum(1 for t, _ in plan.audio if t == 'AUDIO_WAVEPACK')} sons de moteur")
    if plan.lourds:
        print(f"! {len(plan.lourds)} fichiers de plus de 16 Mo (FXServer les signale « oversized »)")
    if plan.pieces_retirees:
        print(f"! {plan.pieces_retirees} pièces de kit sans modèle dans le pack, retirées des menus de custom")
    if plan.sans_modele:
        print(f"! {len(plan.sans_modele)} voitures sans modèle 3D dans le pack, ignorées : " + ", ".join(plan.sans_modele))
    for collision in plan.collisions:
        print(f"! fichier en double, seule la première copie est gardée : {collision}")
    if args.essai:
        print("Essai : rien n'est écrit.")
        return 0
    try:
        ecrire(pack, plan, args.cible.resolve())
    except (ErreurPack, OSError) as erreur:
        print(f"Erreur : {erreur}", file=sys.stderr)
        return 1
    print(f"Ressource écrite : {args.cible}")
    print("Ensuite : recréer le serveur (docker compose ... up -d --force-recreate fxserver).")
    return 0


if __name__ == "__main__":
    sys.exit(main())
