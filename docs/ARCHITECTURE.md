# 🏗️ Architecture

## Vue d'ensemble

```mermaid
flowchart LR
    client(["🧑‍💻 Client<br/>curl / load.sh"])

    subgraph front["🌐 réseau front"]
        api["API<br/>Flask + gunicorn<br/>:8000"]
        grafana["Grafana<br/>:3000"]
        prom["Prometheus<br/>:9090"]
    end

    subgraph back["🔒 réseau back"]
        floci[("Floci :4566<br/>S3 · SQS · DynamoDB")]
        worker["Worker<br/>:9100 /metrics"]
        init["init<br/>(AWS CLI, one-shot)"]
    end

    client -- "POST /upload<br/>GET /status/id" --> api
    api -- "put_object · put_item · send_message" --> floci
    worker -- "receive_message · get_object · put_item" --> floci
    init -. "crée bucket, queues, table" .-> floci
    prom -- scrape --> api
    prom -- scrape --> worker
    grafana --> prom
```

`api` et `prometheus` sont sur les **deux** réseaux : ce sont les seuls ponts entre `front` et `back`.

## Cycle de vie d'un job

```mermaid
sequenceDiagram
    participant C as Client
    participant A as API
    participant S3
    participant D as DynamoDB
    participant Q as SQS jobs
    participant W as Worker
    participant DLQ as SQS jobs-dlq

    C->>A: POST /upload (fichier)
    A->>S3: put_object(<job_id>/<filename>)
    A->>D: put_item(status=PENDING)
    A->>Q: send_message({job_id, bucket, key})
    A-->>C: 202 {job_id}
    loop long polling (WaitTimeSeconds=10)
        W->>Q: receive_message
    end
    W->>S3: get_object
    W->>D: put_item(status=DONE, lines, words, bytes, sha256)
    W->>Q: delete_message
    Note over W,DLQ: message illisible : retenté 3 fois puis déplacé en DLQ
    C->>A: GET /status/<job_id>
    A->>D: get_item
    A-->>C: 200 {status: DONE, ...}
```

## Pourquoi deux réseaux ?

| Réseau | Membres | Rôle |
|---|---|---|
| `front` | api, prometheus, grafana (+ portainer en Swarm) | ce qui est exposé aux utilisateurs |
| `back` | floci, init, api, worker, prometheus | données et traitements internes |

> 📝 **À compléter par le rôle Plateforme** (PR relue par l'équipe) : pourquoi ce découpage ? Quel risque évite-t-il ?

## Stockage

| Volume | Type | Contenu |
|---|---|---|
| `floci-data` | named volume | données S3/SQS/DynamoDB (`FLOCI_STORAGE_MODE=persistent`) |
| `prometheus-data` | named volume | séries temporelles |
| `grafana-data` | named volume | base SQLite de Grafana |
| `./observability/...` | bind mount `:ro` (compose) / `configs` (Swarm) | fichiers de configuration versionnés |
| `/tmp` | tmpfs | seul répertoire inscriptible de l'API et du worker (`read_only: true`) |

## Compose (dev) vs Swarm (prod)

| | `compose.yml` | `stack.yml` |
|---|---|---|
| Lancement | `docker compose up -d --build` | `./scripts/swarm-up.sh` |
| Images | construites localement (`build:`) | tirées de `localhost:5000` (ou GHCR) |
| Identifiants AWS | variables d'environnement | **Docker secrets** (`/run/secrets/…`) |
| Réseaux | bridge | overlay (`attachable`) |
| Replicas | 1 | api ×2, worker ×2 |
| Mises à jour | recréation du conteneur | rolling update `start-first` + rollback automatique |
| Config | bind mounts | `configs:` (immuables, nommées par hash) |
| Ordre de démarrage | `depends_on` + healthchecks | aucun : chaque service réessaie (restart policy) |

> ⚠️ Dans un Codespace, le Swarm n'a qu'**un seul nœud** : les réseaux overlay fonctionnent,
> mais on ne voit pas de vrai trafic inter-hôtes ni de rescheduling vers un autre nœud.
