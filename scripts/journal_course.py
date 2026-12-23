"""Lecture ordonnée des confirmations dans des instantanés du journal serveur."""

from __future__ import annotations

import re
from collections import deque
from collections.abc import Iterator
from itertools import chain

HORODATAGE = re.compile(r"(?:[^|]*\|\s*)?(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d)(?:\.(\d{1,9}))?Z(?:\s|$)")


def _cle(ligne: str) -> tuple[str, str]:
    """Horodatage UTC à la nanoseconde et texte sans le préfixe de Compose."""
    horodatage = HORODATAGE.match(ligne)
    if not horodatage:
        return "", ligne
    instant = horodatage[1] + (horodatage[2] or "").ljust(9, "0")
    return instant, ligne[horodatage.end():]


def _chevauchement(avant: list[tuple[str, str]], apres: list[tuple[str, str]]) -> tuple[int, int]:
    """Bornes de la première occurrence du plus long suffixe conservé de l'ancien journal."""
    if apres[:len(avant)] == avant:
        return 0, len(avant)
    if not apres:
        return 0, 0
    # Une rotation ou un en-tête variable peut déplacer les dernières lignes
    # déjà lues. Chercher à rebours (KMP) en temps linéaire, y compris si une
    # nouvelle confirmation est identique à celles qu'on a déjà consommées.
    motif = avant[::-1]
    prefixe = [0] * len(motif)
    longueur = 0
    for i in range(1, len(motif)):
        while longueur and motif[i] != motif[longueur]:
            longueur = prefixe[longueur - 1]
        if motif[i] == motif[longueur]:
            longueur += 1
        prefixe[i] = longueur
    longueur = meilleur = debut = 0
    for i, ligne in enumerate(reversed(apres)):
        while longueur and ligne != motif[longueur]:
            longueur = prefixe[longueur - 1]
        if ligne == motif[longueur]:
            longueur += 1
            if longueur >= meilleur:
                meilleur = longueur
                debut = len(apres) - i - 1
            if longueur == len(motif):
                longueur = prefixe[longueur - 1]
    return debut, debut + meilleur


class JournalCourse:
    """Les erreurs restent visibles toute la course. Une confirmation ne sert qu'une fois."""

    def __init__(self, initial: list[str]) -> None:
        self._dernier = [_cle(ligne) for ligne in initial]
        self._vues = set(self._dernier)
        self._plus_recent = max((instant for instant, _ in self._vues), default="")
        self._avant_commande = self._plus_recent
        self._derniere_ligne = self._dernier[-1] if self._dernier else ("", "")
        self.historique: list[str] = []
        self._attente: deque[str] = deque()

    def actualiser(self, lignes: list[str]) -> None:
        # Compose peut modifier le préfixe et le nombre de décimales d'un
        # même instant. Seuls les diagnostics conservent les lignes brutes.
        cles = [_cle(ligne) for ligne in lignes]
        # Une lecture limitée au début du même journal ne déplace pas le
        # curseur. Le retour des lignes manquantes ne prouve aucun ajout.
        if len(cles) < len(self._dernier) and cles == self._dernier[:len(cles)]:
            return
        debut, fin = _chevauchement(self._dernier, cles)
        nouvelles = set()
        for i in chain(range(debut), range(fin, len(lignes))):
            ligne = lignes[i]
            cle = cles[i]
            instant = cle[0]
            # Après une lecture tronquée ou vide, le journal peut réafficher
            # d'anciennes lignes. Sans horodatage, seule une ligne ajoutée
            # après la partie conservée prouve une nouvelle occurrence.
            if instant and cle in nouvelles:
                continue
            if cle in self._vues and (instant or not fin or i < debut):
                continue
            nouvelles.add(cle)
            self.historique.append(ligne)
            self._plus_recent = max(self._plus_recent, instant)
            # La dernière ligne déjà présente avant la commande a pu être
            # complétée sur place. Si elle reste visible avant la nouvelle
            # (fin > 0), il s'agit bien de deux lignes au même instant.
            if (not fin and instant and instant == self._derniere_ligne[0]
                    and cle[1].startswith(self._derniere_ligne[1])):
                continue
            # Une erreur observée en retard reste dans l'historique, mais
            # une ancienne confirmation ne peut pas valider la commande.
            if i >= fin and (not instant or instant >= self._avant_commande):
                self._attente.append(ligne)
        self._vues.update(nouvelles)
        self._dernier = cles

    def avant_commande(self, lignes: list[str]) -> None:
        self.actualiser(lignes)
        self._avant_commande = self._plus_recent
        self._derniere_ligne = self._dernier[-1] if self._dernier else ("", "")
        self._attente.clear()

    def suivantes(self, lignes: list[str]) -> Iterator[str]:
        self.actualiser(lignes)
        while self._attente:
            yield self._attente.popleft()
