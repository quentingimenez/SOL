"""Recalcule le classement d'un match à partir du journal JSON lines de gf_journal.

Usage :
    python scripts/recalculer_match.py [fichier|-] [--match ID]

Sans fichier ou avec `-`, le journal est lu sur l'entrée standard. Avec
`--match`, seules les lignes de ce match sont considérées ; sinon le dernier
match terminé du journal est pris (dernière ligne `resultats` ou `fin_match` ;
les lignes à `match_id` null sont ignorées). Le script affiche le classement
recalculé, le classement de référence (ligne `resultats`) et les écarts.

Le calcul utilise les comptes Cfx enregistrés par le serveur. Les anciens
journaux portant une licence restent lisibles. Un identifiant de transport ne
permet jamais d'identifier un participant. Les tableaux ne montrent que les
noms, les équipes, les éliminations et les morts.

Le journal contient une ligne « kill » par mort retenue par le mode. Le
tueur peut être absent. Une ligne « mort » documente la cause sans modifier
les compteurs. Le profil persistant ignore les essais forcés, mais leur
classement peut être contrôlé comme celui des parties ordinaires.

Le départ termine la participation. En Redzone et en Domination, le tableau
final classe uniquement les joueurs présents. Une nouvelle participation
démarre à zéro. En Attaque, chaque passage terminé reste au classement.
Le calcul part du groupe initial, des compteurs à la sélection en Attaque,
des transferts entre équipes et des événements de jeu. Il utilise
« resultats » uniquement pour la comparaison finale.

Les équipes sont A et B en Attaque et 1 et 2 en Domination. En Redzone
l'ordre des joueurs à égalité d'éliminations et de morts reste libre.

Codes de sortie : 0 si les tableaux sont identiques (ordre compris), 1 en cas
d'écart, 2 si le journal est illisible ou si le match est introuvable.
"""

from __future__ import annotations

import argparse
import json
import sys
from itertools import groupby
from pathlib import Path
from typing import Any, TextIO

SORTIE_IDENTIQUE = 0
SORTIE_ECART = 1
SORTIE_ILLISIBLE = 2

TYPES_FIN = ("resultats", "fin_match")
EQUIPES = {"attack": ("A", "B"), "domination": (1, 2)}


def _erreur_ligne(objet: Any) -> str | None:
    if not isinstance(objet, dict):
        return "objet JSON attendu"
    identifiant = objet.get("match_id")
    if identifiant is not None and not isinstance(identifiant, str):
        return "match_id doit être une chaîne ou null"
    if not isinstance(objet.get("type"), str):
        return "type est requis"
    if not isinstance(objet.get("donnees"), dict):
        return "donnees doit être un objet"
    return None


def charger_lignes(source: str | Path | TextIO) -> list[dict[str, Any]]:
    """Lit un journal JSON lines ; lève ValueError sur une ligne invalide.

    Une ligne vide est ignorée. Chaque ligne non vide doit être un objet JSON
    avec `type` (chaîne) et `donnees` (objet). `match_id` est une chaîne ou null
    (colonne NULLable : lignes avant-match sans match associé).
    """
    if isinstance(source, (str, Path)):
        if source == "-":
            texte = sys.stdin.read()
        else:
            texte = Path(source).read_text(encoding="utf-8")
    else:
        texte = source.read()

    lignes: list[dict[str, Any]] = []
    for numero, brute in enumerate(texte.splitlines(), start=1):
        if not brute.strip():
            continue
        try:
            objet = json.loads(brute)
        except ValueError as erreur:
            raise ValueError(f"JSON illisible ligne {numero} : {erreur}") from erreur
        motif = _erreur_ligne(objet)
        if motif:
            raise ValueError(f"ligne {numero} : {motif}")
        objet.setdefault("match_id", None)
        lignes.append(objet)
    return lignes


