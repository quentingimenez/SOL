"""Format, vérification, extraction et rétention des sauvegardes SOL (Python 3.10+)."""

from __future__ import annotations

import argparse
import gzip
import hashlib
import json
import math
import os
import re
import shutil
import signal
import subprocess
import sys
import tarfile
import tempfile
import zlib
from dataclasses import dataclass
from datetime import datetime
from pathlib import Path, PurePosixPath
from typing import BinaryIO


class TypeCarteInvalide(TypeError):
    """Type JSON refusé par le jeu, à distinguer d'une erreur interne du script."""


BASE = "base.sql.gz"
JEU = "jeu.tar.gz"
BOT = "discordbot.tar.gz"
TXADMIN = "txdata.tar.gz"
HISTORIQUES = {BASE, TXADMIN, "maps.tar.gz"}
FAMILLES = {"gf_lobby/data", "gf_thumbs/thumbs", "gf_vehicles/custom"}
JOURNAL = "gf_journal/reprise"
PERSONNAGES = "gf_lobby/data/characters.json"
CUSTOM = "gf_vehicles/custom/custom.json"
FORMAT = "format-sol-v2"
MANIFESTE = "manifeste.sha256"
HORODATAGE = re.compile(r"[0-9]{8}-[0-9]{6}")
ERREURS_ARCHIVE = (OSError, ValueError, TypeCarteInvalide, EOFError, tarfile.TarError, zlib.error, RecursionError)
# Socle publié avant le format v2. Les migrations suivantes peuvent ajouter
# des tables et des versions, y compris pendant le déploiement des outils.
TABLES_V2 = {
    "gf_admin_log", "gf_admin_roles", "gf_annuaire", "gf_avertissements", "gf_bans",
    "gf_character_imports", "gf_characters", "gf_coins", "gf_crate_openings", "gf_friends",
    "gf_match_events", "gf_pass_grants", "gf_pass_progress", "gf_player_loadout",
    "gf_player_vehicle_customs", "gf_player_vehicle_equipped", "gf_player_vehicles",
    "gf_player_weapons", "gf_schema_version", "gf_shop_purchases", "gf_stats_players",
    "gf_trefles", "gf_weapon_accessories",
}
VERSION_MIN_V2 = 15
COLONNES_PAR_VERSION = {
    16: ("gf_comptes", {"identifier", "ancienne_licence", "cree_le"}),
    17: ("gf_stats_lots", {"cle", "applique_le"}),
    18: ("gf_reglements", {"id", "identifier", "famille", "demande", "resultat", "cree_le"}),
    19: ("gf_admin_log", {"cle"}),
    20: ("gf_journal_lots", {"cle", "cree_le"}),
}
CLES_REPRISE = {
    "gf_comptes": {("identifier",), ("ancienne_licence",)},
    "gf_stats_lots": {("cle",)},
    "gf_reglements": {("id",), ("identifier", "famille")},
    "gf_admin_log": {("cle",)},
    "gf_journal_lots": {("cle",)},
}
INDEX_UNIQUE = re.compile(
    rb"(?:primary key|unique (?:key|index)(?: [a-z0-9_]+)?)\s*\(([a-z_, ]+)\)"
)
HORODATAGE_SQL = rb"[0-9]{4}-[0-9]{2}-[0-9]{2}  ?[0-9]{1,2}:[0-9]{2}:[0-9]{2}"
VERSION_SQL = re.compile(
    rb"\(([0-9]+),'[a-z0-9_]+','[0-9a-f]{8}','" + HORODATAGE_SQL + rb"'\)([,;])\s*"
)


def empreinte(fichier: Path) -> str:
    somme = hashlib.sha256()
    with fichier.open("rb") as flux:
        for bloc in iter(lambda: flux.read(1024 * 1024), b""):
            somme.update(bloc)
    return somme.hexdigest()


def verifier_manifeste(dossier: Path, fichiers: set[str]) -> None:
    """Ne jamais ouvrir un chemin fourni par le manifeste, même pour le vérifier."""
    attendus = {}
    with (dossier / MANIFESTE).open(encoding="ascii") as flux:
        for ligne in flux:
            entree = re.fullmatch(r"([0-9a-f]{64}) [ *](?:\./)?([a-z0-9.-]+)\n?", ligne)
            if not entree or entree[2] in attendus:
                raise ValueError(f"{MANIFESTE} invalide ou dupliqué")
            attendus[entree[2]] = entree[1]
    if fichiers != set(attendus):
        raise ValueError(f"{MANIFESTE} et contenu du dossier différents")
    for nom in fichiers:
        if empreinte(dossier / nom) != attendus[nom]:
            raise ValueError(f"empreinte incorrecte pour {nom}")


