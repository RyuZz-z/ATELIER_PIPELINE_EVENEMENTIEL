# shellcheck shell=bash
# Vérifications du rôle API (sourcé par scripts/check.sh)
API_URL="${API_URL:-http://localhost:8000}"

api_healthz()  { curl -fsS -m 5 "$API_URL/healthz" | jsonq "d.get('status') == 'ok'"; }
api_upload()   { # dépose un fichier et mémorise le job_id
  printf 'check api\n' >"$CFG_JSON.up"
  curl -sS -m 10 -o "$CFG_JSON.resp" -w '%{http_code}' -F "file=@$CFG_JSON.up;filename=check.txt" "$API_URL/upload" | grep -qx 202 \
    && jsonq "len(d.get('job_id', '')) == 36" <"$CFG_JSON.resp"
}
api_status()   {
  local id; id=$(jsonp "d['job_id']" <"$CFG_JSON.resp") || return 1
  curl -fsS -m 5 "$API_URL/status/$id" | jsonq "d.get('job_id') == '$id' and d.get('status') in ('PENDING', 'DONE')" \
    && [ "$(curl -s -o /dev/null -w '%{http_code}' "$API_URL/status/n-existe-pas")" = 404 ]
}
api_metrics()  {
  local m; m=$(curl -fsS -m 5 "$API_URL/metrics") || return 1
  grep -q '^uploads_total' <<<"$m" && grep -q '^http_requests_total{' <<<"$m" && grep -q '^upload_bytes_bucket' <<<"$m"
}

check_api() {
  section api "Rôle API (api/)"
  image_checks api api
  if need_stack; then
    check "GET /healthz → 200 {\"status\": \"ok\"}" "Floci joignable ? head_bucket sur le bucket" api_healthz
    check "POST /upload → 202 + job_id" "voir docs/CONTRAT.md : multipart 'file'" api_upload
    check "GET /status/<id> → 200 (et 404 si inconnu)" "get_item dans DynamoDB" api_status
    check "GET /metrics expose uploads_total, http_requests_total, upload_bytes" "prometheus_client" api_metrics
  else
    for e in /healthz /upload /status /metrics; do check "$e répond" "stack non démarrée" false; done
  fi
  check "Tests unitaires api/ (pytest)" "cd api && pytest -q" pytest_ok api
}
