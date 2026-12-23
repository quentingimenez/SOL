#!/usr/bin/env bash
# Contrôle et extraction hors production, sans accès à Docker.
set -euo pipefail

cd "$(dirname "$0")/.." || exit 1
case "${1:-}" in
  --help|-h)
    cat <<'EOF'
Restauration d'une sauvegarde SOL

Usage :
  bash scripts/restaurer.sh --verifier [--txadmin-desactive] <dossier-archives>
  bash scripts/restaurer.sh [--oui] [--force] [--destination <dir>] [--txadmin-desactive] <dossier-archives>

  --verifier            Vérifie le manifeste et les archives sans les installer.
  --destination <dir>   Dossier d'extraction (défaut restauration/<nom>).
  --force               Autorise le remplacement après extraction réussie.
  --txadmin-desactive   Ancien lot avec txAdmin désactivé et archive sans
                        fichier. Préserve intégralement le volume cible.
  --oui                 Confirme l'extraction sans terminal interactif.
  --help                Affiche cette aide.

Le contrôle exige Python 3.10+ et scripts/archives_sol.py. Les fichiers chiffrés
exigent également age et AGE_IDENTITY. Une sauvegarde récente contient le dump
MariaDB, les maps, le jeu et, si le bot tournait, son état Discord. Elle inclut
txAdmin sauf si le panneau était désactivé avec un volume vierge.
Les anciennes archives sans manifeste restent lisibles avec un avertissement.

Les deux dossiers doivent être distincts et non imbriqués. Aucun volume de
production n'est monté. Vérifie ensuite les données sur la pile jetable
sol-restore décrite dans docs/runbooks/restauration.md.
EOF
    exit 0 ;;
esac

exec python3 scripts/archives_sol.py restaurer "$@"