def inventaire(dossier: Path) -> dict[str, Path]:
    fichiers = set()
    for fichier in dossier.iterdir():
        if fichier.is_symlink() or not fichier.is_file() or not fichier.stat().st_size:
            raise ValueError(f"fichier absent, vide ou non ordinaire dans {dossier} : {fichier.name}")
        fichiers.add(fichier.name)
    if MANIFESTE in fichiers:
        fichiers.remove(MANIFESTE)
        verifier_manifeste(dossier, fichiers)
    elif FORMAT in fichiers or any(nom.startswith("discordbot.") for nom in fichiers):
        raise ValueError(f"MANQUANTE  {MANIFESTE}")
    else:
        print("AVERTISSEMENT : sauvegarde historique sans manifeste, intégrité non garantie.", file=sys.stderr)

    # Le format récent déclare si le bot tournait. Les lots précédents peuvent
    # ne contenir que les trois archives d'origine.
    requis = HISTORIQUES.copy()
    if FORMAT in fichiers:
        fichiers.remove(FORMAT)
        declaration = re.fullmatch(r"discordbot=(oui|non)\n(txadmin=non\n)?",
                                   (dossier / FORMAT).read_text(encoding="ascii"))
        if not declaration:
            raise ValueError("format de sauvegarde inconnu")
        requis.add(JEU)
        if declaration[1] == "oui":
            requis.add(BOT)
        if declaration[2]:
            requis.remove(TXADMIN)
    elif JEU in fichiers or JEU + ".age" in fichiers:
        requis.add(JEU)
    suffixe = ".age" if any(nom.endswith(".age") for nom in fichiers) else ""
    attendus = {nom + suffixe for nom in requis}
    if manquants := attendus - fichiers:
        raise ValueError("MANQUANTE  " + ", ".join(sorted(manquants)))
    if fichiers != attendus:
        raise ValueError("fichier inattendu ou archive à la fois en clair et chiffrée")
    return {nom: dossier / (nom + suffixe) for nom in sorted(requis)}


def verifier_sql(flux: BinaryIO, recent: bool, sortie: BinaryIO | None = None) -> int:
    """Lire le format mariadb-dump 11.4. Seul l'import isolé valide les données."""
    tables = set()
    colonnes = {}
    definition = ""
    insertion = False
    uniques = {}
    version = 0
    derniere = b""
    for ligne in flux:
        if sortie:
            sortie.write(ligne)
        debut = ligne[:256].strip().lower().replace(b"`", b"")
        if not debut:
            continue
        derniere = debut
        if table := re.match(rb"create table (?:if not exists )?([a-z0-9_]+)\s*\(", debut):
            nom = table[1].decode("ascii")
            tables.add(nom)
            definition = nom
            colonnes[nom] = []
            uniques[nom] = set()
            continue
        if definition:
            if debut.startswith(b")"):
                definition = ""
            elif champ := re.match(rb"\s*`([a-z_]+)`\s", ligne):
                colonnes[definition].append(champ[1].decode("ascii"))
            elif cle := INDEX_UNIQUE.match(debut):
                uniques[definition].add(tuple(c.strip().decode("ascii") for c in cle[1].split(b",")))
        if not recent:
            continue
        # Selon la taille du lot, une instruction INSERT peut occuper une
        # ou plusieurs lignes. Seul le registre exige des lignes de données.
        if debut.startswith(b"insert into gf_schema_version values"):
            insertion = True
            ligne = ligne.split(b"VALUES", 1)[-1]
        if insertion:
            valeurs = ligne.strip()
            while valeurs:
                entree = VERSION_SQL.match(valeurs)
                if not entree or int(entree[1]) != version + 1:
                    raise ValueError("registre gf_schema_version invalide ou discontinu")
                version += 1
                valeurs = valeurs[entree.end():]
                insertion = entree[2] == b","
                if not insertion and valeurs:
                    raise ValueError("fin de registre gf_schema_version invalide")
    if not tables:
        raise ValueError("dump SQL vide ou incomplet")
    if recent:
        if manquantes := TABLES_V2 - tables:
            raise ValueError("tables SOL absentes du dump : " + ", ".join(sorted(manquantes)))
        if (definition or insertion or version < VERSION_MIN_V2 or ("version",) not in uniques["gf_schema_version"]
                or colonnes["gf_schema_version"] != ["version", "nom", "somme", "appliquee_le"]):
            raise ValueError("registre gf_schema_version incomplet")
    for minimum, (nom, champs) in COLONNES_PAR_VERSION.items():
        if version < minimum:
            # Un registre raccourci ne doit pas dispenser du journal. Pour
            # gf_admin_log, la colonne et son index sont plus récents que la table.
            if nom in tables and (nom not in TABLES_V2 or champs.intersection(colonnes[nom])
                                  or CLES_REPRISE[nom].intersection(uniques[nom])):
                if not recent:
                    raise ValueError(f"{FORMAT} absent pour un schéma récent")
                raise ValueError(f"registre arrêté à {version}, {nom} exige la migration {minimum}")
            continue
        if absents := champs.difference(colonnes.get(nom, [])):
            raise ValueError(f"schéma {version} incomplet dans {nom} ({', '.join(sorted(absents))})")
        if cles := CLES_REPRISE[nom] - uniques[nom]:
            raise ValueError(f"unicité de reprise absente dans {nom} ({sorted(cles)})")
    if recent and not re.fullmatch(rb"-- dump completed on " + HORODATAGE_SQL, derniere):
        raise ValueError("marqueur de fin du dump MariaDB absent ou tronqué")
    return version


