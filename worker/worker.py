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
from botocore.exceptions import ClientError
from prometheus_client import Counter, Histogram, start_http_server

BUCKET_NAME = os.environ.get("BUCKET_NAME", "uploads")
QUEUE_NAME = os.environ.get("QUEUE_NAME", "jobs")
TABLE_NAME = os.environ.get("TABLE_NAME", "results")
METRICS_PORT = int(os.environ.get("METRICS_PORT", "9100"))
SECRETS_DIR = os.environ.get("SECRETS_DIR", "/run/secrets")

logging.basicConfig(level=logging.INFO, format="%(asctime)s worker %(levelname)s %(message)s")
log = logging.getLogger("worker")

# Métriques du contrat (prometheus_client ajoute le suffixe `_total` aux Counters).
JOBS_PROCESSED = Counter("jobs_processed", "Jobs traités avec succès (item DONE écrit)")
JOBS_FAILED = Counter("jobs_failed", "Tentatives de traitement en échec (FAILED ou message retenté)")
PROCESSING_SECONDS = Histogram("job_processing_seconds", "Durée de traitement d'un message SQS")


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
    text = data.decode("utf-8", errors="replace")  # un binaire ne doit jamais faire planter
    return {
        "lines": len(text.splitlines()),
        "words": len(text.split()),
        "bytes": len(data),
        "sha256": hashlib.sha256(data).hexdigest(),
    }


def now_iso():
    """Horodatage UTC ISO 8601, même format que `submitted_at` écrit par l'API."""
    return datetime.now(UTC).isoformat()


def process(body, s3, table):
    """Traite un message SQS. Lève PermanentError si le job ne pourra jamais réussir.

    JSON invalide ou champ manquant : l'exception remonte volontairement, le message
    sera retenté puis déplacé en DLQ par la redrive policy (maxReceiveCount=3).
    """
    msg = json.loads(body)
    job_id, key = msg["job_id"], msg["key"]
    bucket = msg.get("bucket", BUCKET_NAME)
    try:
        data = s3.get_object(Bucket=bucket, Key=key)["Body"].read()
    except ClientError as exc:
        if exc.response.get("Error", {}).get("Code") in ("NoSuchKey", "404"):
            raise PermanentError(f"fichier introuvable : s3://{bucket}/{key}") from exc
        raise  # Floci indisponible, timeout... : erreur passagère, on retente
    item = {
        "job_id": job_id,
        "status": "DONE",
        "filename": msg.get("filename") or key.rsplit("/", 1)[-1],  # nom d'origine envoyé par l'API
        **compute_stats(data),
        "processed_at": now_iso(),
    }
    if msg.get("submitted_at"):
        item["submitted_at"] = msg["submitted_at"]  # put_item remplace l'item PENDING : on le garde
    table.put_item(Item=item)
    log.info("job %s DONE (%d octets)", job_id, item["bytes"])
    return item


def mark_failed(body, error, table):
    """Écrit l'item status=FAILED. Renvoie False si l'écriture elle-même a échoué."""
    try:
        msg = json.loads(body)
        key = msg.get("key", "")
        item = {
            "job_id": msg["job_id"],
            "status": "FAILED",
            "error": error,
            "filename": msg.get("filename") or key.rsplit("/", 1)[-1],
            "processed_at": now_iso(),
        }
        if msg.get("submitted_at"):
            item["submitted_at"] = msg["submitted_at"]
        table.put_item(Item=item)
        return True
    except Exception as exc:  # noqa: BLE001
        log.error("impossible d'écrire FAILED (%s)", exc)
        return False


def delete(sqs, queue_url, receipt):
    try:
        sqs.delete_message(QueueUrl=queue_url, ReceiptHandle=receipt)
    except Exception as exc:  # noqa: BLE001  (le message sera re-livré, put_item est idempotent)
        log.error("delete_message en échec (%s)", exc)


def retry(sqs, queue_url, receipt):
    """Rend le message visible tout de suite : après maxReceiveCount réceptions, il part en DLQ."""
    try:
        sqs.change_message_visibility(QueueUrl=queue_url, ReceiptHandle=receipt, VisibilityTimeout=0)
    except Exception as exc:  # noqa: BLE001  (il redeviendra visible à l'expiration du timeout)
        log.error("change_message_visibility en échec (%s)", exc)


def handle(message, sqs, queue_url, s3, table):
    """Traite un message et décide de son sort : supprimé, FAILED, ou retenté (→ DLQ)."""
    receipt = message["ReceiptHandle"]
    body = message.get("Body", "")
    try:
        with PROCESSING_SECONDS.time():
            process(body, s3, table)
    except PermanentError as exc:
        # erreur définitive : inutile de retenter, on trace FAILED et on retire le message
        log.warning("message %s : %s => FAILED", message.get("MessageId"), exc)
        JOBS_FAILED.inc()
        if mark_failed(body, str(exc), table):
            delete(sqs, queue_url, receipt)
        else:
            retry(sqs, queue_url, receipt)
        return
    except Exception as exc:  # noqa: BLE001  (le worker ne doit JAMAIS planter à cause d'un message)
        log.error("message %s en échec (%s: %s) => retry puis DLQ",
                  message.get("MessageId"), type(exc).__name__, exc)
        JOBS_FAILED.inc()
        retry(sqs, queue_url, receipt)
        return
    JOBS_PROCESSED.inc()
    delete(sqs, queue_url, receipt)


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
    if queue_url is None:  # arrêt demandé pendant l'attente de la queue
        return
    log.info("en écoute sur %s, métriques sur :%d", queue_url, METRICS_PORT)
    while running:
        try:
            # long polling : la requête attend jusqu'à 10 s qu'un message arrive (read_timeout=15 s)
            resp = sqs.receive_message(QueueUrl=queue_url, WaitTimeSeconds=10, MaxNumberOfMessages=5)
        except Exception as exc:  # noqa: BLE001  (Floci momentanément indisponible)
            log.warning("receive_message en échec (%s), nouvel essai dans 2 s", exc)
            time.sleep(2)
            continue
        # on termine le lot reçu même après SIGTERM : sinon ces messages resteraient
        # invisibles jusqu'à l'expiration du visibility timeout
        for message in resp.get("Messages", []):
            handle(message, sqs, queue_url, s3, table)
    log.info("arrêt propre")


if __name__ == "__main__":
    main()
