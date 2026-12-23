#!/usr/bin/env bash
# Comparer la production à l'essai isolé, sans modifier la pile ni afficher
# le modèle Compose qui peut contenir des valeurs confidentielles.
set -euo pipefail

cd "$(dirname "$0")/.." || exit 1
if [ "$#" -lt 3 ] || [ "$#" -gt 4 ] ||
   { [ "$#" -eq 4 ] && [ "$4" != --demarree ]; }; then
  echo "Usage : bash scripts/verifier-cible-reprise.sh <digest> <base> <compte> [--demarree]" >&2
  exit 2
fi
image="$1"
base="$2"
compte="$3"
[[ "$image" =~ ^[^[:space:]@]+@sha256:[0-9a-f]{64}$ ]] ||
  { echo "Le digest de l'essai est obligatoire." >&2; exit 1; }

prod() {
  docker compose -f docker-compose.yml -f docker-compose.prod.yml "$@"
}

# config --images fxserver inclut les images des dépendances du service.
prod config --format json | python3 -c '
import json, sys
services = json.load(sys.stdin)["services"]
image, base, compte = sys.argv[1:]
if services["fxserver"]["image"] != image:
    sys.exit("Le digest prévu en production diffère du digest testé.")
if services["fxserver"]["environment"].get("DB_HOST") != "mariadb":
    sys.exit("FXServer doit utiliser le service MariaDB de cette pile.")
for nom in ("mariadb", "fxserver"):
    env = services[nom]["environment"]
    if env.get("MARIADB_DATABASE") != base or env.get("MARIADB_USER") != compte:
        sys.exit(f"Base ou compte non conforme dans {nom}.")
' "$image" "$base" "$compte"

# Un conteneur lancé avant une modification de .env peut viser une autre base.
prod exec -T mariadb sh -ec '
  test "$MARIADB_DATABASE" = "$1"
  test "$MARIADB_USER" = "$2"
' sh "$base" "$compte" || { echo "MariaDB ne correspond pas à la base et au compte testés." >&2; exit 1; }

if [ "${4:-}" = --demarree ]; then
  conteneur="$(prod ps -q fxserver)"
  [ -n "$conteneur" ] || { echo "FXServer absent." >&2; exit 1; }
  configuree="$(docker inspect --type container --format '{{.Config.Image}}' "$conteneur")"
  actuelle="$(docker inspect --type container --format '{{.Image}}' "$conteneur")"
  attendue="$(docker image inspect --format '{{.Id}}' "$image")"
  if [ "$configuree" != "$image" ] || [ -z "$attendue" ] || [ "$actuelle" != "$attendue" ]; then
    echo "FXServer ne tourne pas avec le digest testé." >&2
    exit 1
  fi
fi
echo "Cible de production conforme à l'essai."
