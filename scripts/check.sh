#!/usr/bin/env bash
# Auto-évaluation de l'atelier, rôle par rôle.
# Usage : ./scripts/check.sh <api|worker|infra|ops|team|all>
# Ce script ne modifie PAS le dépôt. Il lit l'état de la stack compose (lancez d'abord
# `docker compose up -d --build`) et, pour `team`, l'API GitHub via `gh` si disponible.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
ROOT=$PWD

if [ -t 1 ]; then G="\033[32m"; R="\033[31m"; Y="\033[33m"; D="\033[90m"; B="\033[1m"; N="\033[0m"
else G=""; R=""; Y=""; D=""; B=""; N=""; fi

declare -A PASS TOTAL
ROLE_NOW=""

section() { ROLE_NOW=$1; PASS[$1]=${PASS[$1]:-0}; TOTAL[$1]=${TOTAL[$1]:-0}; echo -e "\n${B}━━ $2${N}"; }

# check "description" "indice si échec" commande [args...]
check() {
  local desc=$1 hint=$2; shift 2
  TOTAL[$ROLE_NOW]=$(( TOTAL[$ROLE_NOW] + 1 ))
  if "$@" >/dev/null 2>&1; then
    PASS[$ROLE_NOW]=$(( PASS[$ROLE_NOW] + 1 )); echo -e "  ${G}✅${N} $desc"
  else
    echo -e "  ${R}❌${N} $desc\n     ${D}↳ $hint${N}"
  fi
}
# Vérification impossible dans cet environnement : affichée, mais sans pénalité
skip() { echo -e "  ${Y}⚪${N} $1 ${D}(non vérifiable : $2)${N}"; }

# --- Helpers partagés ------------------------------------------------------------
CFG_JSON=$(mktemp); trap 'rm -f "$CFG_JSON" "$CFG_JSON".*' EXIT
compose_cfg() { [ -s "$CFG_JSON" ] || docker compose config --format json >"$CFG_JSON" 2>/dev/null; cat "$CFG_JSON"; }
# jq-like en Python : jsonq '<expression python sur d>' < fichier.json
jsonq() { python3 -c "import json,sys; d=json.load(sys.stdin); r=($1); sys.exit(0 if r else 1)"; }
jsonp() { python3 -c "import json,sys; d=json.load(sys.stdin); print($1)"; }
image_of() { compose_cfg | jsonp "d['services']['$1'].get('image','')"; }
running() { docker compose ps --status running --services 2>/dev/null | grep -qx "$1"; }
stack_up() { running api || running worker || running floci; }
# Exécute un script bash dans un conteneur AWS CLI branché sur le réseau de Floci
aws_script() { docker compose run --rm --no-deps -T --entrypoint bash init -s 2>/dev/null; }

STACK_MSG_SHOWN=0
need_stack() {
  if stack_up; then return 0; fi
  if [ $STACK_MSG_SHOWN = 0 ]; then
    echo -e "  ${Y}⚠️  La stack compose n'est pas démarrée : lancez \`docker compose up -d --build\`.${N}"
    STACK_MSG_SHOWN=1
  fi
  return 1
}

# Taille non compressée d'une image (somme des couches) en Mo
image_mb() { docker history --human=false --format '{{.Size}}' "$1" | awk '{s+=$1} END {print int(s/1000000)}'; }
image_exists() { docker image inspect "$1"; }
image_non_root() { local u; u=$(docker image inspect --format '{{.Config.User}}' "$1") && [ -n "$u" ] && [ "$u" != "root" ] && [ "$u" != "0" ]; }
image_small() { [ "$(image_mb "$1")" -lt "${MAX_IMAGE_MB:-200}" ]; }
multi_stage() { [ "$(grep -ciE '^FROM ' "$1/Dockerfile")" -ge 2 ]; }
has_healthcheck() { docker image inspect --format '{{json .Config.Healthcheck}}' "$1" | grep -q '"Test"'; }

# Environnement Python isolé pour pytest (hors du dépôt, créé une seule fois)
VENV="${CHECK_VENV:-$HOME/.cache/atelier-check-venv}"
pytest_ok() {
  if [ ! -x "$VENV/bin/pytest" ]; then
    echo -e "     ${D}(première exécution : installation de pytest/moto dans $VENV…)${N}" >&2
    python3 -m venv "$VENV" && "$VENV/bin/pip" install -q -r api/requirements-dev.txt -r worker/requirements-dev.txt >&2 || return 1
  fi
  (cd "$ROOT/$1" && "$VENV/bin/pytest" -q -p no:cacheprovider tests)
}

image_checks() { # image_checks <service> <dossier>
  local img; img=$(image_of "$1")
  check "Image $img construite" "docker compose build $1" image_exists "$img"
  check "L'image tourne avec un utilisateur non-root (USER 10001)" "USER 10001 dans $2/Dockerfile" image_non_root "$img"
  check "Dockerfile multi-stage (≥ 2 FROM)" "un stage builder + un stage final" multi_stage "$2"
  check "Image < ${MAX_IMAGE_MB:-200} Mo (actuellement $(image_mb "$img" 2>/dev/null || echo '?') Mo)" "base slim, pas de cache pip, multi-stage" image_small "$img"
  check "HEALTHCHECK présent dans l'image" "instruction HEALTHCHECK dans $2/Dockerfile" has_healthcheck "$img"
}

for f in scripts/checks/*.sh; do source "$f"; done

ROLE="${1:-}"
case "$ROLE" in
  api|worker|infra|ops|team) roles=("$ROLE") ;;
  all) roles=(api worker infra ops team) ;;
  *) echo "Usage : $0 <api|worker|infra|ops|team|all>"; exit 2 ;;
esac

for r in "${roles[@]}"; do "check_$r"; done

echo -e "\n${B}━━ Score${N}"
for r in "${roles[@]}"; do
  printf "  %-7s %2d / %-2d\n" "$r" "${PASS[$r]}" "${TOTAL[$r]}"
done
