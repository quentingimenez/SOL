#!/usr/bin/env bash
# Déploiement SOL par digest immuable. Les contrôles et les retours utilisent
# les mêmes références et le même registre SQL que le serveur de jeu.
set -euo pipefail

cd "$(dirname "$0")/.." || exit 1
readonly FICHIERS_COMPOSE=(-f docker-compose.yml -f docker-compose.prod.yml)
readonly ETAT_IMAGE="backups/.image-precedente"
readonly URL_SANTE="${HEALTH_URL:-http://127.0.0.1:30120/dynamic.json}"
readonly URL_BASE="${GF_DB_HEALTH_URL:-${URL_SANTE%/*}/gf_db/sante}"

usage() {
  cat <<'EOF'
Déploiement d'une image SOL par digest

Usage :
  bash scripts/deployer.sh [--dry-run | --force] [--image-ref <ref>] [--image-secours <ref>]
  bash scripts/deployer.sh [--dry-run | --force] --rollback

  --dry-run          Affiche le plan, sans accès réseau ni écriture (défaut).
  --force            Exécute réellement le déploiement.
  --image-ref        Digest à déployer (sinon variable IMAGE_REF).
  --image-secours    Digest de repli testé sur le schéma cible, indispensable
                     si une migration rend l'ancienne image incompatible.
  --rollback         Redéploie le digest de backups/.image-precedente.
  --help             Affiche cette aide.

Le format est <dépôt>@sha256:<64 hexadécimaux>. Avec --force, Docker Compose,
Python 3.10+, scripts/schema_image.py et flock sont requis. Le script contrôle
l'image, son registre de migrations et le schéma en base, puis HTTP, Docker et
gf_db. Après succès, seule la ligne IMAGE_REF de .env est mise à jour.
EOF
}

die_usage() {
  echo "$* (essaie --help)" >&2
  exit 2
}

erreur() {
  echo "$*" >&2
  exit 1
}

FORCER=0
ROLLBACK=0
reference_prevue="${IMAGE_REF:-}"
IMAGE_REF=""
IMAGE_SECOURS=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    --dry-run) FORCER=0 ;;
    --force) FORCER=1 ;;
    --rollback) ROLLBACK=1 ;;
    --image-ref|--image-secours)
      [ -n "${2:-}" ] || die_usage "$1 attend une valeur."
      if [ "$1" = --image-ref ]; then IMAGE_REF="$2"; else IMAGE_SECOURS="$2"; fi
      shift ;;
    --help|-h) usage; exit 0 ;;
    *) die_usage "Argument inattendu : $1" ;;
  esac
  shift
done

if [ "$ROLLBACK" -eq 1 ]; then
  [ -z "$IMAGE_REF" ] || die_usage "--rollback et --image-ref sont incompatibles."
  [ -z "$IMAGE_SECOURS" ] || die_usage "--rollback et --image-secours sont incompatibles."
else
  IMAGE_REF="${IMAGE_REF:-$reference_prevue}"
fi

if [ "$FORCER" -eq 1 ]; then
  umask 077
  mkdir -p backups
  exec 9>backups/.deploiement.lock
  flock -n 9 || erreur "Déploiement en cours ou verrou flock indisponible."
fi

memorisee=""
if [ "$FORCER" -eq 1 ] || [ "$ROLLBACK" -eq 1 ]; then
  if [ -L "$ETAT_IMAGE" ] || { [ -e "$ETAT_IMAGE" ] && [ ! -f "$ETAT_IMAGE" ]; }; then
    erreur "Le digest de secours doit être un fichier ordinaire."
  fi
  if [ -f "$ETAT_IMAGE" ]; then memorisee="$(cat "$ETAT_IMAGE")"; fi
fi

if [ "$ROLLBACK" -eq 1 ]; then
  [ -n "$memorisee" ] || erreur "Aucune image de secours mémorisée dans $ETAT_IMAGE."
  IMAGE_REF="$memorisee"
fi