def refuser_constante(nom: str) -> None:
    # json.loads accepte par défaut NaN et Infinity, incompatibles avec JSON.parse.
    raise ValueError(f"constante JSON invalide : {nom}")


def nombre_lua(valeur: object) -> float:
    """Les cartes et les personnages historiques acceptent aussi les nombres en texte."""
    if type(valeur) not in (int, float, str):
        raise ValueError("nombre attendu")
    try:
        texte = str(valeur).strip()
        if not texte.isascii() or "_" in texte:
            raise ValueError
        x = float.fromhex(texte) if texte.lstrip("+-").lower().startswith("0x") else float(texte)
        if math.isfinite(x):
            return x
    except (ValueError, OverflowError):
        pass
    raise ValueError("nombre invalide")


def verifier_contour(points: list[tuple[float, float]]) -> None:
    """Contour simple dans le plan XY, après bornage comme gf_maps/validation.lua."""
    def aire(a, b, c):
        return (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0])

    def sens(a, b, c):
        s = aire(a, b, c)
        return 0 if abs(s) <= 1e-8 else (1 if s > 0 else -1)

    def coupe(a, b, c, d):
        for i in (0, 1):
            if max(a[i], b[i]) < min(c[i], d[i]) or max(c[i], d[i]) < min(a[i], b[i]):
                return False
        return sens(a, b, c) * sens(a, b, d) <= 0 and sens(c, d, a) * sens(c, d, b) <= 0

    n = len(points)
    surface = 0.0
    for i, a in enumerate(points):
        b, c = points[(i + 1) % n], points[(i + 2) % n]
        retour = sum((b[k] - a[k]) * (c[k] - b[k]) for k in (0, 1)) < 0
        if a == b or (sens(a, b, c) == 0 and retour):
            raise ValueError("contour répété ou replié")
        for j in range(i + 2, n):
            if (i or j != n - 1) and coupe(a, b, points[j], points[(j + 1) % n]):
                raise ValueError("contour croisé")
        surface += aire(points[0], a, b)
    if abs(surface) <= 1e-8:
        raise ValueError("carte sans surface")


def verifier_cartes(objet: dict) -> None:
    """Contrat du catalogue Lua, y compris les Redzones antérieures aux garages."""
    def point(p):
        if not isinstance(p, dict):
            raise TypeCarteInvalide("point de carte invalide")
        x, y, _ = (nombre_lua(p.get(k)) for k in "xyz")
        return max(-10000, min(x, 10000)), max(-10000, min(y, 10000))

    def liste(points, minimum, maximum):
        if not isinstance(points, list) or not minimum <= len(points) <= maximum:
            raise ValueError("nombre de points invalide")
        return [point(p) for p in points]

    if set(objet) != {"attack", "redzone"}:
        raise ValueError("groupes de cartes invalides")
    connus = set()
    for famille, cartes in objet.items():
        if cartes == {}:  # Lua peut encoder une liste vide par {}.
            continue
        if not isinstance(cartes, list):
            raise TypeCarteInvalide("liste de cartes invalide")
        for carte in cartes:
            if (not isinstance(carte, dict) or not isinstance(carte.get("id"), str)
                    or not re.fullmatch(r"[a-zA-Z0-9_]+", carte["id"]) or carte["id"] in connus
                    or not isinstance(carte.get("enabled", True), bool)
                    or not isinstance(carte.get("name"), str)
                    or not re.sub(r"[\x00-\x20\x7f<>]", "", carte["name"]).encode("utf-8")):
                raise ValueError("identité de carte invalide")
            connus.add(carte["id"])
            if famille == "redzone":
                point(carte.get("center"))
                nombre_lua(carte.get("radius"))
                liste(carte.get("spawns"), 1, 16)
                if carte.get("garages") not in (None, {}, []):
                    liste(carte["garages"], 1, 16)
            else:
                point(carte.get("attackSpawn"))
                point(carte.get("defenseSpawn"))
                verifier_contour(liste(carte.get("points"), 3, 64))