def choisir_match(
    lignes: list[dict[str, Any]], match: str | None
) -> tuple[str, list[dict[str, Any]]]:
    """Sélectionne les lignes d'un match ; lève ValueError s'il est introuvable.

    Les lignes sans `match_id` (null) sont ignorées. Sans identifiant explicite,
    prend la dernière ligne terminale du fichier (`resultats` ou `fin_match`)
    dont le `match_id` est une chaîne : un `fin_match` plus récent gagne donc sur
    un `resultats` ancien.
    """
    if match is not None:
        selection = [ligne for ligne in lignes if ligne["match_id"] == match]
        if not selection:
            raise ValueError(f"match introuvable : {match}")
        return match, selection

    for ligne in reversed(lignes):
        if ligne["type"] in TYPES_FIN and isinstance(ligne["match_id"], str):
            identifiant = ligne["match_id"]
            return identifiant, [
                element for element in lignes if element["match_id"] == identifiant
            ]
    raise ValueError("aucun match terminé (resultats ou fin_match) dans le journal")


def _identifiant(joueur: Any) -> str | None:
    """Compte Cfx ou ancienne clé du journal, sans repli sur la route."""
    if not isinstance(joueur, dict):
        return None
    identifiant = joueur.get("id")
    return identifiant if isinstance(identifiant, str) and identifiant else None


def _nom(joueur: Any) -> str | None:
    """Nom affichable d'un joueur, ou None s'il est absent."""
    if not isinstance(joueur, dict):
        return None
    nom = joueur.get("nom")
    return nom if isinstance(nom, str) and nom else None


def _tri_attack(joueur: dict[str, Any]) -> tuple[int, int, str]:
    """Comparateur de `sendMatchResults` : kills desc, deaths asc, nom asc."""
    return (-joueur["kills"], joueur["deaths"], joueur["nom"])


def _tri_redzone(joueur: dict[str, Any]) -> tuple[int, int, str]:
    """Comparateur de `ranking()` avec repli déterministe par nom croissant."""
    return (-joueur["kills"], joueur["deaths"], joueur["nom"])