verifier_reference() {
  local segment='[a-z0-9]+([._-]+[a-z0-9]+)*'
  local modele="^$segment(:[0-9]+)?(/$segment)*@sha256:[0-9a-f]{64}$"
  [[ "$1" =~ $modele ]] || erreur "Image refusée, format exigé : <dépôt>@sha256:<64 hex>."
}

verifier_depot_retour() {
  # Ne jamais sourcer .env. Seule la référence littérale du service est lue.
  local configuree ref
  configuree="$(awk '
    sub(/^[[:blank:]]*(export[[:blank:]]+)?IMAGE_REF[[:blank:]]*=[[:blank:]]*/, "") {
      sub(/[[:blank:]]+#.*/, "")
      sub(/[[:space:]]+$/, "")
      if (/^".*"$/ || /^\047.*\047$/) $0 = substr($0, 2, length($0) - 2)
      print
    }
  ' .env)" || erreur "Impossible de lire la référence prévue."
  [ -n "$reference_prevue$configuree$precedente" ] ||
    erreur "Retour refusé faute de dépôt confirmé. Renseigne IMAGE_REF."
  for ref in "$reference_prevue" "$configuree"; do
    [ -n "$ref" ] || continue
    verifier_reference "$ref"
    [ "${ref%@*}" = "${IMAGE_REF%@*}" ] || erreur "Le secours mémorisé vient d'un autre dépôt."
  done
}

compose() {
  docker compose "${FICHIERS_COMPOSE[@]}" "$@"
}

id_conteneur() {
  # ps réussi et vide signifie absent. Une erreur Docker interrompt l'opération.
  local id
  id="$(compose ps --all -q "$1")" || return 1
  [[ "$id" != *$'\n'* ]] || return 1
  printf '%s\n' "$id"
}

id_image() {
  local id
  id="$(docker image inspect --format '{{.Id}}' "$1")" || return 1
  [[ "$id" =~ ^sha256:[0-9a-f]{64}$ ]] || return 1
  printf '%s\n' "$id"
}

image_courante() {
  local conteneur id digests ref configuree courante="" ambigu=0
  conteneur="$(id_conteneur fxserver)" || return 1
  [ -n "$conteneur" ] || return 0
  id="$(docker inspect --type container --format '{{.Image}}' "$conteneur")" || return 1
  [[ "$id" =~ ^sha256:[0-9a-f]{64}$ ]] || return 1
  configuree="$(docker inspect --type container --format '{{.Config.Image}}' "$conteneur")" || return 1
  digests="$(docker image inspect --format '{{range .RepoDigests}}{{println .}}{{end}}' "$id")" || return 1
  while IFS= read -r ref; do
    [ "${ref%@*}" = "${IMAGE_REF%@*}" ] || continue
    verifier_reference "$ref"
    # Un même ID peut être publié sous plusieurs digests. Seule une référence
    # configurée par digest et confirmée par l'image permet de les départager.
    if [ "$ref" = "$configuree" ]; then
      courante="$ref"
      ambigu=0
      break
    fi
    if [ -n "$courante" ] && [ "$courante" != "$ref" ]; then ambigu=1; fi
    courante="$ref"
  done <<< "$digests"
  [ -n "$courante" ] && [ "$ambigu" -eq 0 ] || return 1
  [ "$(id_image "$courante")" = "$id" ] || return 1
  printf '%s\n' "$courante"
}

telecharger() {
  local image="$1"
  if command -v cosign >/dev/null 2>&1 && [ -n "${COSIGN_PUBLIC_KEY:-}" ]; then
    cosign verify --key "$COSIGN_PUBLIC_KEY" "$image" >/dev/null || return 1
  elif command -v cosign >/dev/null 2>&1 && [ -n "${COSIGN_CERTIFICATE_IDENTITY:-}" ] &&
       [ -n "${COSIGN_CERTIFICATE_OIDC_ISSUER:-}" ]; then
    cosign verify --certificate-identity "$COSIGN_CERTIFICATE_IDENTITY" \
      --certificate-oidc-issuer "$COSIGN_CERTIFICATE_OIDC_ISSUER" "$image" >/dev/null || return 1
  else
    echo "avertissement : cosign absent ou non configuré, signature non vérifiée localement." >&2
  fi
  IMAGE_REF="$image" compose pull fxserver || return 1
}

schema_image() (
  # Le conteneur reste à l'arrêt. Aucune commande de l'image n'est exécutée.
  local id
  id="$(docker create --pull=never --network none "$1")" || exit 1
  [[ "$id" =~ ^[0-9a-f]{64}$ ]] || exit 1
  trap 'docker rm -v "$id" >/dev/null || exit 1' EXIT
  docker cp "$id:/opt/fivem/server-data/resources/[sol]/gf_db/." - | python3 scripts/schema_image.py
)

schema_base() {
  local db volume
  db="$(id_conteneur mariadb)" || return 1
  if [ -z "$db" ]; then
    # Une installation neuve peut encore n'avoir ni service, ni volume. Un
    # volume existant impose d'abord de démarrer MariaDB pour l'interroger.
    volume="$(docker volume ls -q --filter 'name=^sol-prod-dbdata$')" || return 1
    [ -z "$volume" ] && [ -z "$precedente" ] || return 1
    return 0
  fi
  compose exec -T mariadb sh -ec '
    MYSQL_PWD="$(cat /run/secrets/db_password)"
    export MYSQL_PWD
    lire() {
      mariadb --batch --skip-column-names --user="$MARIADB_USER" --database="$MARIADB_DATABASE" -e "$1"
    }
    tables="$(lire "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema=DATABASE()")"
    case "$tables" in ""|*[!0-9]*) exit 1 ;; esac
    if [ "$tables" != 0 ]; then
      registre="$(lire "SELECT version, somme FROM gf_schema_version ORDER BY version")"
      [ -n "$registre" ] || exit 1
      printf "%s\n" "$registre"
    fi
  '
}

