#!/usr/bin/env bash
# Exécuté dans le conteneur outils du runbook, serveur et bot arrêtés.
set -euo pipefail

if [ "$#" -lt 2 ] || [ "$#" -gt 3 ] ||
   { [ "$#" -eq 3 ] && [ "$3" != --remplacer ] && [ "$3" != --verifier ]; }; then
  echo "Usage : bash recopier-volumes.sh <extraction> <volumes> [--verifier | --remplacer]" >&2
  exit 2
fi
source_sol="$(realpath -e -- "$1")"
volumes="$(realpath -e -- "$2")"
if [ "$volumes" = / ] || [ "$source_sol" = / ] ||
   [[ "$volumes/" == "$source_sol/"* || "$source_sol/" == "$volumes/"* ]]; then
  echo "L'extraction et les volumes doivent être disjoints." >&2
  exit 1
fi

# Calculer les chemins depuis les données présentes, sans jamais ouvrir
# un nom fourni par le fichier de contrôle. Les fichiers ajoutés par le
# runbook à la racine (Compose et journaux d'essai) restent hors du calcul.
inventorier() (
  cd -- "$source_sol" || exit 1
  local racines=(base.sql maps) famille
  for famille in jeu discordbot txdata sans-txadmin; do
    if [ -e "$famille" ] || [ -L "$famille" ]; then racines+=("$famille"); fi
  done
  export LC_ALL=C
  find "${racines[@]}" -type d -print | sort || exit 1
  find "${racines[@]}" -type f -print0 | sort -z | xargs -0 -r sha256sum --
)
inventaire="$source_sol/inventaire-sol"
if [ ! -f "$inventaire" ] || [ -L "$inventaire" ] || [ ! -s "$source_sol/base.sql" ] ||
   ! inventorier | diff -q -- "$inventaire" -; then
  echo "Extraction incomplète ou modifiée. Refaire l'extraction avant la recopie." >&2
  exit 1
fi

sources=(txdata maps)
cibles=(txdata maps)
if [ -f "$source_sol/sans-txadmin" ] && [ ! -L "$source_sol/sans-txadmin" ]; then
  if [ -e "$source_sol/txdata" ] || [ -L "$source_sol/txdata" ]; then
    echo "Extraction txAdmin contradictoire." >&2
    exit 1
  fi
  sources=(maps)
  cibles=(maps)
fi
if [ -d "$source_sol/jeu" ]; then
  sources+=(jeu/gf_lobby/data jeu/gf_thumbs/thumbs jeu/gf_vehicles/custom)
  cibles+=(characters thumbs vehicles)
fi
if [ -e "$source_sol/jeu/gf_journal/reprise" ] || [ -L "$source_sol/jeu/gf_journal/reprise" ]; then
  sources+=(jeu/gf_journal/reprise)
  cibles+=(journal)
fi
if [ -d "$source_sol/discordbot" ]; then
  sources+=(discordbot)
  cibles+=(discordbot)
fi

# Tous les montages et toutes les sources sont contrôlés avant la première
# écriture. Un volume facultatif absent de la sauvegarde n'est jamais vidé.
for i in "${!sources[@]}"; do
  origine="$source_sol/${sources[i]}"
  volume="$volumes/${cibles[i]}"
  if [ ! -d "$origine" ] || [ "$(realpath -e -- "$origine")" != "$origine" ] ||
     [ ! -d "$volume" ] || [ "$(realpath -e -- "$volume")" != "$volume" ] ||
     ! mountpoint -q -- "$volume"; then
    echo "Source ou montage invalide : ${cibles[i]}." >&2
    exit 1
  fi
  special="$(find "$origine" ! -type f ! -type d -print -quit)"
  if [ "${cibles[i]}" = txdata ]; then
    donnees="$(find "$origine" -type f -size +0c -print -quit)"
    [ -n "$donnees" ] || { echo "Aucune donnée txAdmin à recopier." >&2; exit 1; }
  fi
  if [ -n "$special" ] ||
     { [ "${cibles[i]}" = maps ] && [ ! -s "$origine/maps.json" ]; } ||
     { [ "${cibles[i]}" = discordbot ] && [ ! -s "$origine/etat.json" ]; }; then
    echo "Fichier absent ou non ordinaire dans ${sources[i]}." >&2
    exit 1
  fi
  entree="$(find "$volume" -mindepth 1 -maxdepth 1 -print -quit)"
  if [ -n "$entree" ] && [ "$#" -eq 2 ]; then
    echo "Volume non vide : ${cibles[i]}." >&2
    exit 1
  fi
done

if [ "${3:-}" = --verifier ]; then
  echo "Sources et volumes vérifiés, aucune écriture."
  exit 0
fi

for i in "${!sources[@]}"; do
  origine="$source_sol/${sources[i]}"
  volume="$volumes/${cibles[i]}"
  uid=10001
  if [ "${cibles[i]}" = discordbot ]; then uid=1000; fi
  if [ "${3:-}" = --remplacer ]; then
    find "$volume" -mindepth 1 -maxdepth 1 -exec rm -rf -- {} +
  fi
  cp -a -- "$origine/." "$volume/"
  chown -R "$uid:$uid" "$volume"
  diff -qr -- "$origine" "$volume"
  erreur="$(find "$volume" \( ! -uid "$uid" -o ! -gid "$uid" \) -print -quit)"
  if [ -n "$erreur" ]; then
    echo "Propriétaire incorrect dans ${cibles[i]}." >&2
    exit 1
  fi
  echo "Copie vérifiée : ${cibles[i]} ($uid:$uid)."
done
