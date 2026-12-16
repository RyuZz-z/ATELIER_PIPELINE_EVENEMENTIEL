#!/usr/bin/env bash
# Génère de la charge pour animer Grafana : N uploads, P en parallèle.
# Usage : ./scripts/load.sh [N=100] [P=4]     (API_URL=... pour une autre cible)
set -euo pipefail
N="${1:-100}"; P="${2:-4}"
API="${API_URL:-http://localhost:8000}"
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT

# Fichiers de tailles variées (quelques lignes à ~1 Mo)
for i in $(seq 1 "$N"); do
  head -c $(( (RANDOM % 1000 + 1) * (RANDOM % 1000 + 1) )) /dev/urandom | base64 > "$TMP/f$i.txt"
done

echo "==> $N uploads vers $API ($P en parallèle)"
seq 1 "$N" | xargs -P "$P" -I{} \
  curl -s -o /dev/null -w '%{http_code}\n' -F "file=@$TMP/f{}.txt" "$API/upload" \
  | sort | uniq -c | sed 's/^/   HTTP /'
echo "==> Terminé. Regardez le dashboard Grafana « Pipeline » (http://localhost:3000)."
