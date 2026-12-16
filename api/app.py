"""API HTTP du pipeline : reçoit des fichiers, les dépose dans S3 et publie un job dans SQS.

Contrat : voir docs/CONTRAT.md (source de vérité partagée avec le worker).
"""

import json
import os
import uuid
from datetime import UTC, datetime
from decimal import Decimal

import boto3
from botocore.config import Config
from flask import Flask, Response, jsonify, request
from prometheus_client import CONTENT_TYPE_LATEST, Counter, Histogram, generate_latest
from werkzeug.utils import secure_filename

APP_VERSION = os.environ.get("APP_VERSION", "dev")
BUCKET_NAME = os.environ.get("BUCKET_NAME", "uploads")
QUEUE_NAME = os.environ.get("QUEUE_NAME", "jobs")
TABLE_NAME = os.environ.get("TABLE_NAME", "results")
SECRETS_DIR = os.environ.get("SECRETS_DIR", "/run/secrets")

app = Flask(__name__)
app.config["MAX_CONTENT_LENGTH"] = 10 * 1024 * 1024  # 10 Mo max par fichier

# --- Métriques Prometheus -----------------------------------------------------
# TODO(api): déclarer les 3 métriques du contrat : un Counter `uploads_total`,
#   un Counter `http_requests_total` avec les labels `route` et `code`,
#   un Histogram `upload_bytes` (buckets adaptés à des fichiers de 100 o à 10 Mo).
#   Doc : https://prometheus.github.io/client_python/instrumenting/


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
        config=Config(connect_timeout=2, read_timeout=5, retries={"max_attempts": 2}),
    )


def to_json(item):
    """DynamoDB renvoie les nombres en Decimal : on les convertit en int."""
    return {k: int(v) if isinstance(v, Decimal) else v for k, v in item.items()}


# TODO(api): compter chaque requête dans HTTP_REQUESTS avec un hook `@app.after_request`
#   (route = request.url_rule.rule, ou "unknown" ; code = str(response.status_code)).


@app.get("/healthz")
def healthz():
    # TODO(api): vérifier que Floci est joignable (ex. head_bucket sur le bucket) ;
    #   200 {"status": "ok", "version": APP_VERSION} sinon 503 {"status": "error"}.
    return jsonify(status="à implémenter", version=APP_VERSION), 501


@app.post("/upload")
def upload():
    file = request.files.get("file")
    if file is None or not file.filename:
        return jsonify(error="champ multipart 'file' manquant"), 400
    data = file.read()
    job_id = str(uuid.uuid4())
    filename = secure_filename(file.filename) or "fichier"
    key = f"{job_id}/{filename}"
    now = datetime.now(UTC).isoformat()

    # TODO(api): en respectant docs/CONTRAT.md, dans CET ORDRE :
    #   1. déposer `data` dans S3 (put_object) sous la clé `key` ;
    #   2. écrire l'item {job_id, status: "PENDING", filename, submitted_at} dans DynamoDB ;
    #   3. publier le message JSON du contrat dans la queue SQS (get_queue_url puis send_message) ;
    #   4. incrémenter UPLOADS, observer len(data) dans UPLOAD_BYTES ;
    #   5. répondre 202 {"job_id": ...}.
    #   Doc boto3 : https://boto3.amazonaws.com/v1/documentation/api/latest/reference/services/sqs.html
    return jsonify(error="à implémenter"), 501


@app.get("/status/<job_id>")
def status(job_id):
    # TODO(api): lire l'item `job_id` dans DynamoDB (get_item) ;
    #   404 {"error": ...} s'il n'existe pas, sinon 200 avec l'item (passé dans to_json).
    return jsonify(error="à implémenter"), 501


@app.get("/metrics")
def metrics():
    return Response(generate_latest(), mimetype=CONTENT_TYPE_LATEST)
