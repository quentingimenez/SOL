"""Lit le tar produit par docker cp sans extraire ni exécuter le contenu de l'image."""

from __future__ import annotations

import re
import sys
import tarfile
from pathlib import PurePosixPath
from typing import BinaryIO

ENTREE = re.compile(
    r"""\{\s*version\s*=\s*(\d+)\s*,\s*nom\s*=\s*['"]([a-z0-9_]+)['"]\s*,"""
    r"""\s*fichier\s*=\s*['"](migrations/[a-z0-9_]+\.sql)['"]\s*\}\s*,?\s*"""
)


def somme(sql: bytes) -> str:
    """Même normalisation CRLF et même somme FNV-1a que gf_db/plan.lua."""
    resultat = 2166136261
    for octet in sql.replace(b"\r\n", b"\n"):
        resultat = ((resultat ^ octet) * 16777619) & 0xFFFFFFFF
    return f"{resultat:08x}"


def schema(flux: BinaryIO) -> list[str]:
    fichiers = {}
    with tarfile.open(fileobj=flux, mode="r|*") as archive:
        for entree in archive:
            nom = str(PurePosixPath(entree.name)).removeprefix("gf_db/")
            if nom != "migrations.lua" and not nom.endswith(".sql"):
                continue
            if not entree.isfile() or not 0 < entree.size <= 16 * 1024 * 1024 or nom in fichiers:
                raise ValueError(f"fichier de migration invalide ou dupliqué : {nom}")
            with archive.extractfile(entree) as source:
                fichiers[nom] = source.read()

    # Le registre Lua du projet est déclaratif. Refuser toute ligne inconnue
    # évite de considérer un registre partiellement lu comme complet.
    texte = fichiers.pop("migrations.lua", b"").decode("utf-8")
    bloc = re.fullmatch(r"\s*Migrations\s*=\s*\{\s*(.*?)\s*\}\s*", re.sub(r"--[^\n]*", "", texte), re.DOTALL)
    if not bloc:
        raise ValueError("registre migrations.lua absent ou illisible")
    reste = bloc[1]
    lignes = []
    while reste:
        entree = ENTREE.match(reste)
        version = len(lignes) + 1
        if not entree or int(entree[1]) != version or entree[3] != f"migrations/{version:04d}_{entree[2]}.sql":
            raise ValueError(f"registre de migrations invalide à la version {version}")
        sql = fichiers.pop(entree[3], b"")
        if not sql.strip():
            raise ValueError(f"migration introuvable ou vide : {entree[3]}")
        lignes.append(f"{version}\t{somme(sql)}")
        reste = reste[entree.end():]
    if fichiers or not lignes:
        raise ValueError("registre de migrations incomplet")
    return lignes


if __name__ == "__main__":
    try:
        print("\n".join(schema(sys.stdin.buffer)))
    except (ValueError, OSError, tarfile.TarError) as erreur:
        sys.exit(f"Contrôle du schéma de l'image impossible : {erreur}")
