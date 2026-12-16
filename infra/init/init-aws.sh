#!/usr/bin/env bash
# Crée les ressources AWS du contrat dans Floci. IDEMPOTENT : peut être relancé sans erreur.
# Exécuté par le service `init` (image amazon/aws-cli) avec AWS_ENDPOINT_URL=http://floci:4566.
set -euo pipefail

BUCKET_NAME="${BUCKET_NAME:-uploads}"
QUEUE_NAME="${QUEUE_NAME:-jobs}"
DLQ_NAME="${QUEUE_NAME}-dlq"
TABLE_NAME="${TABLE_NAME:-results}"

# En mode Swarm, les identifiants arrivent par Docker secrets (comme pour l'API et le worker)
[ -f /run/secrets/aws_access_key_id ] && AWS_ACCESS_KEY_ID="$(cat /run/secrets/aws_access_key_id)"
[ -f /run/secrets/aws_secret_access_key ] && AWS_SECRET_ACCESS_KEY="$(cat /run/secrets/aws_secret_access_key)"
export AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_PAGER=""

echo "==> Attente de Floci sur ${AWS_ENDPOINT_URL}"
for _ in $(seq 1 30); do
  aws s3api list-buckets >/dev/null 2>&1 && break
  sleep 2
done

# TODO(infra): créer le bucket S3 s'il n'existe pas (head-bucket || create-bucket).

# TODO(infra): créer la DLQ, récupérer son ARN, puis créer la queue principale et lui
#   appliquer une RedrivePolicy {deadLetterTargetArn, maxReceiveCount: 3}.
#   create-queue n'est idempotent qu'avec des attributs identiques : appliquez les
#   attributs avec set-queue-attributes.
#   Doc : https://docs.aws.amazon.com/cli/latest/reference/sqs/set-queue-attributes.html

# TODO(infra): créer la table DynamoDB (clé de partition job_id de type S,
#   PAY_PER_REQUEST) si describe-table échoue, puis attendre qu'elle soit active.

echo "==> Init terminée"
