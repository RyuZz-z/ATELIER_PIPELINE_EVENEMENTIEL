"""Worker du pipeline : consomme la queue SQS, analyse le fichier S3, écrit le résultat dans DynamoDB.

Contrat : voir docs/CONTRAT.md (source de vérité partagée avec l'API).
"""

import hashlib
import json
import logging
import os
import signal
import time
from datetime import UTC, datetime

import boto3
from botocore.config import Config
from prometheus_client import Counter, Histogram, start_http_server

BUCKET_NAME = os.environ.get("BUCKET_NAME", "uploads")
QUEUE_NAME = os.environ.get("QUEUE_NAME", "jobs")
TABLE_NAME = os.environ.get("TABLE_NAME", "results")
METRICS_PORT = int(os.environ.get("METRICS_PORT", "9100"))
SECRETS_DIR = os.environ.get("SECRETS_DIR", "/run/secrets")

logging.basicConfig(level=logging.INFO, format="%(asctime)s worker %(levelname)s %(message)s")
log = logging.getLogger("worker")

# TODO(worker): déclarer les métriques du contrat : Counters `jobs_processed_total`
#   et `jobs_failed_total`, Histogram `job_processing_seconds`.


class PermanentError(Exception):
    """Erreur définitive (fichier absent...) : inutile de réessayer le message."""


running = True


def stop(signum, _frame):
    """SIGTERM (docker stop, rolling update) : on finit le message en cours puis on sort."""
    global running
    log.info("signal %s reçu, arrêt après le message en cours", signum)
    running = False


def read_secret(name, env_var):
    """Lit un Docker secret (/run/secrets/<name>), sinon la variable d'environnement."""
    try:
        with open(os.path.join(SECRETS_DIR, name), encoding="utf-8") as f:
            return f.read().strip()
    except FileNotFoundError:
        return os.environ.get(env_var)


def aws(service, kind="client"):
    """Crée un client (ou une ressource) boto3 pointant vers Floci."""
    factory = boto3.client if kind == "client" else boto3.resource
    return factory(
        service,
        endpoint_url=os.environ.get("AWS_ENDPOINT_URL"),
        region_name=os.environ.get("AWS_DEFAULT_REGION", "us-east-1"),
        aws_access_key_id=read_secret("aws_access_key_id", "AWS_ACCESS_KEY_ID"),
        aws_secret_access_key=read_secret("aws_secret_access_key", "AWS_SECRET_ACCESS_KEY"),
        config=Config(connect_timeout=2, read_timeout=15, retries={"max_attempts": 2}),
    )


def compute_stats(data):
    """Calcule les statistiques du contrat pour le contenu `data` (bytes)."""
    # TODO(worker): renvoyer {"lines", "words", "bytes", "sha256"} :
    #   lines = nombre de lignes (str.splitlines), words = nombre de mots (str.split),
    #   bytes = taille en octets, sha256 = empreinte hexadécimale (hashlib).
    #   Décoder en UTF-8 avec errors="replace" pour ne jamais planter sur un binaire.
    return {}


def process(body, s3, table):
    """Traite un message SQS. Lève PermanentError si le job ne pourra jamais réussir."""
    # TODO(worker): décoder le JSON du message (contrat), lire l'objet S3 (bucket, key),
    #   calculer compute_stats et écrire l'item complet status=DONE (+ filename, processed_at).
    #   Fichier absent (NoSuchKey) => lever PermanentError. JSON invalide => laisser l'exception
    #   remonter : le message sera retenté puis partira en DLQ (maxReceiveCount=3).
    raise NotImplementedError("TODO(worker): process()")


def handle(message, sqs, queue_url, s3, table):
    """Traite un message et décide de son sort : supprimé, FAILED, ou retenté (→ DLQ)."""
    receipt = message["ReceiptHandle"]
    # TODO(worker): appeler process() en mesurant sa durée (PROCESSING_SECONDS) puis :
    #   - succès          => delete_message + JOBS_PROCESSED ;
    #   - PermanentError  => item status=FAILED avec "error", delete_message, JOBS_FAILED ;
    #   - autre exception => change_message_visibility(VisibilityTimeout=0) pour un retry
    #                        immédiat (la redrive policy l'enverra en DLQ), JOBS_FAILED.
    #   Le worker ne doit JAMAIS planter à cause d'un message.


def get_queue_url(sqs):
    """Attend que la queue existe (l'init infra peut être en retard au démarrage)."""
    while running:
        try:
            return sqs.get_queue_url(QueueName=QUEUE_NAME)["QueueUrl"]
        except Exception as exc:  # noqa: BLE001
            log.warning("queue %s indisponible (%s), nouvel essai dans 2 s", QUEUE_NAME, exc)
            time.sleep(2)
    return None


def main():
    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)
    start_http_server(METRICS_PORT)
    sqs, s3 = aws("sqs"), aws("s3")
    table = aws("dynamodb", "resource").Table(TABLE_NAME)
    queue_url = get_queue_url(sqs)
    log.info("en écoute sur %s, métriques sur :%d", queue_url, METRICS_PORT)
    while running:
        # TODO(worker): long polling SQS (receive_message, WaitTimeSeconds=10,
        #   MaxNumberOfMessages=5) puis handle() pour chaque message reçu.
        time.sleep(1)
    log.info("arrêt propre")


if __name__ == "__main__":
    main()
