#!/usr/bin/env bash
# Séquence 4 : injecte une panne en « production » dans la stack qui tourne (compose ou Swarm),
# sans toucher au dépôt. La panne est tirée au sort et arrive après un délai aléatoire : même la
# personne qui lance le script ne sait ni laquelle, ni quand. Mode d'emploi : docs/INCIDENT.md.
#
#   ./scripts/incident.sh            tire une panne, l'injecte dans 1 à 4 min (en arrière-plan)
#   ./scripts/incident.sh hint       indice suivant (3 au maximum, comptés pour le débrief)
#   ./scripts/incident.sh reveal     après le post-mortem : quelle panne, ce qui a été fait, la correction attendue
#   ./scripts/incident.sh reset      remet la stack en état (après le débrief, ou pour rejouer)
#   options de lancement : --now (sans délai)  --pick <1-4> (panne choisie, pour tester)
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
STATE="$(git rev-parse --git-dir)/incident"   # hors du dépôt versionné
LOG="$(git rev-parse --git-dir)/incident.log"
N=4
die() { echo "❌ $*" >&2; exit 1; }

# --- Mode de la stack et accès à Floci (via le conteneur de l'API, qui a boto3) ---------------------
mode() {
  if [ -n "$(docker service ls -q --filter name=pipeline_api 2>/dev/null)" ]; then echo swarm
  elif [ -n "$(docker ps -q --filter label=com.docker.compose.service=api)" ]; then echo compose
  else echo none; fi
}
api_ctr() {  # pas de « | head » : avec pipefail, le SIGPIPE arrêterait le script (2 replicas en Swarm)
  local ids
  ids=$(docker ps -q --filter label=com.docker.swarm.service.name=pipeline_api)
  [ -n "$ids" ] || ids=$(docker ps -q --filter label=com.docker.compose.service=api)
  echo "${ids%%$'\n'*}"
}
aws_py() {  # aws_py '<code python>' : s3, sqs, ddb disponibles
  local c; c=$(api_ctr); [ -n "$c" ] || die "conteneur de l'API introuvable"
  docker exec -i "$c" python - <<PY
import os, boto3
kw = dict(endpoint_url=os.environ.get("AWS_ENDPOINT_URL", "http://floci:4566"), region_name="us-east-1",
          aws_access_key_id="test", aws_secret_access_key="test")
s3, sqs, ddb = boto3.client("s3", **kw), boto3.client("sqs", **kw), boto3.client("dynamodb", **kw)
$1
PY
}

# --- Les pannes ---------------------------------------------------------------------------------
title() {
  case $1 in
    1) echo "Messages empoisonnés dans la queue jobs" ;;
    2) echo "Queue SQS jobs supprimée" ;;
    3) echo "Worker arrêté" ;;
    4) echo "Table DynamoDB results supprimée" ;;
  esac
}
init_done() {  # l'initialisation (init) ne tourne plus : sinon elle recréerait aussitôt ce qu'on supprime
  local states
  if [ "$(mode)" = swarm ]; then
    states=$(docker service ps pipeline_init --format '{{.CurrentState}}' 2>/dev/null || true)
    ! grep -Eq '^(New|Pending|Assigned|Accepted|Preparing|Starting|Running)' <<<"$states"
  else
    [ -z "$(docker ps -q --filter label=com.docker.compose.service=init)" ]
  fi
}
inject() {
  for _ in $(seq 1 60); do init_done && break; sleep 2; done
  case $1 in
    1) aws_py '
url = sqs.get_queue_url(QueueName="jobs")["QueueUrl"]
for body in ["ceci n est pas du JSON", "{\"job_id\": 42}",
             "{\"job_id\":\"poison-absent\",\"bucket\":\"uploads\",\"key\":\"poison/absent.txt\"}"] * 5:
    sqs.send_message(QueueUrl=url, MessageBody=body)' ;;
    2) aws_py 'sqs.delete_queue(QueueUrl=sqs.get_queue_url(QueueName="jobs")["QueueUrl"])' ;;
    3) if [ "$(mode)" = swarm ]; then docker service scale -d pipeline_worker=0 >/dev/null
       else docker compose stop worker >/dev/null 2>&1; fi ;;
    4) aws_py 'ddb.delete_table(TableName="results")' ;;
  esac
}
hint() {  # hint <panne> <niveau 1-3>
  case $1-$2 in
    *-1) echo "Faites un upload de test (tests/e2e.sh ou ./scripts/load.sh 20 2) et suivez le job jusqu'au bout : où s'arrête-t-il ? Que montre Grafana ?" ;;
    1-2) echo "Regardez les logs du worker (docker compose logs worker / docker service logs pipeline_worker) : quels messages reçoit-il ?" ;;
    1-3) echo "Des messages invalides sont arrivés dans la queue jobs. Le worker survit-il ? Où finissent-ils (DLQ jobs-dlq, statut FAILED) ?" ;;
    2-2) echo "Regardez les logs de l'API au moment de l'upload : quelle ressource AWS est en erreur ?" ;;
    2-3) echo "aws --endpoint-url http://localhost:4566 sqs list-queues (compose) : la queue jobs existe-t-elle encore ?" ;;
    3-2) echo "Les jobs restent PENDING. Qui est censé les traiter ? Prometheus : http://localhost:9090/targets" ;;
    3-3) echo "docker compose ps / docker service ls : combien de workers tournent ?" ;;
    4-2) echo "Regardez les logs de l'API et du worker : quelle ressource AWS est en erreur ?" ;;
    4-3) echo "aws --endpoint-url http://localhost:4566 dynamodb list-tables (compose) : la table results existe-t-elle encore ?" ;;
  esac
}
reveal() {
  case $1 in
    1) cat <<'EOF'
