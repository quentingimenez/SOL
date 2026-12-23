#!/usr/bin/env bash
# =============================================================================
#  Vérification des erreurs de script dans un journal FXServer.
#
#  Usage :
#    bash scripts/verifier-journal-serveur.sh [--exiger-db] <journal>
#
#  Le script cherche les quatre motifs d'erreur de script les plus courants
#  (`SCRIPT ERROR`, `Error loading script`, `Couldn't start resource` et
#  `Failed to load script`) et affiche chaque ligne fautive avec trois lignes
#  de contexte et son numéro de ligne. Les erreurs de gf_db sont bloquantes.
#  --exiger-db exige aussi la confirmation du schéma après le dernier démarrage.
#
#  Code de sortie :
#    0 aucune erreur de script dans le journal ;
#    1 au moins une erreur de script (lignes fautives affichées) ;
#    2 argument manquant, fichier absent ou fichier vide.
#
#  Le compteur ne retient que les lignes fautives, jamais les lignes de
#  contexte ajoutées par grep -A3.
# =============================================================================
set -euo pipefail

exiger_db=0
if [ "${1:-}" = --exiger-db ]; then
  exiger_db=1
  shift
fi
if [ "$#" -ne 1 ] || [ -z "${1:-}" ]; then
  echo "Usage : bash scripts/verifier-journal-serveur.sh [--exiger-db] <journal>" >&2
  echo "Un chemin de journal est obligatoire." >&2
  exit 2
fi

journal="$1"

if [ ! -f "$journal" ]; then
  echo "Journal introuvable : $journal" >&2
  exit 2
fi

if [ ! -s "$journal" ]; then
  echo "Journal vide : $journal" >&2
  exit 2
fi

motif='SCRIPT ERROR|Error loading script|Couldn.t start resource|Failed to load script|\[gf_db\][[:space:]]+ERREUR'

# Une absence de correspondance donne 1. Une erreur de lecture reste bloquante.
nombre="$(grep -cE -- "$motif" "$journal")" || [ "$?" -eq 1 ] || exit 2

if [ "$nombre" -eq 0 ]; then
  if [ "$exiger_db" -eq 1 ] && ! awk '
    /(Started|Stopping|Stopped) resource gf_db([^[:alnum:]_]|$)/ { pret = 0 }
    /\[gf_db\][[:space:]]+schéma à jour \(version [1-9][0-9]*\)/ { pret = 1 }
    END { exit !pret }
  ' < "$journal"; then
    echo "gf_db : aucun schéma à jour confirmé au dernier démarrage." >&2
    exit 1
  fi
  echo "Aucune erreur de script dans $journal"
  exit 0
fi

# -n numérote les lignes, -A3 ajoute trois lignes de contexte après chaque
# correspondance, -- garde le chemin safe s'il commence par un tiret.
grep -nE -A3 -- "$motif" "$journal" || true

echo "$nombre erreur(s) de script dans $journal"
exit 1
