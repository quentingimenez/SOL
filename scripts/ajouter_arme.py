#!/usr/bin/env python3
"""Ajoute une arme (pack FiveM « add-on weapon ») à la ressource gf_weapons.

Usage :
    py scripts/ajouter_arme.py <dossier_du_pack> [--nom "Nom affiché"] [--id identifiant] [--essai]

Ce que fait le script :
  1. trouve l'arme dans weapons.meta (<Name>WEAPON_…</Name>) ;
  2. copie les modèles (.ydr/.ytd/.yft) dans gf_weapons/stream/ ; un .ytd de
     plus de 4 Mo est refusé (textures lourdes) : le réduire à 1024 px, ou
     relancer avec --accepter-textures-lourdes ; la haute qualité (_hi.ydr,
     +hi.ytd) identique au modèle normal n'est pas copiée, et les fichiers déjà
     présents sous un autre nom sont signalés (scripts/doublons_modeles.py) ;
  3. copie les réglages (.meta, accessoires compris) dans gf_weapons/data/<ARME>/ ;
  4. reprend les noms affichés du pack (AddTextEntry des .lua, lus comme du texte,
     jamais exécutés) dans data/<ARME>/names.json ;
  5. déclare les fichiers dans fxmanifest.lua et l'arme dans data/index.json ;
  6. ajoute l'arme au catalogue Config.Weapons de gf_core (catégorie et munitions
     déduites du groupe GTA de l'arme).
  7. copie l'image PNG portant le nom de l'arme si le pack en fournit une.

Un fichier trop lourd en mémoire est refusé avant toute écriture (seuils et
exceptions : scripts/poids_modeles.json).

L'arme n'est donnée à personne : un admin se la donne avec /armes, puis l'équipe
dans le Casier (menu Échap). Sans image fournie, sa photo se prend à la prochaine
arrivée d'un admin au lobby. Guide : docs/ajouter-un-modele.md.

Les dossiers « Replace » (remplacement d'armes du jeu) sont ignorés.
"""

from __future__ import annotations

import argparse
import fnmatch
import hashlib
import json
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import doublons_modeles  # noqa: E402
import poids_modeles  # noqa: E402
from import_modeles import PlanImport, libelle_lua, par_nom  # noqa: E402

RACINE = Path(__file__).resolve().parent.parent
SOL = RACINE / "server-data" / "resources" / "[sol]"
RESSOURCE = SOL / "gf_weapons"
MANIFESTE = RESSOURCE / "fxmanifest.lua"
INDEX = RESSOURCE / "data" / "index.json"
CONFIG_CORE = SOL / "gf_core" / "config.lua"
DOSSIER_STREAM = "[sol]/gf_weapons/stream"
PHOTOS = SOL / "gf_thumbs" / "thumbs" / "weapons"
NL = "\n"

MODELES = {".ydr", ".ytd", ".yft"}
# Au-delà, la texture est refusée à l'import : 1024 px suffit pour une arme.
TEXTURES_MAX = 4 * 1024 * 1024
METAS = {"weapons.meta", "weaponcomponents.meta", "weaponarchetypes.meta",
         "weaponanimations.meta", "pedpersonality.meta"}
MOTS_RESERVES_LUA = {
    "and", "break", "do", "else", "elseif", "end", "false", "for", "function",
    "goto", "if", "in", "local", "nil", "not", "or", "repeat", "return", "then",
    "true", "until", "while",
}

# Groupe GTA -> (catégorie du catalogue, munitions de départ)
GROUPES = {
    "GROUP_RIFLE": ("Fusil d'assaut", 300),
    "GROUP_MG": ("Mitrailleuse", 400),
    "GROUP_SMG": ("Mitraillette", 360),
    "GROUP_SHOTGUN": ("Fusil à pompe", 60),
    "GROUP_SNIPER": ("Précision", 60),
    "GROUP_PISTOL": ("Pistolet", 96),
}