compatible() {
  local historique="$2"
  # Un retour peut achever une migration mais jamais rejouer une ligne
  # déjà présente avant la première tentative de démarrage.
  if [ -n "$historique_initial" ]; then
    [[ "$historique"$'\n' == "$historique_initial"$'\n'* ]] || return 1
  fi
  if [ -z "$historique" ]; then
    [ -z "$precedente" ] && [ -z "$historique_initial" ] || return 1
  else
    # Les lignes version/somme doivent constituer un préfixe exact du registre.
    [[ "$1"$'\n' == "$historique"$'\n'* ]] || return 1
    if [ "$historique" != "$1" ] && { [ -z "$secours" ] || [ "$secours" = "$IMAGE_REF" ]; }; then
      echo "Migration sur base existante sans image de secours compatible." >&2
      return 1
    fi
  fi
}

http_get() {
  if command -v curl >/dev/null 2>&1; then
    curl -fsS --max-time 5 "$1"
  else
    wget -qO- --timeout=5 --tries=1 "$1"
  fi
}

controler_sante() {
  local conteneur attendu reel statut version essai historique
  local essais="${2:-30}"
  attendu="$(id_image "$1")" || return 1
  conteneur="$(id_conteneur fxserver)" || return 1
  [ -n "$conteneur" ] || return 1
  reel="$(docker inspect --type container --format '{{.Image}}' "$conteneur")" || return 1
  [ "$reel" = "$attendu" ] || { echo "L'image lancée ne correspond pas au digest demandé." >&2; return 1; }
  for ((essai=0; essai<essais; essai++)); do
    statut="$(docker inspect --type container --format '{{.State.Health.Status}}' "$conteneur")" || return 1
    if [ "$statut" = healthy ] && http_get "$URL_SANTE" >/dev/null 2>&1 &&
       version="$(http_get "$URL_BASE" 2>/dev/null)" && [ "$version" = "$version_cible" ]; then
      historique="$(schema_base)" || return 1
      [ "$historique" = "$schema_cible" ] || return 1
      return 0
    fi
    if [ "$essais" -gt 1 ]; then sleep 2; fi
  done
  echo "Santé HTTP, Docker ou gf_db en échec (schéma attendu $version_cible)." >&2
  return 1
}