def recalculer(lignes: list[dict[str, Any]]) -> tuple[list[dict[str, Any]], str | None]:
    """Recalcule la table finale et renvoie aussi le mode déclaré par les lignes.

    Le mode est lu dans la ligne (`ligne['mode']`), jamais dans `donnees`.
    """
    joueurs: dict[str, dict[str, Any]] = {}
    partis: list[dict[str, Any]] = []
    mode_declare: str | None = None

    def equipe_valide(valeur: Any) -> bool:
        return not isinstance(valeur, bool) and valeur in EQUIPES.get(mode_declare, ())

    def enregistrer(
        identifiant: str, joueur: Any, equipe: Any = None
    ) -> dict[str, Any]:
        """Crée ou met à jour un joueur du roster (sans fabriquer d'identifiant)."""
        fiche = joueurs.setdefault(
            identifiant,
            {
                "nom": _nom(joueur) or "?",
                "kills": 0,
                "deaths": 0,
                "equipe": None,
            },
        )
        nom = _nom(joueur)
        if nom:
            fiche["nom"] = nom
        if equipe_valide(equipe):
            fiche["equipe"] = equipe
        return fiche

    for ligne in lignes:
        if mode_declare is None and isinstance(ligne.get("mode"), str):
            mode_declare = ligne["mode"]
        type_ligne = ligne["type"]
        donnees = ligne["donnees"]

        if type_ligne == "debut_match":
            # Effectif au coup d'envoi : garde les joueurs à 0 kill / 0 mort
            # qui n'ont aucune autre ligne rattachée au match.
            joueurs_debut = donnees.get("joueurs")
            if isinstance(joueurs_debut, list):
                for entree in joueurs_debut:
                    if not isinstance(entree, dict):
                        continue
                    identifiant = _identifiant(entree.get("joueur"))
                    if identifiant is None:
                        continue
                    fiche = enregistrer(
                        identifiant, entree["joueur"], entree.get("equipe")
                    )
                    if mode_declare == "attack":
                        for compteur in ("kills", "deaths"):
                            valeur = entree.get(compteur)
                            if type(valeur) is int and valeur >= 0:
                                fiche[compteur] = valeur

        elif type_ligne in ("arrivee", "depart", "equipe"):
            joueur = donnees.get("joueur")
            identifiant = _identifiant(joueur)
            if identifiant is None:
                continue
            if type_ligne in ("arrivee", "equipe"):
                # L'arrivée différée peut suivre la première mort du joueur.
                enregistrer(identifiant, joueur, donnees.get("equipe"))
            else:
                fiche = joueurs.pop(identifiant, None)
                if mode_declare == "attack" and fiche is not None:
                    if equipe_valide(donnees.get("equipe")):
                        fiche["equipe"] = donnees["equipe"]
                    partis.append(fiche)

        elif type_ligne == "kill":
            victime = donnees.get("victime")
            identifiant = _identifiant(victime)
            if identifiant is None:
                continue
            fiche = enregistrer(
                identifiant,
                victime,
                donnees.get("equipe_victime"),
            )
            fiche["deaths"] += 1
            tueur = donnees.get("tueur")
            identifiant_tueur = _identifiant(tueur)
            # `false` (ou tout non-objet) ne crédite aucun kill.
            if identifiant_tueur is not None:
                auteur = enregistrer(
                    identifiant_tueur,
                    tueur,
                    donnees.get("equipe_tueur"),
                )
                auteur["kills"] += 1

        elif type_ligne == "mort":
            # gf:playerKilled : n'enrichit que les joueurs déjà au roster
            # (arrivee/kill) ; cette ligne ne compte pas et ne crée personne.
            for cle in ("victime", "tueur"):
                joueur = donnees.get(cle)
                identifiant = _identifiant(joueur)
                fiche = joueurs.get(identifiant) if identifiant is not None else None
                if fiche is None:
                    continue
                nom = _nom(joueur)
                if nom:
                    fiche["nom"] = nom
                if equipe_valide(donnees.get(f"equipe_{cle}")):
                    fiche["equipe"] = donnees[f"equipe_{cle}"]

    table: list[dict[str, Any]] = []
    for fiche in [*partis, *joueurs.values()]:
        ligne_table: dict[str, Any] = {
            "nom": fiche["nom"],
            "kills": fiche["kills"],
            "deaths": fiche["deaths"],
        }
        if mode_declare in EQUIPES:
            # Ne fabrique pas d'équipe : une absence doit apparaître comme telle.
            ligne_table["team"] = fiche["equipe"]
        table.append(ligne_table)

    cle_tri = _tri_attack if mode_declare in EQUIPES else _tri_redzone
    table.sort(key=cle_tri)
    return table, mode_declare


def _reference(lignes: list[dict[str, Any]]) -> list[dict[str, Any]] | None:
    """Dernière ligne `resultats` : table de référence, dans le format du calcul.

    Les lignes gf_journal utilisent `name`/`team` ; on les ramène aux clés
    `nom`/`equipe` de la table recalculée avant comparaison.
    """
    for ligne in reversed(lignes):
        if ligne["type"] == "resultats":
            rows = ligne["donnees"].get("rows")
            if not isinstance(rows, list):
                return None
            table: list[dict[str, Any]] = []
            for row in rows:
                if not isinstance(row, dict) or not isinstance(row.get("name"), str):
                    return None
                # JSON distingue un compteur d'un booléen. Refuser les champs
                # absents avant de constituer les groupes d'ex æquo.
                for cle in ("kills", "deaths"):
                    valeur = row.get(cle)
                    if isinstance(valeur, bool) or not isinstance(valeur, int) or valeur < 0:
                        return None
                entree: dict[str, Any] = {
                    "nom": row["name"],
                    "kills": row["kills"],
                    "deaths": row["deaths"],
                }
                if "team" in row:
                    entree["team"] = row["team"]
                table.append(entree)
            return table
    return None


