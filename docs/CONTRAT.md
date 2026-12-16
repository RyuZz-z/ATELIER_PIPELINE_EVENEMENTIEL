# 📜 Contrat d'interface — v1

> Source de vérité partagée par l'API, le worker, la plateforme et la CI.
> À remplir **ensemble** en séquence 0, puis à valider dans l'issue « Contrat d'interface v1 »
> (template `📜 Contrat d'interface`). Toute modification ultérieure passe par une PR relue
> par les rôles concernés.
>
> Validé par : API ☐ · Worker ☑ · Plateforme ☑ · CI CI & Ops ☐ Ops ☑

## Ressources AWS (Floci)

| Élément | Valeur |
|---|---|
| Endpoint (dans le réseau Docker) | `http://floci:4566` |
| Région | `us-east-1` |
| Bucket S3 | `uploads` |
| Queue SQS | `jobs` |
| Dead-letter queue | `jobs-dlq`, `maxReceiveCount=3` (`RedrivePolicy` posée sur `jobs`) |
| Table DynamoDB | `results`, clé de partition `job_id` (type `S`), `PAY_PER_REQUEST` |
| Clé S3 d'un fichier | `<job_id>/<filename>` (`filename` nettoyé par `secure_filename`, `fichier` si vide) |

Création : `infra/init/init-aws.sh` (Plateforme), **idempotent** (relançable sans erreur).

## Message SQS (JSON, publié par l'API)

```json
{
  "job_id": "3f2b8c1e-6d0a-4a5e-9b7f-2c1d0e9a8b7c",
  "bucket": "uploads",
  "key": "3f2b8c1e-6d0a-4a5e-9b7f-2c1d0e9a8b7c/rapport.txt",
  "filename": "rapport.txt",
  "submitted_at": "2026-06-15T21:58:03.412345+00:00"
}
```

| Champ | Type | Obligatoire | Remarque |
|---|---|---|---|
| `job_id` | string (UUID v4) | oui | identifiant du dépôt |
| `bucket` | string | non (défaut `uploads`) | |
| `key` | string | oui | clé S3 du fichier |
| `filename` | string | non (défaut : dernier segment de `key`) | nom d'origine du fichier |
| `submitted_at` | string ISO 8601 UTC | non | recopié par le worker dans l'item final |

Un message sans `job_id` ou sans `key`, ou qui n'est pas du JSON, est **illisible** (voir *Gestion des erreurs*).

## Item DynamoDB (`results`)

| Attribut | Type | Écrit par | Remarque |
|---|---|---|---|
| `job_id` | S | API | clé de partition |
| `status` | S | API puis worker | `PENDING` (API) → `DONE` ou `FAILED` (worker) |
| `filename` | S | API puis worker | nom d'origine du fichier |
| `submitted_at` | S | API | ISO 8601 UTC, conservé par le worker |
| `lines` | N | worker (`DONE`) | `len(text.splitlines())` |
| `words` | N | worker (`DONE`) | `len(text.split())` |
| `bytes` | N | worker (`DONE`) | taille en octets |
| `sha256` | S | worker (`DONE`) | empreinte hexadécimale (64 caractères) |
| `processed_at` | S | worker | ISO 8601 UTC |
| `error` | S | worker (`FAILED`) | cause lisible, ex. `fichier introuvable : s3://uploads/<key>` |

Le worker **remplace** l'item (`put_item`) : il recopie `filename` et `submitted_at`.
Le texte est décodé en UTF-8 avec `errors="replace"` : un fichier binaire ne fait jamais planter le worker.

## API HTTP (port 8000)

| Route | Requête | Réponses |
|---|---|---|
| `POST /upload` | `multipart/form-data`, champ `file` (≤ 10 Mo) | `202 {"job_id": "…"}` · `400 {"error"}` si `file` absent · `413` si > 10 Mo · `503 {"error"}` si Floci indisponible |
| `GET /status/<job_id>` | — | `200` avec l'item (nombres en entiers) · `404 {"error"}` si inconnu · `503 {"error"}` si Floci indisponible |
| `GET /healthz` | — | `200 {"status": "ok", "version": "<APP_VERSION>"}` · `503 {"status": "error"}` si le bucket est injoignable |
| `GET /metrics` | — | `200`, format texte Prometheus |

Ordre d'écriture de `POST /upload` : **S3 → DynamoDB `PENDING` → SQS**, puis `202`.

## Gestion des erreurs du worker

| Cas | Décision |
|---|---|
| Succès | item `DONE` écrit, `delete_message`, `jobs_processed_total` +1 |
| Fichier S3 absent (`NoSuchKey`) | erreur **définitive** : item `FAILED` avec `error`, `delete_message`, `jobs_failed_total` +1 |
| Message illisible (JSON invalide, champ manquant) | erreur **à retenter** : `change_message_visibility(0)`, `jobs_failed_total` +1 ; après 3 réceptions, SQS le déplace dans `jobs-dlq` |
| Floci indisponible, timeout | à retenter, comme un message illisible ; le worker ne s'arrête jamais |

`jobs_failed_total` compte les **tentatives** en échec : un message illisible compte 3 fois avant la DLQ.
Arrêt sur `SIGTERM` : le worker termine le lot en cours puis sort (moins de 15 s, `stop_grace_period`).

## Métriques Prometheus

| Service | Port | Métriques |
|---|---|---|
| API | 8000 (`/metrics`) | `uploads_total` (Counter) · `http_requests_total{route,code}` (Counter) · `upload_bytes` (Histogram, buckets 100 o → 10 Mo) |
| Worker | 9100 (`/metrics`) | `jobs_processed_total` (Counter) · `jobs_failed_total` (Counter) · `job_processing_seconds` (Histogram) |

Découverte par Prometheus : `dns_sd_configs` sur `api` / `worker` (compose), `tasks.api` / `tasks.worker` (Swarm).

## Configuration commune

| Variable | Défaut |
|---|---|
| `AWS_ENDPOINT_URL` | `http://floci:4566` |
| `AWS_DEFAULT_REGION` | `us-east-1` |
| `BUCKET_NAME` | `uploads` |
| `QUEUE_NAME` | `jobs` |
| `TABLE_NAME` | `results` |
| `SECRETS_DIR` | `/run/secrets` |
| `APP_VERSION` (API) | `dev` (build arg) |
| `METRICS_PORT` (worker) | `9100` |

**Secrets** : `aws_access_key_id` et `aws_secret_access_key`, lus dans `/run/secrets/<nom>` (Docker secrets, Swarm).
S'ils sont absents (compose), l'API et le worker se rabattent sur `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY`
(valeurs factices `test` pour Floci). Aucun secret n'est écrit dans les logs.