def verifier_custom(objet: dict) -> None:
    """gf_vehicles/server.lua conserve aussi les modèles temporairement hors pack."""
    customs = objet.get("customs", {})
    if (not {"customs", "default"}.intersection(objet)
            or not isinstance(objet.get("default", {}), (dict, list))
            or not isinstance(objet.get("base", ""), str) or objet.get("baseVersion", 2) != 2
            or (customs != [] and (not isinstance(customs, dict)
                                   or any(not isinstance(p, (dict, list)) for p in customs.values())))):
        raise ValueError("personnalisations des véhicules invalides")


def verifier_personnages(objet: dict) -> None:
    """L'import ancien tolère les entrées rejetées si au moins une fiche est valide."""
    personnages = objet.get("characters", objet)
    if personnages in ({}, []):
        return
    if isinstance(personnages, dict):
        for identifiant, fiche in personnages.items():
            if (len(identifiant) > 64 or not re.fullmatch(r"(license2?|steam|discord|fivem):[a-z0-9]+",
                                                            identifiant.lower())
                    or not isinstance(fiche, dict) or fiche.get("gender") not in ("male", "female")
                    or not isinstance(fiche.get("name"), str)):
                continue
            try:
                nom = re.sub(r"[\x00-\x20\x7f]+", " ", fiche["name"]).strip(" ")
                nom.encode("utf-8")
                nombre_lua(fiche.get("skin"))
                if 3 <= len(nom) <= 20 and 1 <= nombre_lua(fiche.get("seed")) < 2**31:
                    return
            except ValueError:
                continue
    raise ValueError("aucune fiche de personnage importable")


def verifier_etat_discord(etat: dict) -> None:
    """Même contrat de reprise que discord-bot/src/lib/stockage.js, sans démarrer le bot."""
    def identifiant(valeur: object) -> bool:
        return isinstance(valeur, str) and bool(re.fullmatch(r"[0-9]{17,20}", valeur))

    def identifiants(valeurs: object) -> bool:
        return (isinstance(valeurs, list) and all(identifiant(v) for v in valeurs)
                and len(set(valeurs)) == len(valeurs))

    if (type(etat.get("compteur")) is not int or not 0 <= etat["compteur"] <= 2**53 - 1
            or not isinstance(etat.get("giveaways"), list)):
        raise ValueError("état Discord invalide")
    if "reglementMessage" in etat and not identifiant(etat["reglementMessage"]):
        raise ValueError("identifiant du règlement Discord invalide")
    connus = set()
    for concours in etat["giveaways"]:
        if (not isinstance(concours, dict)
                or not all(identifiant(concours.get(cle)) for cle in ("id", "salonId", "hoteId"))
                or concours["id"] in connus
                or not isinstance(concours.get("prix"), str) or not concours["prix"].replace("\ufeff", "").strip()
                or len(concours["prix"].encode("utf-16-le")) > 400
                or type(concours.get("gagnants")) is not int or not 1 <= concours["gagnants"] <= 20
                or type(concours.get("finA")) is not int or not 0 <= concours["finA"] <= 8_640_000_000_000_000
                or not isinstance(concours.get("fini"), bool)
                or not identifiants(concours.get("participants")) or not identifiants(concours.get("gagnantsTires"))):
            raise ValueError("concours Discord invalide")
        connus.add(concours["id"])
        tires = concours["gagnantsTires"]
        inscrits = set(concours["participants"])
        if concours["fini"]:
            if len(tires) < min(concours["gagnants"], len(inscrits)) or not inscrits.issuperset(tires):
                raise ValueError("tirage Discord incomplet ou incohérent")
        elif tires or "publication" in concours:
            raise ValueError("tirage d'un concours Discord encore ouvert")
        if "publication" not in concours:
            continue
        publication = concours["publication"]
        if (not isinstance(publication, dict)
                or not all(isinstance(publication.get(k), bool) for k in ("annonce", "edition", "reroll"))
                or not identifiant(publication.get("nonce")) or not identifiants(publication.get("mentions"))
                or ("apres" in publication and not identifiant(publication["apres"]))):
            raise ValueError("publication Discord invalide")
        mentions = publication["mentions"]
        initial = publication["nonce"] == concours["id"]
        if publication["reroll"]:
            if (initial or not 1 <= len(mentions) <= 20 or len(mentions) >= len(tires)
                    or mentions != tires[-len(mentions):]):
                raise ValueError("nouveau tirage Discord incohérent")
        elif not initial or mentions != tires:
            raise ValueError("publication du premier tirage Discord incohérente")