def _format_joueur(joueur: dict[str, Any]) -> str:
    """Représentation lisible d'une ligne de table pour les écarts."""
    equipe = f", équipe={joueur['team']}" if "team" in joueur else ""
    return (
        f"{joueur.get('nom', '?')} ({joueur.get('kills', 0)} kill(s), "
        f"{joueur.get('deaths', 0)} mort(s){equipe})"
    )


def _ordonner_homonymes(table: list[dict[str, Any]]) -> list[dict[str, Any]]:
    """Départage seulement les rangs contigus indiscernables au tri Lua."""
    def rang(joueur: dict[str, Any]) -> tuple[Any, Any, Any]:
        return joueur.get("kills"), joueur.get("deaths"), joueur.get("nom")

    resultat: list[dict[str, Any]] = []
    for _, groupe in groupby(table, key=rang):
        resultat.extend(sorted(groupe, key=lambda ligne: str(ligne.get("team"))))
    return resultat


def _comparer_strict(
    recalcule: list[dict[str, Any]], reference: list[dict[str, Any]]
) -> list[str]:
    """Comparaison stricte, dans l'ordre (utilisée en Attaque)."""
    ecarts: list[str] = []
    if len(recalcule) != len(reference):
        ecarts.append(
            f"Nombre de joueurs : recalculé {len(recalcule)}, "
            f"référence {len(reference)}"
        )
    for rang in range(max(len(recalcule), len(reference))):
        gauche = recalcule[rang] if rang < len(recalcule) else None
        droite = reference[rang] if rang < len(reference) else None
        if gauche != droite or (droite is not None and isinstance(droite.get("team"), bool)):
            ecarts.append(
                f"Rang {rang + 1} : recalculé {_format_joueur(gauche) if gauche else None}, "
                f"référence {_format_joueur(droite) if droite else None}"
            )
    return ecarts


def _groupes_redzone(
    table: list[dict[str, Any]]
) -> list[tuple[tuple[int, int], list[tuple[str, int, int]]]]:
    """Regroupe les lignes consécutives de même couple (kills, deaths).

    ranking() (`table.sort` instable) ne définit pas l'ordre interne d'un
    groupe de joueurs à kills et deaths égaux : on compare donc chaque groupe
    comme un multi-ensemble de (nom, kills, deaths), sans tenir compte de
    l'ordre des lignes à l'intérieur du groupe. L'ordre des groupes, lui, reste
    strict.
    """
    groupes: list[tuple[tuple[int, int], list[tuple[str, int, int]]]] = []
    for joueur in table:
        couple = (joueur.get("kills", 0), joueur.get("deaths", 0))
        ligne = (
            str(joueur.get("nom", "?")),
            joueur.get("kills", 0),
            joueur.get("deaths", 0),
        )
        if groupes and groupes[-1][0] == couple:
            groupes[-1][1].append(ligne)
        else:
            groupes.append((couple, [ligne]))
    return groupes


def _comparer_redzone(
    recalcule: list[dict[str, Any]], reference: list[dict[str, Any]]
) -> list[str]:
    """Compare les groupes d'égalité Redzone dans l'ordre, sans ordre interne."""
    ecarts: list[str] = []
    groupes_g = _groupes_redzone(recalcule)
    groupes_d = _groupes_redzone(reference)
    if len(groupes_g) != len(groupes_d):
        ecarts.append(
            f"Nombre de groupes d'égalité : recalculé {len(groupes_g)}, "
            f"référence {len(groupes_d)}"
        )
    for rang in range(max(len(groupes_g), len(groupes_d))):
        gauche = groupes_g[rang] if rang < len(groupes_g) else None
        droite = groupes_d[rang] if rang < len(groupes_d) else None
        if gauche is None or droite is None:
            # Un seul des deux côtés a encore un groupe à ce rang.
            present = gauche or droite
            if present is not None:
                table = "référence" if gauche is None else "recalcul"
                ecarts.append(
                    f"Groupe {rang + 1} : présent seulement dans {table} "
                    f"(kills={present[0][0]}, deaths={present[0][1]})"
                )
            continue
        couple_g, lignes_g = gauche
        couple_d, lignes_d = droite
        if couple_g != couple_d:
            ecarts.append(
                f"Groupe {rang + 1} : recalculé kills={couple_g[0]}, "
                f"deaths={couple_g[1]}, référence kills={couple_d[0]}, "
                f"deaths={couple_d[1]}"
            )
            continue
        if sorted(lignes_g) != sorted(lignes_d):
            ecarts.append(
                f"Groupe {rang + 1} (kills={couple_g[0]}, deaths={couple_g[1]}) : "
                f"recalculé {sorted(lignes_g)}, référence {sorted(lignes_d)}"
            )
    return ecarts


