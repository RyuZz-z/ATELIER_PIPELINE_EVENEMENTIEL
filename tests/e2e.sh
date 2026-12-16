#!/usr/bin/env bash
# Test de bout en bout : upload d'un fichier connu -> attente du traitement -> vérification.
# Usage : tests/e2e.sh [URL_API]   (défaut : http://localhost:8000)
# Prérequis : la stack tourne (docker compose up -d --build --wait).
set -euo pipefail

API="${1:-${API_URL:-http://localhost:8000}}"
FIXTURE="$(dirname "$0")/fixtures/sample.txt"
TIMEOUT="${E2E_TIMEOUT:-60}"

# Valeurs attendues pour fixtures/sample.txt (ne pas modifier l'un sans l'autre !)
EXPECTED_LINES=5
EXPECTED_WORDS=57
EXPECTED_BYTES=328
EXPECTED_SHA256=881c4e76c01f57ad5ed3993cb1c952909feee7f40f40e860605b99e775f29810

fail() { echo "❌ $*" >&2; exit 1; }
ok() { echo "✅ $*"; }
field() { python3 -c "import json,sys; print(json.load(sys.stdin).get('$1', ''))"; }

echo "==> API testée : $API"
curl -fsS "$API/healthz" | grep -q '"ok"' || fail "/healthz ne répond pas 200 ok"
ok "/healthz"

code=$(curl -s -o /dev/null -w '%{http_code}' "$API/status/00000000-0000-0000-0000-000000000000")
[ "$code" = "404" ] || fail "/status d'un job inconnu doit renvoyer 404 (reçu $code)"
ok "/status/<inconnu> -> 404"

resp=$(curl -sS -w '\n%{http_code}' -F "file=@${FIXTURE}" "$API/upload")
code=$(tail -n1 <<<"$resp")
[ "$code" = "202" ] || fail "/upload doit renvoyer 202 (reçu $code) : $(head -n1 <<<"$resp")"
job_id=$(head -n1 <<<"$resp" | field job_id)
[ -n "$job_id" ] || fail "pas de job_id dans la réponse de /upload"
ok "/upload -> 202, job_id=$job_id"

status=""
for _ in $(seq 1 "$TIMEOUT"); do
  item=$(curl -fsS "$API/status/$job_id" || true)
  status=$(field status <<<"${item:-{\}}")
  [ "$status" = "DONE" ] || [ "$status" = "FAILED" ] && break
  sleep 1
done
[ "$status" = "DONE" ] || fail "le job n'est pas DONE après ${TIMEOUT}s (statut : '${status}') : $item"
ok "job traité par le worker (DONE)"

for pair in "lines:$EXPECTED_LINES" "words:$EXPECTED_WORDS" "bytes:$EXPECTED_BYTES" "sha256:$EXPECTED_SHA256"; do
  key=${pair%%:*}; want=${pair#*:}
  got=$(field "$key" <<<"$item")
  [ "$got" = "$want" ] || fail "$key : attendu $want, obtenu '$got'"
  ok "$key = $got"
done

curl -fsS "$API/metrics" | grep -q '^uploads_total' || fail "/metrics n'expose pas uploads_total"
ok "/metrics expose uploads_total"

echo "🎉 Test de bout en bout réussi"
