#!/usr/bin/env bash
# =============================================================================
#  Sauvegarde de la production : base MariaDB (personnages compris), données
#  txAdmin, maps et données de jeu (ancien fichier des personnages, photos des
#  menus, véhicules) et état du bot Discord quand il est actif.
#
#  Usage : bash scripts/sauvegarder.sh [dossier_de_destination]
#          (défaut : backups/, ignoré par Git)
#          bash scripts/sauvegarder.sh --help
#
#  À lancer sur le VPS, depuis la racine du dépôt, avec la pile de production
#  démarrée. Seule une sauvegarde validée est publiée sous son horodatage.
#
#  Options par variables d'environnement (toutes facultatives) :
#    AGE_RECIPIENT   destinataire age ; chiffre chaque archive en .age
#    RCLONE_REMOTE   destination rclone ; copie le dossier après sauvegarde
#    AGE_IDENTITY    identité age (utile pour la restauration, pas ici)
#
#  Conservation : 14 sauvegardes quotidiennes (la plus récente de chaque jour)
#  et 4 sauvegardes hebdomadaires, plus les derniers lots avec Discord ou txAdmin.
#
#  Restauration : docs/runbooks/restauration.md et scripts/restaurer.sh.
# =============================================================================
set -euo pipefail

cd "$(dirname "$0")/.." || exit 1

usage() {
  cat <<'EOF'
Sauvegarde de la production SOL

Usage :
  bash scripts/sauvegarder.sh [dossier_de_destination]
  bash scripts/sauvegarder.sh --help

Sans argument, les archives vont dans backups/<horodatage>/. Un argument
remplace la racine : <dossier_de_destination>/<horodatage>/.

Variables facultatives :
  AGE_RECIPIENT   destinataire age (age1…). Si défini, chaque archive est
                  chiffrée en <nom>.age et la version en clair est supprimée.
  RCLONE_REMOTE   destination rclone (ex. s3:sol/backups). Le dossier
                  horodaté y est copié après création du manifeste.
  AGE_IDENTITY    identité age, utilisée par scripts/restaurer.sh.

Contenu :
  base.sql.gz     dump MariaDB (mariadb-dump, cohérent, routines, triggers)
  txdata.tar.gz   /opt/fivem/txData, sauf volume vierge avec TXADMIN=false
  maps.tar.gz     gf_maps/data
  jeu.tar.gz      gf_lobby/data, gf_thumbs/thumbs, gf_vehicles/custom, gf_journal/reprise
  discordbot.tar.gz  état du bot si le service tourne
  format-sol-v2     liste des familles attendues
  manifeste.sha256  empreintes SHA256 des archives finales et du format

Conservation : 14 quotidiennes + 4 hebdomadaires. Une sauvegarde plus ancienne
est conservée si elle est la plus récente de sa journée dans les 14 derniers
jours distincts, ou la plus récente de sa semaine ISO dans les 4 dernières.
Les derniers lots contenant Discord ou txAdmin sont toujours conservés.
Même si le bot repart à zéro, le dernier état Discord renseigné est gardé.

Le script exige .env (présence seulement, contenu jamais lu) et la pile de
production démarrée, Python 3.10+, scripts/archives_sol.py et flock.
Les archives historiques sont conservées hors de la rétention automatique.
EOF
}

case "${1:-}" in
  --help|-h) usage; exit 0 ;;
  --*) echo "Option inconnue : $1 (essaie --help)" >&2; exit 2 ;;
esac

if [ ! -f .env ]; then
  echo "ERREUR : .env absent. Copie .env.example en .env et renseigne-le." >&2
  exit 1
fi
if [ ! -f docker-compose.prod.yml ]; then
  echo "ERREUR : docker-compose.prod.yml absent (mauvaise racine de dépôt ?)." >&2
  exit 1
fi

[ "$#" -le 1 ] || { echo "Une seule destination est acceptée." >&2; exit 2; }
umask 077
racine_destination="${1:-backups}"
mkdir -p -- backups "$racine_destination"
exec 9>backups/.sauvegarde.lock
if ! flock -n 9; then
  echo "Sauvegarde déjà en cours ou verrou flock indisponible." >&2
  exit 1
fi

horodatage="$(date +%Y%m%d-%H%M%S)"
[[ "$horodatage" =~ ^[0-9]{8}-[0-9]{6}$ ]] || exit 1
destination="$racine_destination/$horodatage"
if [ -e "$destination" ] || [ -L "$destination" ]; then
  echo "Destination déjà utilisée : $destination." >&2
  exit 1
fi

# Même système de fichiers que la destination pour une publication par renommage.
travail="$(mktemp -d -- "$racine_destination/.sauvegarde.XXXXXXXX")"
nettoyer() {
  if [ -n "$travail" ]; then rm -rf -- "$travail"; fi
}
trap nettoyer EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