def verifier_reprise(objet: dict) -> None:
    """Contrat de gf_journal/reprise.lua. Lua peut encoder une table vide par {}."""
    def entier(x, bas: int, haut: int) -> bool:
        return type(x) is int and bas <= x <= haut

    def champ(x, taille: int) -> bool:
        return isinstance(x, str) and len(x) <= taille and bool(re.fullmatch(r"[a-zA-Z0-9_-]+", x))

    lots = objet.get("lots")
    if lots == {}:
        lots = []
    if (type(objet.get("format")) is not int or objet["format"] != 1
            or not entier(objet.get("version"), 1, 2**53 - 1)
            or not entier(objet.get("nombre"), 0, 20000)
            or not isinstance(lots, list)):
        raise ValueError("format de reprise du journal invalide")
    cles, total = set(), 0
    for lot in lots:
        if (not isinstance(lot, dict) or not champ(lot.get("cle"), 64) or lot["cle"] in cles
                or not isinstance(lot.get("lignes"), list) or not 1 <= len(lot["lignes"]) <= 200):
            raise ValueError("lot du journal invalide ou dupliqué")
        cles.add(lot["cle"])
        total += len(lot["lignes"])
        if total > objet["nombre"]:
            raise ValueError("trop de lignes de reprise du journal")
        for ligne in lot["lignes"]:
            if (not isinstance(ligne, dict) or not champ(ligne.get("mode"), 16)
                    or not champ(ligne.get("type"), 24)
                    or (ligne.get("match_id") is not None and not champ(ligne["match_id"], 40))
                    or (ligne.get("manche") is not None and not entier(ligne["manche"], 0, 65535))
                    or not entier(ligne.get("t_ms"), -(2**63), 2**63 - 1)
                    or not isinstance(ligne.get("donnees"), str) or not ligne["donnees"].startswith("{")
                    or not isinstance(json.loads(ligne["donnees"], parse_constant=refuser_constante), dict)):
                raise ValueError("ligne de reprise du journal invalide")
    if total != objet["nombre"]:
        raise ValueError("reprise du journal incomplète")


@dataclass
class Controle:
    version: int = 0
    discord_renseigne: bool = False