def noms_du_pack(fichiers: list[Path]) -> dict[str, str]:
    """Paires littérales AddTextEntry("CLE", "Texte") des .lua du pack (lus comme du texte)."""
    noms: dict[str, str] = {}
    motif = re.compile(r"""AddTextEntry\(\s*["']([^"']{1,64})["']\s*,\s*["']([^"']{0,120})["']\s*\)""")
    for f in fichiers:
        if f.suffix.lower() == ".lua":
            for cle, texte in motif.findall(f.read_text(encoding="utf-8", errors="replace")):
                if re.fullmatch(r"[A-Za-z0-9_]+", cle) and not re.search(r"https?://|discord", texte, re.I):
                    noms[cle] = texte
    return noms


def joli(texte: str) -> str:
    """« GHOST FAIR HONEY BADGER » -> « Ghost Fair Honey Badger » (si tout en majuscules)."""
    return texte.title() if texte.isupper() else texte


def textures_lourdes(stream: list[Path], seuil: int = TEXTURES_MAX) -> list[Path]:
    """Fichiers .ytd dépassant le seuil (strictement), dans l'ordre reçu."""
    return [f for f in stream if f.suffix.lower() == ".ytd" and f.stat().st_size > seuil]


def main() -> int:
    try:
        return _ajouter()
    except (OSError, ValueError) as erreur:
        print(f"Erreur : {erreur}", file=sys.stderr)
        return 1


