# shellcheck shell=bash
# Vérifications du rôle Plateforme (sourcé par scripts/check.sh)

init_twice() { # deux exécutions sans erreur ET les ressources existent ensuite
  docker compose run --rm --no-deps -T init && docker compose run --rm --no-deps -T init && aws_resources
}

aws_resources() {
  aws_script <<'SH'
set -e
aws s3api head-bucket --bucket uploads
aws sqs get-queue-url --queue-name jobs-dlq >/dev/null
url=$(aws sqs get-queue-url --queue-name jobs --query QueueUrl --output text)
aws sqs get-queue-attributes --queue-url "$url" --attribute-names RedrivePolicy --output text | grep -q 'jobs-dlq'
aws sqs get-queue-attributes --queue-url "$url" --attribute-names RedrivePolicy --output text | grep -Eq 'maxReceiveCount[^0-9]*3'
aws dynamodb describe-table --table-name results --query 'Table.KeySchema[0].AttributeName' --output text | grep -qx job_id
SH
}

svc_nets() { compose_cfg | jsonp "sorted((d['services']['$1'].get('networks') or {}).keys())"; }
networks_declared() { compose_cfg | jsonq "{'front', 'back'} <= set((d.get('networks') or {}).keys())"; }
networks_split() {
  [ "$(svc_nets api)" = "['back', 'front']" ] && [ "$(svc_nets worker)" = "['back']" ] \
    && ! svc_nets floci | grep -q front
}
worker_runtime_not_front() { # vérifie les conteneurs réellement lancés : api sur front, worker non
  local api wk; api=$(docker compose ps -q api) && wk=$(docker compose ps -q worker) && [ -n "$api" ] && [ -n "$wk" ] \
    && docker inspect --format '{{json .NetworkSettings.Networks}}' "$api" | grep -q '_front"' \
    && ! docker inspect --format '{{json .NetworkSettings.Networks}}' "$wk" | grep -q '_front"'
}
named_volumes() {
  compose_cfg | jsonq "{'floci-data', 'prometheus-data', 'grafana-data'} <= set((d.get('volumes') or {}).keys())
    and any(v.get('type') == 'volume' and v.get('source') == 'floci-data' for v in d['services']['floci'].get('volumes', []))"
}
hardened() { # hardened <service>
  compose_cfg | jsonq "(lambda s: 'ALL' in (s.get('cap_drop') or []) and s.get('read_only') is True
    and any('no-new-privileges' in o for o in (s.get('security_opt') or []))
    and str(s.get('user', '')) not in ('', '0', 'root'))(d['services']['$1'])"
}
STACK_JSON=""
stack_cfg() {
  [ -n "$STACK_JSON" ] || STACK_JSON=$(CFG_HASH=check docker compose -f stack.yml config --format json 2>/dev/null)
  [ -n "$STACK_JSON" ] && echo "$STACK_JSON"
}
stack_valid() { stack_cfg >/dev/null; }
stack_secrets() {
  stack_cfg | jsonq "all({'aws_access_key_id', 'aws_secret_access_key'} <= {s['source'] for s in (d['services'][n].get('secrets') or [])} for n in ('api', 'worker'))"
}
stack_update() {
  stack_cfg | jsonq "(lambda dep: dep.get('replicas', 1) >= 2 and dep.get('update_config', {}).get('failure_action') == 'rollback'
    and dep.get('update_config', {}).get('order') == 'start-first' and 'rollback_config' in dep)(d['services']['api'].get('deploy') or {})"
}

check_infra() {
  section infra "Rôle Plateforme (infra/, compose.yml, stack.yml)"
  check "Réseaux front et back déclarés" "networks: front, back dans compose.yml" networks_declared
  check "api sur front+back, worker sur back seulement, Floci hors de front" "docs/ARCHITECTURE.md" networks_split
  check "Named volumes floci-data, prometheus-data, grafana-data" "volumes: au niveau racine + montage dans les services" named_volumes
  check "api durci (user 10001, cap_drop ALL, read_only, no-new-privileges)" "ancre x-hardening" hardened api
  check "worker durci (user 10001, cap_drop ALL, read_only, no-new-privileges)" "ancre x-hardening" hardened worker
  check "stack.yml valide" "docker compose -f stack.yml config" stack_valid
  check "stack.yml : api et worker consomment les 2 Docker secrets" "secrets: [aws_access_key_id, aws_secret_access_key]" stack_secrets
  check "stack.yml : api 2 replicas, update start-first + rollback" "deploy.update_config / rollback_config" stack_update
  if need_stack; then
    check "init-aws.sh est idempotent (2 exécutions sans erreur)" "head-bucket || create-bucket, describe-table || create-table…" init_twice
    check "Bucket, queue, DLQ (redrive maxReceiveCount=3) et table existent" "docker compose logs init" aws_resources
    check "En marche : api attachée à front, worker non" "docker inspect pipeline-worker-1" worker_runtime_not_front
  else
    for e in "init idempotent" "ressources AWS" "worker hors de front (runtime)"; do check "$e" "stack non démarrée" false; done
  fi
}