def verifier_tar(chemin: Path, nom: str, cible: Path | None, controle: Controle,
                 txadmin_desactive: bool = False) -> None:
    """Les volumes ne contiennent que des répertoires et des fichiers ordinaires."""
    vus = set()
    fichiers = set()
    parents = set()
    familles = set()
    donnees = False
    if cible:
        cible.mkdir()
    with gzip.open(chemin, "rb") as flux, tarfile.open(fileobj=flux, mode="r|") as archive:
        for entree in archive:
            relatif = PurePosixPath(entree.name)
            if (relatif.is_absolute() or ".." in relatif.parts or re.search(r"[\\\r\n]", entree.name)
                    or not (entree.isdir() or entree.isfile()) or relatif in vus
                    or any(parent in fichiers for parent in relatif.parents)
                    or (entree.isfile() and relatif in parents)):
                raise ValueError(f"entrée tar interdite dans {nom} : {entree.name}")
            vus.add(relatif)
            parents.update(relatif.parents)
            if entree.isfile():
                fichiers.add(relatif)
                donnees |= entree.size > 0
            chemin_relatif = str(relatif)
            if nom == JEU:
                famille = "/".join(relatif.parts[:2])
                if famille not in FAMILLES | {JOURNAL} or (chemin_relatif == famille and not entree.isdir()):
                    raise ValueError(f"chemin hors des données de jeu : {relatif}")
                familles.add(famille)
            destination = cible / relatif if cible else None
            json_requis = (nom, chemin_relatif) in {
                ("maps.tar.gz", "maps.json"), (BOT, "etat.json"), (JEU, CUSTOM), (JEU, PERSONNAGES),
            }
            if nom == JEU and famille == JOURNAL and chemin_relatif != JOURNAL:
                if entree.isdir() or chemin_relatif not in {f"{JOURNAL}/{x}" for x in ("a.json", "b.json", ".gitkeep")}:
                    raise ValueError("fichier de reprise du journal inattendu")
                json_requis = relatif.suffix == ".json"
            if entree.isdir():
                if json_requis:
                    raise ValueError(f"{chemin_relatif} doit être un fichier")
                if destination:
                    destination.mkdir(parents=True, exist_ok=True)
                continue
            if not relatif.parts:
                raise ValueError(f"fichier sans nom dans {nom}")
            with archive.extractfile(entree) as source:
                if json_requis:
                    contenu = source.read()
                    objet = json.loads(contenu.decode("utf-8"), parse_constant=refuser_constante)
                    if chemin_relatif == PERSONNAGES and objet == []:
                        objet = {}
                    if not isinstance(objet, dict):
                        raise ValueError(f"{chemin_relatif} invalide")
                    if nom == BOT:
                        verifier_etat_discord(objet)
                        controle.discord_renseigne = bool(objet["compteur"] or objet["giveaways"]
                                                          or objet.get("reglementMessage"))
                    elif chemin_relatif == CUSTOM:
                        verifier_custom(objet)
                    elif chemin_relatif == PERSONNAGES:
                        verifier_personnages(objet)
                    elif nom == JEU:
                        verifier_reprise(objet)
                    else:
                        verifier_cartes(objet)
                    if destination:
                        destination.parent.mkdir(parents=True, exist_ok=True)
                        destination.write_bytes(contenu)
                elif destination:
                    destination.parent.mkdir(parents=True, exist_ok=True)
                    with destination.open("xb") as fichier:
                        shutil.copyfileobj(source, fichier)
        # Le tar se termine avant la bande de fin gzip. La lire vérifie le CRC.
        while flux.read(1024 * 1024):
            pass
    # L'image de production amorce custom.json même sans personnalisation.
    if nom == JEU and controle.version >= VERSION_MIN_V2 and PurePosixPath(CUSTOM) not in fichiers:
        raise ValueError(f"{CUSTOM} absent")
    if nom == JEU and controle.version >= 20 and JOURNAL not in familles:
        raise ValueError("volume de reprise de gf_journal absent")
    if nom == TXADMIN:
        if txadmin_desactive and fichiers:
            raise ValueError("le volume txAdmin contient des fichiers, omission refusée")
        if not txadmin_desactive and not donnees:
            raise ValueError("aucun fichier txAdmin non vide")
    if not vus or (nom == JEU and not FAMILLES.issubset(familles)):
        raise ValueError(f"archive vide ou incomplète : {nom}")
    if nom == "maps.tar.gz" and PurePosixPath("maps.json") not in vus:
        raise ValueError("maps.json absent")
    if nom == BOT and vus != {PurePosixPath("etat.json")}:
        raise ValueError("etat.json Discord absent ou fichier inattendu")


def traiter(nom: str, fichier: Path, controle: Controle, recent: bool, cible: Path | None = None) -> None:
    # L'inventaire trié commence toujours par le dump. Son registre détermine
    # les volumes obligatoires, y compris lors d'une restauration chiffrée.
    if nom == BASE:
        with gzip.open(fichier, "rb") as flux:
            if cible:
                with (cible / "base.sql").open("xb") as sortie:
                    controle.version = verifier_sql(flux, recent, sortie)
            else:
                controle.version = verifier_sql(flux, recent)
    else:
        verifier_tar(fichier, nom, cible / nom.removesuffix(".tar.gz") if cible else None, controle)


def sceller(dossier: Path, bot: bool, sans_txadmin: bool = False) -> str:
    """Le dossier privé n'est publié qu'après contrôle du clair et des empreintes finales."""
    noms = HISTORIQUES | {JEU}
    if bot:
        noms.add(BOT)
    if sans_txadmin:
        noms.remove(TXADMIN)
    destinataire = os.getenv("AGE_RECIPIENT")
    controle = Controle()
    for nom in sorted(noms):
        fichier = dossier / nom
        traiter(nom, fichier, controle, recent=True)
        if destinataire:
            chiffre = dossier / (nom + ".age")
            subprocess.run(["age", "--encrypt", "--recipient", destinataire, "-o", chiffre, fichier], check=True)
            if not chiffre.stat().st_size:
                raise ValueError(f"archive chiffrée vide : {nom}")
            fichier.unlink()
    declaration = "discordbot=oui\n" if bot else "discordbot=non\n"
    if sans_txadmin:
        declaration += "txadmin=non\n"
    (dossier / FORMAT).write_text(declaration, encoding="ascii")
    lignes = [f"{empreinte(fichier)}  ./{fichier.name}\n" for fichier in sorted(dossier.iterdir())]
    (dossier / MANIFESTE).write_text("".join(lignes), encoding="ascii")
    inventaire(dossier)
    trace = empreinte(dossier / MANIFESTE)
    if bot:
        trace += " discord=oui" if controle.discord_renseigne else " discord=non"
    return trace


