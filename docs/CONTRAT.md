# 📜 Contrat d'interface — v1

> Source de vérité partagée par l'API, le worker, la plateforme et la CI.
> À remplir **ensemble** en séquence 0, puis à valider dans l'issue « Contrat d'interface v1 »
> (template `📜 Contrat d'interface`). Toute modification ultérieure passe par une PR relue
> par les rôles concernés.
>
> Validé par : API ☐ · Worker ☐ · Plateforme ☐ · CI & Ops ☐

## Ressources AWS (Floci)

| Élément | Valeur |
|---|---|
| Endpoint (dans le réseau Docker) | `http://floci:4566` |
| Région | `us-east-1` |
| Bucket S3 | `uploads` |
| Queue SQS | `jobs` |
| Dead-letter queue | `jobs-dlq`, `maxReceiveCount=` … |
| Table DynamoDB | `results`, clé de partition … |
| Clé S3 d'un fichier | … |

## Message SQS (JSON, publié par l'API)

```json
{
  "job_id": "…",
  "…": "…"
}
```

## Item DynamoDB (`results`)

| Attribut | Type | Écrit par | Remarque |
|---|---|---|---|
| `job_id` | S | | clé de partition |
| `status` | S | | valeurs possibles : … |
| … | | | |

## API HTTP (port 8000)

| Route | Requête | Réponses |
|---|---|---|
| `POST /upload` | | |
| `GET /status/<job_id>` | | |
| `GET /healthz` | | |
| `GET /metrics` | | |

## Gestion des erreurs du worker

| Cas | Décision |
|---|---|
| Succès | |
| Fichier S3 absent | |
| Message illisible | |

## Métriques Prometheus

| Service | Port | Métriques |
|---|---|---|
| API | | |
| Worker | | |

## Configuration commune

| Variable | Défaut |
|---|---|
| `AWS_ENDPOINT_URL` | |
| … | |

**Secrets** : noms des Docker secrets, chemin de lecture, comportement si absents : …