def comparer(
    recalcule: list[dict[str, Any]],
    reference: list[dict[str, Any]],
    mode: str | None = None,
) -> list[str]:
    """Renvoie la liste des écarts entre les deux tables.

    En Attaque et Domination, seuls les homonymes de même score peuvent
    permuter dans leur groupe, sans changer l'effectif par équipe. En Redzone, les
    joueurs à kills ET deaths égaux forment un groupe dont l'ordre interne est
    libre (ranking() utilise un tri instable) : on compare les groupes dans
    l'ordre et les multi-ensembles de joueurs dans chaque groupe.
    """
    if mode == "redzone":
        return _comparer_redzone(recalcule, reference)
    if mode in EQUIPES:
        return _comparer_strict(_ordonner_homonymes(recalcule), _ordonner_homonymes(reference))
    return _comparer_strict(recalcule, reference)


def _afficher_table(titre: str, table: list[dict[str, Any]]) -> None:
    """Affiche une table sobre : nom, kills, morts (et équipe en Attaque)."""
    print(titre)
    if not table:
        print("  (vide)")
        return
    for rang, joueur in enumerate(table, start=1):
        equipe = f"  équipe={joueur['team']}" if "team" in joueur else ""
        print(
            f"  {rang}. {joueur.get('nom', '?')} : "
            f"{joueur.get('kills', 0)} kill(s), "
            f"{joueur.get('deaths', 0)} mort(s){equipe}"
        )


def main(argv: list[str] | None = None) -> int:
    """Point d'entrée : lit le journal, recalcule, compare et affiche."""
    analyseur = argparse.ArgumentParser(
        description=__doc__.split("\n\n")[0],
        epilog="Codes de sortie : 0 identique, 1 écart, 2 données illisibles.",
    )
    analyseur.add_argument(
        "fichier",
        nargs="?",
        default="-",
        help="journal JSON lines (défaut : entrée standard)",
    )
    analyseur.add_argument(
        "--match", metavar="ID", help="identifiant du match à vérifier"
    )
    args = analyseur.parse_args(argv)

    try:
        lignes = charger_lignes(args.fichier)
        identifiant, selection = choisir_match(lignes, args.match)
    except (OSError, ValueError) as erreur:
        print(f"Journal illisible : {erreur}", file=sys.stderr)
        return SORTIE_ILLISIBLE

    try:
        table, mode = recalculer(selection)
    except (KeyError, TypeError) as erreur:
        print(f"Recalcul impossible : {erreur}", file=sys.stderr)
        return SORTIE_ILLISIBLE

    reference = _reference(selection)
    if reference is None:
        print(
            f"Match {identifiant} : aucune ligne resultats exploitable.",
            file=sys.stderr,
        )
        return SORTIE_ILLISIBLE

    print(f"Match {identifiant} (mode {mode or 'inconnu'})")
    _afficher_table("Classement recalculé :", table)
    _afficher_table("Classement de référence :", reference)
    ecarts = comparer(table, reference, mode)
    if ecarts:
        print("Écarts :")
        for ecart in ecarts:
            print(f"  - {ecart}")
        return SORTIE_ECART
    if mode == "redzone":
        print(
            "Écarts : aucun (classements identiques, ordre des groupes "
            "d'égalité compris)."
        )
    else:
        print("Écarts : aucun (classements identiques, ordre compris).")
    return SORTIE_IDENTIQUE


if __name__ == "__main__":
    sys.exit(main())