def retention(racine: Path) -> None:
    """Une seule sélection portable. Un lot historique ou douteux reste à l'écart."""
    jours, semaines = set(), set()
    a_preserver = {BOT, TXADMIN}
    dernier_discord = True
    for dossier in sorted(racine.iterdir(), reverse=True):
        if (not HORODATAGE.fullmatch(dossier.name)
                or dossier.is_symlink() or not dossier.is_dir() or not (dossier / FORMAT).is_file()):
            continue
        try:
            date = datetime.strptime(dossier.name, "%Y%m%d-%H%M%S").date()
            fichiers = inventaire(dossier)
            controle = Controle()
            trace = None
            if fichiers[BASE].suffix == ".age":
                trace = racine / f".controle-age-{dossier.name}"
                if trace.is_symlink() or not trace.is_file():
                    raise ValueError("contrôle initial du lot chiffré absent")
                attendu = empreinte(dossier / MANIFESTE)
                lu = trace.read_text(encoding="ascii")
                if BOT in fichiers:
                    controle.discord_renseigne = lu == attendu + " discord=oui\n"
                    attendu += " discord=oui" if controle.discord_renseigne else " discord=non"
                if lu != attendu + "\n":
                    raise ValueError("contrôle initial du lot chiffré absent ou différent")
            else:
                # Un manifeste recalculé après une perte n'atteste pas du contenu.
                for nom, fichier in fichiers.items():
                    traiter(nom, fichier, controle, recent=True)
        except ERREURS_ARCHIVE as erreur:
            print(f"AVERTISSEMENT : lot conservé hors rétention {dossier} ({erreur})", file=sys.stderr)
            continue
        semaine = date.isocalendar()[:2]
        garder = (len(jours) < 14 and date not in jours) or (len(semaines) < 4 and semaine not in semaines)
        if a_preserver.intersection(fichiers):
            garder = True
            a_preserver.difference_update(fichiers)
        if dernier_discord and controle.discord_renseigne:
            garder, dernier_discord = True, False
        jours.add(date)
        semaines.add(semaine)
        if not garder:
            # Aucun parcours récursif, même si un autre fichier vient d'apparaître.
            for fichier in [*fichiers.values(), dossier / MANIFESTE, dossier / FORMAT]:
                fichier.unlink()
            dossier.rmdir()
            if trace:
                trace.unlink()


def destination_sure(source: Path, chemin: Path, forcer: bool) -> Path:
    cible = chemin.resolve()
    racine = Path.cwd()
    if (chemin.is_symlink() or cible == racine or cible in racine.parents or cible == source
            or cible in source.parents or source in cible.parents):
        raise ValueError(f"Destination refusée : {chemin}")
    if cible.exists():
        if not cible.is_dir() or cible.is_mount():
            raise ValueError(f"Destination refusée : {chemin}")
        if not forcer and any(cible.iterdir()):
            raise ValueError(f"{cible} n'est pas vide. Utilise --force pour le remplacer.")
    return cible


def basculer(nouveau: Path, destination: Path) -> None:
    # L'ancien dossier reste hors de l'espace de travail nettoyé automatiquement,
    # y compris si un incident empêche aussi de le remettre à sa place.
    ancien = destination.with_name(nouveau.parent.name + "-ancien")
    if ancien.exists() or ancien.is_symlink():
        raise ValueError(f"dossier de secours déjà présent : {ancien}")
    try:
        if destination.exists():
            destination.rename(ancien)
        nouveau.rename(destination)
    except BaseException:
        if ancien.exists() and not destination.exists():
            ancien.rename(destination)
        raise
    if ancien.exists():
        shutil.rmtree(ancien)


def inventorier_extraction(dossier: Path) -> None:
    """Liste vérifiable par find, sort et sha256sum dans le conteneur de recopie."""
    chemins = sorted((p.relative_to(dossier) for p in dossier.rglob("*")), key=os.fsencode)
    with (dossier / "inventaire-sol").open("xb") as flux:
        for chemin in chemins:
            if (dossier / chemin).is_dir():
                flux.write(os.fsencode(chemin) + b"\n")
        for chemin in chemins:
            if (dossier / chemin).is_file():
                flux.write(empreinte(dossier / chemin).encode("ascii") + b"  " + os.fsencode(chemin) + b"\n")