compose=(-f docker-compose.yml -f docker-compose.prod.yml)
echo "Sauvegarde vers $destination"
# Photographier la reprise avant le dump. Un lot validé entre les deux
# est reconnu au rejeu par sa clé SQL. Les anciennes images n'ont pas ce volume.
echo " - données de jeu, photos, véhicules et reprise du journal"
docker compose "${compose[@]}" exec -T fxserver sh -ec '
  cd "/opt/fivem/server-data/resources/[sol]"
  set -- gf_lobby/data gf_thumbs/thumbs gf_vehicles/custom
  if [ -d gf_journal/reprise ]; then set -- "$@" gf_journal/reprise; fi
  exec tar -czf - "$@"
' > "$travail/jeu.tar.gz"

echo " - base MariaDB"
docker compose "${compose[@]}" exec -T mariadb sh -ec '
  if [ -s /run/secrets/db_root_password ]; then
    MYSQL_PWD="$(cat /run/secrets/db_root_password)"
  elif [ -n "${MARIADB_ROOT_PASSWORD:-}" ]; then
    MYSQL_PWD="$MARIADB_ROOT_PASSWORD"
  else
    echo "Mot de passe root MariaDB introuvable." >&2
    exit 1
  fi
  export MYSQL_PWD
  exec mariadb-dump --single-transaction --quick --routines --triggers --comments --dump-date \
    -uroot -- "$MARIADB_DATABASE"
' > "$travail/base.sql"
python3 scripts/archives_sol.py sql "$travail/base.sql"
gzip -9 -- "$travail/base.sql"

options=()
# Le conteneur connaît la configuration effective. Même désactivé, le panneau
# peut avoir conservé des comptes administrateur issus d'un déploiement passé.
txadmin="$(docker compose "${compose[@]}" exec -T fxserver sh -ec '
  if [ "${TXADMIN:-true}" = false ]; then
    cd /opt/fivem/txData
    entree="$(find . ! -type d -print -quit)"
    if [ -z "$entree" ]; then echo non; exit 0; fi
  fi
  echo oui
')"
case "$txadmin" in
  oui)
    echo " - données txAdmin"
    docker compose "${compose[@]}" exec -T fxserver \
      tar -czf - -C /opt/fivem/txData . > "$travail/txdata.tar.gz" ;;
  non)
    echo " - txAdmin désactivé et volume vierge"
    options+=(--sans-txadmin) ;;
  *) echo "État txAdmin illisible." >&2; exit 1 ;;
esac

echo " - maps de l'éditeur"
docker compose "${compose[@]}" exec -T fxserver \
  tar -czf - -C "/opt/fivem/server-data/resources/[sol]/gf_maps/data" . > "$travail/maps.tar.gz"

bot="$(docker compose "${compose[@]}" --profile discord ps --status running -q discord-bot)"
if [ -n "$bot" ]; then
  # Une seule lecture de l'état publié par renommage atomique. Le bot actuel
  # le valide lui-même. Les anciennes images masquaient les erreurs de lecture.
  echo " - état Discord"
  docker compose "${compose[@]}" --profile discord exec -T discord-bot node -e '
    const fs = require("node:fs");
    const stockage = require("./src/lib/stockage");
    const dossier = process.env.DATA_DIR || "/app/data";
    const fichier = require("node:path").join(dossier, "etat.json");
    if (typeof stockage.ouvrir === "function") {
      process.stdout.write(JSON.stringify(stockage.ouvrir(fichier).donnees));
    } else {
      try {
        process.stdout.write(fs.readFileSync(fichier));
      } catch (erreur) {
        if (erreur.code !== "ENOENT" || fs.readdirSync(dossier).some(
          (nom) => nom === "etat.json" || nom.startsWith("etat.json.")
        )) throw erreur;
        process.stdout.write(JSON.stringify({compteur: 0, giveaways: []}));
      }
    }
  ' > "$travail/etat.json"
  tar -czf "$travail/discordbot.tar.gz" -C "$travail" etat.json
  rm -- "$travail/etat.json"
  options+=(--bot)
fi

controle="$(python3 scripts/archives_sol.py sceller "$travail" "${options[@]}")"
trace="$racine_destination/.controle-age-$horodatage"
modele_controle='^[0-9a-f]{64}( discord=(oui|non))?$'
if [ -n "${AGE_RECIPIENT:-}" ] && { [ -e "$trace" ] || [ -L "$trace" ] || [[ ! "$controle" =~ $modele_controle ]]; }; then
  echo "Publication refusée, contrôle du lot chiffré indisponible ou déjà présent." >&2
  exit 1
fi
mv -T -n -- "$travail" "$destination"
[ ! -d "$travail" ] || { echo "Publication refusée, destination déjà présente." >&2; exit 1; }
travail=""
if [ -n "${AGE_RECIPIENT:-}" ]; then
  # La clé privée reste hors du serveur. Le contrôle du clair est lié au
  # manifeste local, à l'écart de la copie exportée, une fois le lot publié.
  (set -o noclobber; printf '%s\n' "$controle" > "$trace")
fi

if [ -n "${RCLONE_REMOTE:-}" ]; then
  echo " - copie hors site avec rclone"
  rclone copy "$destination" "$RCLONE_REMOTE/$horodatage"
fi

python3 scripts/archives_sol.py retention "$racine_destination"
echo "Terminé : $(du -sh -- "$destination" | cut -f1) dans $destination"
