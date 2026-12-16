#!/usr/bin/env bash
# Déploie la stack sur un Swarm à 1 nœud dans le Codespace. Idempotent : relançable à volonté.
# Usage : ./scripts/swarm-up.sh            (TAG=1.1.0 ./scripts/swarm-up.sh pour une autre version)
set -euo pipefail
cd "$(dirname "$0")/.."

STACK="${STACK:-pipeline}"
REGISTRY_IMAGE="registry:3.1.2"
export REGISTRY="${REGISTRY:-localhost:5000}" TAG="${TAG:-1.0.0}"

step() { echo -e "\n\033[1m==> $*\033[0m"; }

step "1/6 Arrêt de la stack compose (mêmes ports 8000/3000/9090)"
docker compose down --remove-orphans >/dev/null 2>&1 || true

step "2/6 Initialisation du Swarm (1 nœud manager)"
if [ "$(docker info --format '{{.Swarm.LocalNodeState}}')" != "active" ]; then
  # Le Codespace a plusieurs interfaces : on précise l'adresse annoncée
  docker swarm init --advertise-addr 127.0.0.1 >/dev/null
fi
docker node ls

step "3/6 Registry locale ${REGISTRY} (docker stack deploy n'utilise pas build:)"
if ! docker ps --format '{{.Names}}' | grep -qx registry; then
  docker rm -f registry >/dev/null 2>&1 || true
  docker run -d --name registry --restart=always -p 127.0.0.1:5000:5000 "$REGISTRY_IMAGE" >/dev/null
fi

step "4/6 Build et push des images ${REGISTRY}/pipeline-{api,worker}:${TAG}"
docker compose build api worker
docker compose push api worker

step "5/6 Docker secrets (n'existent qu'en mode Swarm)"
for pair in aws_access_key_id:test aws_secret_access_key:test; do
  name=${pair%%:*}
  docker secret inspect "$name" >/dev/null 2>&1 \
    || printf '%s' "${pair#*:}" | docker secret create "$name" - >/dev/null
done
docker secret ls

step "6/6 Déploiement de la stack '${STACK}'"
# Hash du contenu des configs : un config Swarm modifié doit changer de nom
CFG_HASH=$(cat infra/init/init-aws.sh observability/prometheus/prometheus.swarm.yml \
  observability/grafana/provisioning/*/*.yml observability/grafana/dashboards/pipeline.json \
  | sha256sum | cut -c1-8)
export CFG_HASH
docker stack deploy --detach=true --with-registry-auth -c stack.yml "$STACK"

echo -n "Attente de l'API (healthy) "
for _ in $(seq 1 90); do
  if curl -fsS http://localhost:8000/healthz >/dev/null 2>&1; then echo " ✅"; break; fi
  echo -n "."; sleep 2
done
docker stack services "$STACK"

cat <<EOF

🚀 Stack '${STACK}' déployée (images ${TAG}).
   API         http://localhost:8000/healthz
   Grafana     http://localhost:3000   (admin / admin)
   Prometheus  http://localhost:9090/targets
   Portainer   http://localhost:9000   (créez le compte admin dans les 5 minutes)
   Dans Codespaces : onglet PORTS pour obtenir les URLs *.app.github.dev
EOF
