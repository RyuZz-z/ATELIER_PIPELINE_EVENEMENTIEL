#!/usr/bin/env bash
# Supprime la stack Swarm, les secrets, les configs et la registry locale. Idempotent.
# Usage : ./scripts/swarm-down.sh [--leave] [--volumes]
#   --leave    quitte aussi le mode Swarm
#   --volumes  supprime aussi les volumes de données de la stack
set -uo pipefail
cd "$(dirname "$0")/.."
STACK="${STACK:-pipeline}"

if [ "$(docker info --format '{{.Swarm.LocalNodeState}}')" = "active" ]; then
  docker stack rm "$STACK" 2>/dev/null
  echo -n "Attente de la suppression des services et réseaux "
  for _ in $(seq 1 60); do
    [ -z "$(docker network ls -q --filter "label=com.docker.stack.namespace=$STACK")" ] \
      && [ -z "$(docker ps -q --filter "label=com.docker.stack.namespace=$STACK")" ] && break
    echo -n "."; sleep 1
  done
  echo
  docker secret rm aws_access_key_id aws_secret_access_key >/dev/null 2>&1
  docker config ls -q --filter "label=com.docker.stack.namespace=$STACK" | xargs -r docker config rm >/dev/null 2>&1
fi

docker rm -f registry >/dev/null 2>&1
# Conteneurs de tâches arrêtés que Swarm n'a pas encore nettoyés
docker ps -aq --filter "label=com.docker.stack.namespace=$STACK" | xargs -r docker rm -f >/dev/null 2>&1

for arg in "$@"; do
  case "$arg" in
    --volumes) docker volume ls -q --filter "label=com.docker.stack.namespace=$STACK" | xargs -r docker volume rm ;;
    --leave) docker swarm leave --force ;;
  esac
done
echo "🧹 Stack '${STACK}' supprimée."