memoriser() {
  local temporaire
  if [ -z "$1" ]; then
    rm -f -- "$ETAT_IMAGE"
    return
  fi
  temporaire="$(mktemp "$ETAT_IMAGE.XXXXXX")"
  printf '%s\n' "$1" > "$temporaire"
  if ! mv -T -- "$temporaire" "$ETAT_IMAGE"; then
    rm -f -- "$temporaire"
    erreur "Écriture du digest de secours impossible."
  fi
}

# Après un déploiement réussi, .env doit pointer vers le digest réellement
# lancé : sinon un `docker compose up` manuel repartirait sur l'ancienne image.
# L'écriture est atomique et ne touche qu'à la ligne IMAGE_REF.
mettre_a_jour_env() {
  local image="$1" temporaire
  [ -f .env ] || return 2
  temporaire="$(mktemp .env.XXXXXX)" || return 1
  if ! awk -v ref="$image" '
    BEGIN { trouve = 0 }
    /^[[:blank:]]*(export[[:blank:]]+)?IMAGE_REF[[:blank:]]*=/ {
      if (!trouve) print "IMAGE_REF=" ref
      trouve = 1
      next
    }
    { print }
    END { if (!trouve) print "IMAGE_REF=" ref }
  ' .env > "$temporaire"; then
    rm -f -- "$temporaire"
    return 1
  fi
  if ! mv -- "$temporaire" .env; then
    rm -f -- "$temporaire"
    return 1
  fi
}

if [ "$ROLLBACK" -eq 0 ] && [ -z "$IMAGE_REF" ]; then
  if [ "$FORCER" -eq 1 ]; then
    die_usage "Aucune image à déployer : fournis --image-ref ou IMAGE_REF."
  fi
  cat <<'EOF'
Aucune image indiquée (IMAGE_REF vide) : rien à planifier.

Exemple :
  IMAGE_REF=ghcr.io/compte/sol@sha256:<64 hex> \
    bash scripts/deployer.sh --dry-run

Puis, après vérification du plan :
  IMAGE_REF=... bash scripts/deployer.sh --force
EOF
  exit 0
fi

verifier_reference "$IMAGE_REF"
if [ -n "$IMAGE_SECOURS" ]; then
  verifier_reference "$IMAGE_SECOURS"
  [ "$IMAGE_SECOURS" != "$IMAGE_REF" ] && [ "${IMAGE_SECOURS%@*}" = "${IMAGE_REF%@*}" ] ||
    erreur "Le secours doit être une image distincte du même dépôt."
fi

if [ "$FORCER" -eq 0 ]; then
  cat <<EOF
Mode à blanc : rien n'est exécuté. Ajoute --force pour déployer.

Image demandée : $IMAGE_REF
Secours : ${IMAGE_SECOURS:-digest actuel ou secours mémorisé si compatible}
Santé contrôlée : $URL_SANTE et $URL_BASE

Actions prévues :
  1. identifier l'image courante et vérifier les signatures cosign configurées
  2. docker compose ${FICHIERS_COMPOSE[*]} pull fxserver
  3. vérifier le schéma SQL et celui des images avant de basculer
  4. docker compose ${FICHIERS_COMPOSE[*]} up -d --wait --wait-timeout 300
  5. contrôler l'image, HTTP, Docker et gf_db, y compris après un retour

Rien n'a été modifié.
EOF
  exit 0
fi

export IMAGE_REF
docker compose version >/dev/null 2>&1 || erreur "docker compose v2 indisponible."
[ -f .env ] && [ -f docker-compose.prod.yml ] || erreur ".env ou docker-compose.prod.yml absent."
[ -f scripts/schema_image.py ] && command -v python3 >/dev/null || erreur "Contrôle de schéma indisponible."
command -v curl >/dev/null || command -v wget >/dev/null || erreur "curl ou wget est requis."