def _ajouter() -> int:
    for flux in (sys.stdout, sys.stderr):
        if hasattr(flux, "reconfigure"):
            flux.reconfigure(encoding="utf-8")
    parser = argparse.ArgumentParser(description="Ajoute une arme à gf_weapons (voir docs/ajouter-un-modele.md).")
    parser.add_argument("source", type=Path, help="dossier du pack (contenant weapons.meta et stream/)")
    parser.add_argument("--nom", help="nom affiché (défaut : nom du pack)")
    parser.add_argument("--id", help="identifiant du catalogue (défaut : nom de l'arme sans WEAPON_, en minuscules)")
    parser.add_argument("--essai", action="store_true", help="affiche ce qui serait fait sans rien écrire")
    parser.add_argument("--accepter-textures-lourdes", action="store_true",
                        help="accepte un .ytd de plus de 4 Mo (à réduire avant l'import)")
    args = parser.parse_args()

    source: Path = args.source.resolve()
    if not source.is_dir():
        print(f"Dossier introuvable : {source}", file=sys.stderr)
        return 1
    fichiers = sorted(f for f in source.rglob("*") if f.is_file()
                      and not any(p.lower() == "replace" for p in f.relative_to(source).parts))
    if any(f.is_symlink() for f in fichiers):
        raise ValueError("Lien symbolique refusé dans le pack")
    weapons_meta = [f for f in fichiers if f.name.lower() == "weapons.meta"]
    if not weapons_meta:
        print("Pas de weapons.meta dans le pack : ce n'est pas une arme ajoutée (add-on).", file=sys.stderr)
        return 1
    if len({f.parent for f in weapons_meta}) != 1:
        print("Plusieurs weapons.meta : donne le dossier d'une seule arme.", file=sys.stderr)
        return 1
    texte_armes = weapons_meta[0].read_text(encoding="utf-8", errors="replace")
    armes = [n for n in re.findall(r"<Name>\s*(WEAPON_[A-Z0-9_]+)\s*</Name>", texte_armes, re.I)]
    if not armes:
        print("weapons.meta ne déclare aucune arme WEAPON_….", file=sys.stderr)
        return 1
    arme = armes[0].upper()
    if len(arme) > 64:
        raise ValueError(f"Nom d'arme trop long pour les photos (64 caractères avec WEAPON_) : {arme}")
    modele = (re.findall(r"<Model>\s*([^<\s]+)\s*</Model>", texte_armes) or [""])[0].lower()
    groupe = (re.findall(r"<Group>\s*([^<\s]+)\s*</Group>", texte_armes) or [""])[0].upper()
    categorie, munitions = GROUPES.get(groupe, ("Spéciale", 120))
    ident = args.id if args.id is not None else arme[len("WEAPON_"):].lower()
    if len(ident) > 48:
        raise ValueError(f"Identifiant trop long pour l'inventaire : {ident!r}. "
                         "Choisis --id suivi d'une clé de 48 caractères au maximum.")
    if not re.fullmatch(r"[a-z_][a-z0-9_]*", ident) or ident in MOTS_RESERVES_LUA:
        raise ValueError(f"Identifiant Lua invalide ou réservé : {ident!r}. "
                         "Choisis --id suivi d'une clé comme arme_12 (lettres minuscules, chiffres, "
                         "tiret bas, sans chiffre initial).")

    notes: list[str] = []
    stream = list(par_nom([f for f in fichiers if f.suffix.lower() in MODELES], notes).values())
    if modele and not any(f.stem.lower() == modele for f in stream):
        print(f"Modèle 3D {modele} absent du pack : il faut le dossier stream.", file=sys.stderr)
        return 1
    # Change si le modèle ou ses textures changent : le studio retentera une
    # photo d'un modèle précédemment marqué comme défectueux après un correctif.
    empreinte = hashlib.sha256()
    for f in sorted(stream, key=lambda path: (path.name.lower(), str(path))):
        empreinte.update(f.name.lower().encode('utf-8'))
        empreinte.update(hashlib.sha256(f.read_bytes()).digest())
    version_photo = empreinte.hexdigest()[:16]
    metas = [f for f in fichiers if f.name.lower() in METAS]
    noms = noms_du_pack(fichiers)
    nom = args.nom if args.nom is not None else joli(noms.get(arme, "")) or ident
    nom_lua = libelle_lua(nom)
    # Haute qualité identique au modèle normal : jamais copiée (le contrôle la refuse).
    inutiles = set(doublons_modeles.hd_inutiles({f.name.lower(): doublons_modeles.empreinte(f) for f in stream}))
    stream = [f for f in stream if f.name.lower() not in inutiles]
    notes += [f"{nom} non copié : identique au modèle normal" for nom in sorted(inutiles)]
    # Fichiers déjà livrés sous un autre nom : le contrôle les refusera.
    poids = {f.stat().st_size for f in stream}
    presents = {doublons_modeles.empreinte(f): f.name for f in sorted((RESSOURCE / "stream").glob("*"))
                if f.suffix.lower() in MODELES and f.stat().st_size in poids}
    for f in stream:
        jumeau = presents.get(doublons_modeles.empreinte(f), f.name.lower())
        if jumeau != f.name.lower():
            notes.append(f"{f.name.lower()} identique à {jumeau} : voir « Fichiers en double » du guide")
    photo = next((f for f in fichiers if f.suffix.lower() == ".png" and f.stem.upper() == arme), None)
    photo_cible = PHOTOS / f"{arme}.png"
    if photo:
        if photo.stat().st_size > 1024 * 1024 or photo.read_bytes()[:8] != b"\x89PNG\r\n\x1a\n":
            notes.append(f"{photo.name} ignorée : PNG invalide ou supérieur à 1 Mo")
            photo = None
        elif photo_cible.exists():
            notes.append("photo existante conservée")
            photo = None
        else:
            notes.append(f"photo fournie : {photo.name}")

    declarer: list[str] = []
    lourdes = textures_lourdes(stream)
    for f in lourdes:
        notes.append(f"{f.name} pèse {f.stat().st_size / (1024 * 1024):.1f} Mo : textures lourdes (cible 4 Mo, 1024 px)")
    if lourdes and not args.essai and not args.accepter_textures_lourdes:
        print("Import refusé : au moins un .ytd dépasse 4 Mo.", file=sys.stderr)
        print("  Réduis ses textures à 1024 px (OpenIV ou gtav-asset-repair), ou relance avec", file=sys.stderr)
        print("  --accepter-textures-lourdes si le pack doit passer tel quel.", file=sys.stderr)
        return 1
    if lourdes and not args.accepter_textures_lourdes:
        notes.append("Import réel refusé sans réduction des textures ou --accepter-textures-lourdes")
    try:
        avis = poids_modeles.examiner_ajout(stream, DOSSIER_STREAM)
    except ValueError as erreur:
        print(f"Erreur : {erreur}", file=sys.stderr)
        return 1
    if avis.refus:
        print(avis.refus, file=sys.stderr)
        return 1
    notes += avis.avertissements
    plan = PlanImport(RESSOURCE.parent, notes)
    manifeste = plan.lire_texte(MANIFESTE)
    texte_index = plan.lire_texte(INDEX, defaut="[]")
    config = plan.lire_texte(CONFIG_CORE)
    for f in stream:
        plan.ajouter(RESSOURCE / "stream" / f.name.lower(), f)
    racine_meta = weapons_meta[0].parent
    for f in metas:
        try:
            relatif = f.relative_to(racine_meta)
        except ValueError:
            relatif = Path(f.name)
        relatif = Path(*[p.lower().replace(" ", "_") for p in relatif.parts])
        chemin = f"data/{arme}/{relatif.as_posix()}"
        plan.ajouter(RESSOURCE / chemin, f)
        if chemin not in declarer:
            declarer.append(chemin)
    nb_reglages = len(declarer)
    if noms:
        declarer.append(f"data/{arme}/names.json")
        notes.append(f"{len(noms)} nom(s) affiché(s) repris du pack")
        plan.ajouter(RESSOURCE / declarer[-1], json.dumps(noms, ensure_ascii=False, indent=2, sort_keys=True) + NL)

    # Manifeste : fichiers déclarés
    debut = manifeste.index("files {")
    fin = manifeste.index("}", debut)
    declares = re.findall(r"'([^']+)'", manifeste[debut:fin])
    # Un motif (ex. 'data/**/*.meta') couvre déjà les fichiers qu'il désigne.
    nouvelles = [c for c in sorted(declarer) if not any(fnmatch.fnmatchcase(c, d) for d in declares)]
    manifeste = manifeste[:fin] + "".join(f"    '{c}',{NL}" for c in nouvelles) + manifeste[fin:]

    # Index des armes ajoutées (lu par gf_weapons/client.lua pour les noms)
    try:
        index = json.loads(texte_index)
    except ValueError as erreur:
        raise ValueError(f"index.json invalide : {erreur}") from erreur
    if not isinstance(index, list) or not all(isinstance(n, str) for n in index):
        raise ValueError("index.json invalide : liste de noms d'armes attendue")
    if arme not in index:
        index.append(arme)

    # Catalogue gf_core
    if re.search(rf"name\s*=\s*'{arme}'", config):
        notes.append(f"{arme} déjà dans Config.Weapons (catalogue inchangé)")
    else:
        if re.search(rf"^\s*{ident}\s*=", config, re.M):
            print(f"L'identifiant {ident} existe déjà dans Config.Weapons : choisis-en un autre avec --id.", file=sys.stderr)
            return 1
        d = config.index("Config.Weapons = {")
        f_ = config.index(NL + "}", d)
        cat_lua = libelle_lua(categorie)
        ligne = f"{NL}    {ident} = {{ name = '{arme}', label = '{nom_lua}', category = '{cat_lua}', ammo = {munitions}, thumbVersion = '{version_photo}' }},"
        config = config[:f_] + ligne + config[f_:]

    if photo:
        plan.ajouter(photo_cible, photo)
    plan.ajouter(MANIFESTE, manifeste, remplacer=True)
    plan.ajouter(INDEX, json.dumps(index, indent=2) + NL, remplacer=True)
    plan.ajouter(CONFIG_CORE, config, remplacer=True)
    plan.publier(essai=args.essai)

    titre = "ESSAI (rien n'est écrit)" if args.essai else "Arme ajoutée"
    print(f"{titre} : {nom} ({arme}, id « {ident} », {categorie}, {munitions} munitions)")
    print(f"  {len(stream)} fichier(s) 3D ({poids_modeles.mio(avis.memoire)} en mémoire), {nb_reglages} réglage(s)")
    for n in notes:
        print(f"  ! {n}")
    print(NL + "Étapes suivantes :")
    print("  1. redémarrer le serveur (une arme ajoutée ne se charge pas à chaud) ;")
    print("  2. commit (gf_weapons + gf_core/config.lua), puis pull request ;")
    print("  3. sans image fournie, la photo se prend à la prochaine arrivée d'un admin au lobby ;")
    print("     un admin se donne l'arme avec /armes, puis l'équipe dans le Casier (Échap).")
    return 0


if __name__ == "__main__":
    sys.exit(main())
