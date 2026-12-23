#!/usr/bin/env bash
# =============================================================================
#  Commande unique de vérification du dépôt SOL.
#
#  Usage : bash scripts/verifier-docker.sh
#
#  Construit l'image docker/verifier (tous les outils épinglés) puis exécute
#  scripts/verifier.sh dedans, avec le dépôt dans /depot. C'est la même
#  commande en local et en CI : aucun outil n'est installé sur l'hôte.
#
#  GF_VERIFIER_IMAGE=image:tag permet de réutiliser une image déjà construite
#  au lieu de la reconstruire (CI, ou essai hors ligne).
#
#  Dans l'image elle-même (GF_DANS_IMAGE_VERIFIER=1, posée par son Dockerfile),
#  les outils sont déjà là : scripts/verifier.sh est lancé directement, sans
#  Docker. C'est le cas de l'espace Coder du projet, construit depuis cette
#  image et sans démon Docker (docs/qualite.md, « Espace Coder »).
# =============================================================================
set -euo pipefail

cd "$(dirname "$0")/.." || exit 1

if [ "${GF_DANS_IMAGE_VERIFIER:-}" = "1" ]; then
  exec bash scripts/verifier.sh
fi

image="${GF_VERIFIER_IMAGE:-sol-verifier:local}"

if ! command -v docker >/dev/null 2>&1; then
  echo "Docker est requis : démarre Docker Desktop." >&2
  exit 1
fi
if ! plateforme="$(docker info --format '{{.OperatingSystem}}' 2>/dev/null)"; then
  echo "Docker est requis : démarre Docker Desktop (démon injoignable)." >&2
  exit 1
fi

travail=""

# En fin de course, réussite ou échec : images orphelines jetées et cache de
# construction borné (scripts/nettoyer-docker.sh). Sauté en CI (runner jetable)
# et avec GF_GARDER_CACHE=1. Le code de sortie de la vérification est conservé.
nettoyer() {
  statut=$?
  if [ -n "$travail" ]; then
    rm -f -- "$travail/liste" "$travail/fichiers"
    rmdir -- "$travail"
  fi
  if [ -z "${CI:-}" ] && [ "${GF_GARDER_CACHE:-0}" != "1" ]; then
    if bash scripts/nettoyer-docker.sh >/dev/null 2>&1; then
      echo "Docker : images orphelines et cache de construction nettoyés."
    else
      echo "Docker : nettoyage impossible, relancer bash scripts/nettoyer-docker.sh." >&2
    fi
  fi
  exit "$statut"
}
trap nettoyer EXIT

if [ -z "${GF_VERIFIER_IMAGE:-}" ]; then
  docker build --tag "$image" --file docker/verifier/Dockerfile docker/verifier
fi

# Un worktree Windows ouvert dans WSL peut contenir un fichier .git dont
# le chemin n'est lisible que par Git pour Windows. Ne jamais se rabattre
# sur une copie intégrale, qui inclurait les secrets ignorés par Git.
if [[ ${OS:-} != Windows_NT && -z ${MSYSTEM:-}${WSL_DISTRO_NAME:-}${WSL_INTEROP:-} &&
      $OSTYPE != msys* && $OSTYPE != cygwin* && $PWD != /mnt/[A-Za-z]/* &&
      $plateforme != *"Docker Desktop"* ]]; then
  # Conserver le dépôt et son historique sur les runners Linux natifs.
  docker run --rm -v "$PWD:/depot" -w /depot "$image" bash scripts/verifier.sh
  exit
fi

export MSYS_NO_PATHCONV=1
travail="$(mktemp -d)"
if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  git_local=(git)
elif command -v wslpath >/dev/null && command -v git.exe >/dev/null; then
  racine="$(wslpath -w "$PWD")"
  git_local=(git.exe -C "$racine")
else
  echo "Impossible de lire le dépôt Git. Aucun dossier partagé." >&2
  exit 3
fi

# Capturer d'abord le résultat de Git pour écarter une liste incomplète.
"${git_local[@]}" ls-files -z --cached --others --exclude-standard > "$travail/liste"
while IFS= read -r -d '' chemin; do
  case "${chemin,,}" in
    .env.example) ;;
    .env|.env.*|*/.env|*/.env.*|secrets/*|*/secrets/*|backups/*|restauration/*|\
    server-data/secrets.cfg|server-data/cache/*|server-data/txdata/*|\
    server-data/resources/*/gf_lobby/data/characters.json|\
    server-data/resources/*/gf_journal/reprise/*.json|*.sol.tmp|*.sql.gz|*.tar.gz|*.age)
      echo "Fichier privé visible par Git. Transfert annulé." >&2
      exit 3 ;;
  esac
  # Une entrée de l'index peut rester sous un dossier remplacé par un lien.
  parent="$chemin"
  while :; do
    if [ -L "$parent" ]; then
      echo "Lien symbolique refusé dans le dépôt. Transfert annulé." >&2
      exit 3
    fi
    [[ "$parent" == */* ]] || break
    parent="${parent%/*}"
  done
  # Git liste aussi les suppressions locales qui ne sont pas encore indexées.
  if [ -f "$chemin" ]; then
    printf '%s\0' "$chemin"
  elif [ -e "$chemin" ]; then
    echo "Fichier spécial refusé dans le dépôt. Transfert annulé." >&2
    exit 3
  fi
done < "$travail/liste" > "$travail/fichiers"

# Pas de montage du PC, pas d'archive de plusieurs Gio sur le poste. L'index
# jetable permet aux contrôles de Git de lire la liste des fichiers copiés,
# sans envoyer l'historique ou enregistrer une deuxième copie des modèles.
tar -cf - --no-recursion --null -T "$travail/fichiers" |
  docker run --rm -i -w /depot "$image" bash -ec '
    tar -xf - --no-same-owner
    git init -q
    git add -f -N -- .
    exec bash scripts/verifier.sh
  '