Injecté : 15 messages invalides dans jobs (pas du JSON, sans key, fichier absent).
Réparer : rien si le worker est robuste (messages en DLQ, statut FAILED) ; sinon le worker plante ou boucle.
PR attendue : handle() qui ne meurt jamais (FAILED pour l'erreur définitive, DLQ après maxReceiveCount),
un test unitaire par cas empoisonné, une alerte ou un panel sur jobs_failed_total / la DLQ.
EOF
    ;;
    2) cat <<'EOF'
Injecté : suppression de la queue SQS jobs (comme une erreur de manipulation en production).
Réparer : relancer l'initialisation (compose : docker compose run --rm init ; Swarm : docker service update --force pipeline_init).
PR attendue : init idempotent relancé au démarrage, /healthz de l'API qui vérifie la queue, alerte sur les 5xx de /upload.
EOF
    ;;
    3) cat <<'EOF'
Injecté : le worker est arrêté (compose : docker compose stop worker ; Swarm : replicas à 0).
Réparer : compose : docker compose up -d worker ; Swarm : docker service scale pipeline_worker=2.
PR attendue : alerte Prometheus/Grafana « aucun job traité depuis 2 min » ou « cible worker DOWN », restart policy.
EOF
    ;;
    4) cat <<'EOF'
Injecté : suppression de la table DynamoDB results.
Réparer : relancer l'initialisation (compose : docker compose run --rm init ; Swarm : docker service update --force pipeline_init).
PR attendue : init idempotent, healthcheck qui vérifie la table, alerte sur les 5xx de /upload et /status.
EOF
    ;;
  esac
}
reset_stack() {
  local m; m=$(mode)
  [ "$m" != none ] || die "aucune stack lancée"
  if [ "$m" = swarm ]; then
    docker service scale -d pipeline_worker=2 >/dev/null
    docker service update -d --force pipeline_init >/dev/null
  else
    docker compose up -d worker >/dev/null 2>&1
    docker compose run --rm init >/dev/null 2>&1 || true
  fi
  aws_py '
url = sqs.get_queue_url(QueueName="jobs")["QueueUrl"]
sqs.purge_queue(QueueUrl=url)' 2>/dev/null || true
}

# --- Commandes ----------------------------------------------------------------------------------
load() { [ -f "$STATE" ] || die "aucun incident en cours : lancez ./scripts/incident.sh"; base64 -d "$STATE"; }
cmd=${1:-start}
case $cmd in
  start | --now | --pick)
    now=false pick=$(( RANDOM % N + 1 ))
    while [ $# -gt 0 ]; do
      case $1 in
        start) ;; --now) now=true ;;
        --pick) pick=${2:?}; shift; [ "$pick" -ge 1 ] && [ "$pick" -le $N ] || die "--pick 1 à $N" ;;
        *) die "option inconnue : $1" ;;
      esac; shift
    done
    [ ! -f "$STATE" ] || die "un incident est déjà en cours (./scripts/incident.sh reveal, puis reset)"
    [ "$(mode)" != none ] || die "lancez d'abord la stack : docker compose up -d (ou ./scripts/swarm-up.sh)"
    delay=0; $now || delay=$(( 60 + RANDOM % 181 ))
    printf 'pick=%s\nstart=%s\nhints=0\n' "$pick" "$(date +%s)" | base64 > "$STATE"
    self=$(realpath "$0")
    nohup bash -c "sleep $delay && '$self' __inject $pick" >"$LOG" 2>&1 &
    echo "🎲 Panne tirée au sort. Elle arrivera dans les prochaines minutes, sans prévenir."
    echo "   Toute l'équipe surveille : Grafana, uploads de test (./scripts/load.sh 20 2), logs, CI."
    echo "   Dès la détection : issue « 🚨 Incident ». Suite : docs/INCIDENT.md"
    ;;
  __inject) inject "$2" ;;
  hint)
    s=$(load); pick=$(sed -n 's/^pick=//p' <<<"$s"); h=$(sed -n 's/^hints=//p' <<<"$s")
    [ "$h" -lt 3 ] || die "les 3 indices ont été donnés"
    h=$((h + 1)); sed "s/^hints=.*/hints=$h/" <<<"$s" | base64 > "$STATE"
    echo "💡 Indice $h/3 : $(hint "$pick" "$h")"
    ;;
  reveal)
    s=$(load); pick=$(sed -n 's/^pick=//p' <<<"$s"); h=$(sed -n 's/^hints=//p' <<<"$s")
    start=$(sed -n 's/^start=//p' <<<"$s")
    read -r -p "Le post-mortem est-il écrit dans RENDU.md (section 6) ? [o/N] " ok
    [[ $ok =~ ^[oOyY] ]] || die "écrivez d'abord le post-mortem"
    echo "🚨 Panne n°$pick : $(title "$pick")  (lancée à $(date -d "@$start" +%H:%M), indices utilisés : $h/3)"
    reveal "$pick"
    echo "Rejouer ou nettoyer : ./scripts/incident.sh reset"
    ;;
  reset) reset_stack; rm -f "$STATE"; echo "✅ Stack remise en état, incident clos" ;;
  *) die "usage : $0 [--now] [--pick 1-$N] | hint | reveal | reset" ;;
esac
