# shellcheck shell=bash
# Vérifications du rôle Worker (sourcé par scripts/check.sh)

CHECK_CONTENT='un deux trois\nquatre\n'   # 2 lignes, 4 mots, 21 octets

# Convertit un item DynamoDB typé ({"S": ..}, {"N": ..}) en dict simple
ddb_item() { python3 -c '
import json, sys
raw = sys.stdin.read()
item = json.loads(raw[raw.index("{"):]).get("Item", {}) if "{" in raw else {}
print(json.dumps({k: (int(v["N"]) if "N" in v else v.get("S")) for k, v in item.items()}))'; }

# send_job <job_id> <key> [true si on dépose d'abord le fichier] : renvoie l'item final
send_job() {
  aws_script <<SH | ddb_item
url=\$(aws sqs get-queue-url --queue-name jobs --query QueueUrl --output text) || exit 1
[ "$3" = true ] && printf '$CHECK_CONTENT' | aws s3 cp - "s3://uploads/$2" >/dev/null
aws sqs send-message --queue-url "\$url" --message-body '{"job_id":"$1","bucket":"uploads","key":"$2","submitted_at":"2026-01-01T00:00:00Z"}' >/dev/null
for _ in \$(seq 1 25); do
  item=\$(aws dynamodb get-item --table-name results --key '{"job_id":{"S":"$1"}}' --output json)
  echo "\$item" | grep -qE '"(DONE|FAILED)"' && break
  sleep 1
done
echo "\$item"
SH
}

worker_done() {
  local id="check-ok-$RANDOM$RANDOM" sha
  sha=$(printf "$CHECK_CONTENT" | sha256sum | cut -d' ' -f1)
  send_job "$id" "$id/check.txt" true | jsonq "d.get('status') == 'DONE' and d.get('lines') == 2 and d.get('words') == 4 and d.get('bytes') == 21 and d.get('sha256') == '$sha'"
}

dlq_count() {
  aws_script <<'SH'
url=$(aws sqs get-queue-url --queue-name jobs-dlq --query QueueUrl --output text) || exit 1
aws sqs get-queue-attributes --queue-url "$url" --attribute-names ApproximateNumberOfMessages --query Attributes.ApproximateNumberOfMessages --output text
SH
}

worker_poison() { # fichier absent => FAILED attendu ; JSON invalide => DLQ attendue
  local id="check-ko-$RANDOM$RANDOM" before after
  before=$(dlq_count) || before=0
  send_job "$id" "$id/absent.txt" false | jsonq "d.get('status') == 'FAILED'" && return 0
  aws_script <<'SH' >/dev/null
url=$(aws sqs get-queue-url --queue-name jobs --query QueueUrl --output text)
aws sqs send-message --queue-url "$url" --message-body 'ceci n est pas du JSON'
SH
  for _ in $(seq 1 10); do
    after=$(dlq_count) || after=0
    [ "${after:-0}" -gt "${before:-0}" ] && return 0
    sleep 2
  done
  return 1
}

worker_metrics() {
  local m  # sortie capturée d'abord : `cmd | grep -q` casserait le pipe (pipefail)
  m=$(docker compose exec -T worker python -c "import urllib.request; print(urllib.request.urlopen('http://127.0.0.1:9100/metrics').read().decode())") \
    && grep -q '^jobs_processed_total' <<<"$m"
}

check_worker() {
  section worker "Rôle Worker (worker/)"
  image_checks worker worker
  if need_stack && running worker; then
    check "Un message valide produit un item DONE avec les bonnes valeurs" "process() + compute_stats() + put_item" worker_done
    check "Un message invalide finit en FAILED ou en DLQ (sans planter le worker)" "PermanentError => FAILED ; autre => retry puis DLQ" worker_poison
    check "Le worker est toujours en vie après le message invalide" "docker compose logs worker" running worker
    check ":9100/metrics expose jobs_processed_total" "prometheus_client.start_http_server" worker_metrics
  else
    for e in "message → DONE" "message invalide → FAILED/DLQ" "worker vivant" "/metrics"; do
      check "$e" "service worker non démarré (docker compose ps)" false
    done
  fi
  check "Tests unitaires worker/ (pytest)" "cd worker && pytest -q" pytest_ok worker
}