echo "Déploiement de $IMAGE_REF"
precedente="$(image_courante)" || erreur "Impossible d'identifier le digest de l'image actuelle du même dépôt."
if [ "$ROLLBACK" -eq 1 ]; then verifier_depot_retour; fi
telecharger "$IMAGE_REF" || erreur "Échec de la vérification ou du téléchargement de l'image."
schema_cible="$(schema_image "$IMAGE_REF")" || erreur "Registre de migrations de la cible indisponible."
version_cible="$(printf '%s\n' "$schema_cible" | tail -n 1 | cut -f1)"
historique_initial="$(schema_base)" || erreur "Historique MariaDB illisible. Déploiement refusé."
secours="${IMAGE_SECOURS:-$precedente}"
if [ "$secours" = "$IMAGE_REF" ]; then secours=""; fi
# Une tentative interrompue peut laisser un conteneur absent, déjà remplacé
# ou en panne. Dans ce cas, revalider le digest gardé avant l'incident.
if [ -n "$historique_initial" ] && [ -f "$ETAT_IMAGE" ] &&
   [ -z "$IMAGE_SECOURS" ] && [ "$memorisee" != "$IMAGE_REF" ]; then
  if [ -z "$secours" ] || { [ "$secours" != "$memorisee" ] && ! controler_sante "$secours" 1; }; then
    verifier_reference "$memorisee"
    [ "${memorisee%@*}" = "${IMAGE_REF%@*}" ] || erreur "Le secours mémorisé vient d'un autre dépôt."
    secours="$memorisee"
  fi
fi
if [ -n "$secours" ]; then
  if [ -n "$IMAGE_SECOURS" ] || [ "$secours" != "$precedente" ]; then
    telecharger "$secours" || erreur "Téléchargement de l'image de secours impossible."
  fi
  schema_secours="$(schema_image "$secours")" || erreur "Registre de migrations du secours indisponible."
  [ "$schema_secours" = "$schema_cible" ] ||
    erreur "Schéma de secours incompatible. Fournis --image-secours avec les mêmes migrations que la cible."
  # Le téléchargement du repli peut être long. Un changement entre les deux
  # lectures impose de réévaluer le choix de l'image avant toute bascule.
  apres_controle="$(schema_base)" || erreur "Seconde lecture de l'historique MariaDB impossible."
  [ "$apres_controle" = "$historique_initial" ] || erreur "Historique MariaDB modifié pendant le contrôle."
fi
compatible "$schema_cible" "$historique_initial" || erreur "Historique MariaDB incompatible. Déploiement refusé."

# Une tentative de retour doit rester rejouable jusqu'à sa confirmation.
rotation=0
if [ -n "$secours" ] && [ "$secours" != "$memorisee" ]; then
  if [ "$memorisee" != "$IMAGE_REF" ]; then
    memoriser "$secours"
  elif [ "$secours" != "$precedente" ] || controler_sante "$precedente" 1; then
    rotation=1
  else
    echo "Image quittée non confirmée, le digest de secours sera conservé." >&2
  fi
fi
if compose up -d --wait --wait-timeout 300 && controler_sante "$IMAGE_REF"; then
  mettre_a_jour_env "$IMAGE_REF" || erreur "Service démarré, mise à jour de IMAGE_REF dans .env impossible."
  if [ "$rotation" -eq 1 ]; then
    memoriser "$secours"
  elif [ -z "$secours" ] && [ -z "$historique_initial" ] && [ "$ROLLBACK" -eq 0 ]; then
    memoriser ""
  fi
  echo "Déploiement réussi : $IMAGE_REF (gf_db prêt, version $version_cible)."
  exit 0
fi

echo "Échec du déploiement de $IMAGE_REF." >&2
# Le retour utilise le digest déjà vérifié en cache et relit le schéma après
# une éventuelle migration. Ne jamais démarrer une image devenue incompatible.
if [ -n "$secours" ] && historique="$(schema_base)" && compatible "$schema_secours" "$historique" &&
   IMAGE_REF="$secours" compose up -d --wait --wait-timeout 300 --pull never --no-deps fxserver &&
   controler_sante "$secours" && mettre_a_jour_env "$secours"; then
  echo "Service rétabli et contrôlé avec $secours." >&2
else
  echo "Retour impossible ou non confirmé, intervention manuelle requise. Voir docs/runbooks/incident.md." >&2
fi
exit 1