def restaurer(args: argparse.Namespace) -> None:
    source = args.dossier.resolve(strict=True)
    destination = None
    if not args.verifier:
        cible = args.destination or Path("restauration") / source.name
        destination = destination_sure(source, cible, args.force)
        if not args.oui:
            if not sys.stdin.isatty():
                raise ValueError("Aucun terminal interactif, ajoute --oui pour confirmer l'extraction.")
            if input(f"Extraire {source} vers {destination} ? [o/N] ").lower() not in ("o", "oui"):
                raise ValueError("Restauration annulée.")
    archives = inventaire(source)
    if args.txadmin_desactive and TXADMIN not in archives:
        raise ValueError("archive txAdmin absente, l'option --txadmin-desactive ne s'applique pas")
    if destination:
        destination.parent.mkdir(parents=True, exist_ok=True)
    parent = destination.parent if destination else None
    with tempfile.TemporaryDirectory(prefix=".restauration-", dir=parent) as temporaire:
        travail = Path(temporaire)
        nouveau = travail / "nouveau" if destination else None
        if nouveau:
            nouveau.mkdir()
            if TXADMIN not in archives or args.txadmin_desactive:
                # La recopie distingue cette absence volontaire d'une extraction amputée.
                (nouveau / "sans-txadmin").touch()
        controle = Controle()
        for nom, fichier in archives.items():
            if fichier.suffix == ".age":
                identite = os.getenv("AGE_IDENTITY")
                if not identite:
                    raise ValueError("AGE_IDENTITY est obligatoire pour les archives chiffrées")
                clair = travail / nom
                with clair.open("xb") as sortie:
                    subprocess.run(["age", "--decrypt", "--identity", identite, fichier], stdout=sortie, check=True)
                fichier = clair
            if nom == TXADMIN and args.txadmin_desactive:
                # L'exception de reprise ne s'applique jamais à une publication
                # ou à la sélection des lots à conserver.
                verifier_tar(fichier, nom, None, controle, txadmin_desactive=True)
                print("AVERTISSEMENT : ancienne archive txAdmin sans fichier, volume cible préservé.",
                      file=sys.stderr)
            else:
                traiter(nom, fichier, controle, (source / FORMAT).is_file(), nouveau)
            print(f"ok         {nom}")
        print("Les archives sont valides.")
        if destination:
            inventorier_extraction(nouveau)
            destination_sure(source, destination, args.force)
            basculer(nouveau, destination)
            print(f"Extraction terminée dans {destination}. Voir docs/runbooks/restauration.md pour l'import isolé.")


def interrompre(numero: int, _cadre: object) -> None:
    raise SystemExit(128 + numero)


def main() -> None:
    os.umask(0o077)
    for numero in (signal.SIGHUP, signal.SIGTERM, signal.SIGINT):
        signal.signal(numero, interrompre)
    cli = argparse.ArgumentParser(allow_abbrev=False)
    commandes = cli.add_subparsers(dest="action", required=True)
    commandes.add_parser("sql").add_argument("fichier", type=Path)
    sauvegarde = commandes.add_parser("sceller")
    sauvegarde.add_argument("dossier", type=Path)
    sauvegarde.add_argument("--bot", action="store_true")
    sauvegarde.add_argument("--sans-txadmin", action="store_true")
    commandes.add_parser("retention").add_argument("racine", type=Path)
    reprise = commandes.add_parser("restaurer", allow_abbrev=False)
    reprise.add_argument("dossier", type=Path)
    reprise.add_argument("--destination", type=Path)
    for option in ("--verifier", "--oui", "--force", "--txadmin-desactive"):
        reprise.add_argument(option, action="store_true")
    args = cli.parse_args()
    if args.action == "sql":
        with args.fichier.open("rb") as flux:
            verifier_sql(flux, recent=True)
    elif args.action == "sceller":
        print(sceller(args.dossier, args.bot, args.sans_txadmin))
    elif args.action == "retention":
        retention(args.racine)
    else:
        restaurer(args)


if __name__ == "__main__":
    try:
        main()
    except subprocess.CalledProcessError:
        sys.exit("Échec du chiffrement ou déchiffrement age.")
    except ERREURS_ARCHIVE as erreur:
        sys.exit(f"Échec : {erreur}")
