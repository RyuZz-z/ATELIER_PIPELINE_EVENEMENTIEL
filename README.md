# Atelier — Pipeline événementiel en équipe : Docker, Swarm & Floci

[![ci](https://github.com/<owner>/<repo>/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/<owner>/<repo>/actions/workflows/ci.yml)

> **Équipes :** 4 étudiants (3 possible) · **Environnement :** GitHub Codespaces uniquement

Votre équipe va construire, sécuriser, observer et mettre en production une **mini-plateforme de traitement de fichiers pilotée par événements**, sur une infrastructure AWS **émulée localement par [Floci](https://github.com/floci-io/floci)** (le remplaçant libre de LocalStack).

Chaque membre possède **une brique** et en est responsable. Aucune brique ne fonctionne seule : le système ne passe au vert que si **toute l'équipe** a livré, relu et intégré son travail.

### 📖 Le contexte

> **École Nova** (école fictive) reçoit chaque année plus de 3 000 **rapports de stage** déposés par ses étudiants. Jusqu'ici, ils arrivaient par e-mail : pièces jointes perdues, versions modifiées après la date limite, contestations impossibles à trancher (« j'avais bien envoyé la bonne version ! »).
>
> La DSI confie à votre équipe la **plateforme de dépôt** :
>
> - l'étudiant dépose son fichier et reçoit **immédiatement** un numéro de dépôt (`job_id`), même le soir de la date limite, quand des centaines de rapports arrivent en même temps ;
> - en arrière-plan, chaque rapport est **archivé** (S3) et **contrôlé** : nombre de lignes, de mots et d'octets (un rapport de 12 mots est suspect) et une **empreinte SHA-256**, qui prouve plus tard que le fichier n'a pas été modifié depuis le dépôt ;
> - l'étudiant comme le service des stages consultent l'**état du dépôt** (`PENDING`, `DONE`, `FAILED`) ;
> - un fichier illisible ne doit **jamais** bloquer les autres dépôts : il est mis de côté pour examen (DLQ).
>
> La DSI n'a pas encore de compte AWS : tout est développé et testé sur **Floci**, qui émule S3, SQS et DynamoDB. Elle exige un service **sécurisé** (images minimales, non-root, secrets), **observable** (tableaux de bord pour le pic de la date limite), **livré par une CI** et **mis à jour sans coupure**.
>
> Votre équipe : un·e développeur·se **API** (le guichet de dépôt), un·e développeur·se **Worker** (le contrôle des rapports), un·e ingénieur·e **Plateforme** (l'infrastructure) et un·e ingénieur·e **CI & Ops** (la chaîne de livraison et la supervision).

### Vous connaissez déjà…

| Atelier précédent | Ce que vous réutilisez ici |
|---|---|
| Docker bases | `Dockerfile`, `docker compose`, volumes |
| Kubernetes + k3d + Portainer | replicas, rolling update, rollback, Portainer → ici avec **Docker Swarm** |
| Grafana + Prometheus + cAdvisor | scrape, PromQL, dashboards → ici **provisionnés en code** |
| OpenTelemetry + Jaeger | (bonus) propagation de traces API → worker |
| API-Driven (LocalStack) | S3, SQS, endpoint `:4566`, credentials factices → ici avec **Floci** |
| Git en équipe | issues, PR, reviews, releases → ici **obligatoires et notés** |

### Objectifs pédagogiques

À la fin de l'atelier, vous saurez :

- séparer les flux avec des **réseaux** (`front` / `back`) et persister les données avec des **named volumes** ;
- produire des **images minimales et sûres** : multi-stage, non-root, `cap_drop`, lecture seule, scan **Trivy** ;
- gérer des identifiants avec des **Docker secrets** ;
- instrumenter des services pour **Prometheus** et provisionner un dashboard **Grafana** ;
- écrire un pipeline **GitHub Actions** complet : lint → tests → build → scan → e2e → push ;
- déployer sur **Docker Swarm** avec rolling update, rollback automatique et **Portainer** ;
- **travailler en équipe** de façon traçable : contrat d'interface, CODEOWNERS, PR relues, gestion d'incident.

---

## 🏗️ Architecture

```mermaid
flowchart LR
    client(["🧑‍💻 Client"])
    subgraph front["🌐 réseau front"]
        api["API<br/>Flask :8000"]
        grafana["Grafana :3000"]
        prom["Prometheus :9090"]
    end
    subgraph back["🔒 réseau back"]
        floci[("Floci :4566<br/>S3 · SQS · DynamoDB")]
        worker["Worker<br/>:9100/metrics"]
        init["init (AWS CLI)"]
    end
    client -- "POST /upload · GET /status/id" --> api
    api -- "① put_object S3<br/>② put_item PENDING<br/>③ send_message SQS" --> floci
    worker -- "receive_message · get_object<br/>put_item DONE" --> floci
    init -. "bucket, queue + DLQ, table" .-> floci
    prom -- scrape --> api & worker
    grafana --> prom
```

1. Le client envoie un fichier à l'**API**, qui le range dans **S3**, note le job `PENDING` dans **DynamoDB** et publie un message dans **SQS**. Elle répond tout de suite `202` avec un `job_id`.
2. Le **worker** lit la queue, télécharge le fichier, compte lignes, mots et octets, calcule le SHA-256 et écrit le résultat (`DONE`) dans DynamoDB. Un message illisible part en **DLQ**.
3. Le client suit son job avec `GET /status/<job_id>`.
4. **Prometheus** collecte les métriques de l'API et du worker ; **Grafana** les affiche.

Détails : [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) · Contrat d'interface : [`docs/CONTRAT.md`](docs/CONTRAT.md) (à écrire ensemble !)

### Les quatre rôles

| Rôle | Possède | Livre | Vérifié par |
|---|---|---|---|
| **1. API** | `api/` | `app.py`, `Dockerfile` multi-stage non-root, tests | `./scripts/check.sh api` |
| **2. Worker** | `worker/` | `worker.py`, gestion d'erreurs `FAILED` / DLQ, `Dockerfile`, tests | `./scripts/check.sh worker` |
| **3. Plateforme** | `infra/`, `compose.yml`, `stack.yml` | init AWS idempotente, réseaux, volumes, durcissement, secrets, stack Swarm | `./scripts/check.sh infra` |
| **4. CI & Ops** | `.github/workflows/`, `observability/` | pipeline CI complet, Prometheus, dashboard Grafana | `./scripts/check.sh ops` |

> **Équipe de 3 :** une même personne prend les rôles **Plateforme** et **CI & Ops** (déclaré dans `EQUIPE.md`).

Dans le code, chaque tâche est marquée par un commentaire **`TODO(<rôle>)`** avec une consigne précise et un lien vers la doc :

```bash
grep -rn "TODO(api)" .        # remplacez api par votre rôle
```

---

## 🤝 Règles du jeu en équipe

> **« Ce qui n'est pas dans une PR n'existe pas. »** La note individuelle est calculée à partir de l'historique GitHub.

1. **Un rôle = un propriétaire.** `.github/CODEOWNERS` attribue chaque dossier ; vous pouvez toucher aux fichiers des autres, mais c'est **leur** review qui compte.
2. **Interdiction de pousser sur `main`.** Une branche par tâche (`feat/api-upload`, `fix/worker-dlq`…), puis une Pull Request.
3. **Chaque PR** : remplit le template, contient `Closes #<issue>` (une **issue**, pas le numéro d'une PR), a **≥ 1 review approuvée** et une **CI verte** avant le merge.
   **Aucun merge sans relecture**, même pour le propriétaire du dépôt : il est *Admin* et GitHub lui propose de contourner la protection (case *« Merge without waiting for requirements to be met »*, ou `gh pr merge --admin`). **Ne le faites jamais** : chaque PR mergée sans approbation d'un coéquipier est signalée à l'enseignant.

   <details><summary>Comment faire relire une PR ?</summary>

   - L'**auteur** ne peut pas approuver sa propre PR (GitHub ne propose alors que *Comment*) : c'est normal, il faut un **coéquipier**.
   - L'auteur choisit un relecteur : 🌐 sur la PR, *Reviewers* (colonne de droite) → un membre de l'équipe, idéalement le propriétaire du dossier dans `CODEOWNERS`. Ou 💻 `gh pr edit <n> --add-reviewer <login>`.
   - Le **relecteur** ouvre l'onglet *Files changed*, commente si besoin, puis *Review changes* → **Approve** (ou *Request changes*). Ou 💻 `gh pr review <n> --approve --body "Relu : … vérifié avec …"`.
   - Un coéquipier n'apparaît pas dans *Reviewers* ? Il n'a pas encore **accepté l'invitation** de collaborateur (🌐 lien reçu par e-mail ou `https://github.com/<owner>/<repo>/invitations`), ou il n'a pas été invité avec le rôle **Write** (*Settings → Collaborators*).
   - Une fois l'approbation et les checks verts, n'importe qui merge avec le bouton vert, sans contournement (💻 `gh pr merge <n> --merge --delete-branch`, **sans** `--admin`).

   </details>
4. **Commits conventionnels**, avec le rôle en *scope* (vérifié par la CI) :
   ```text
   type(scope): message
   type  ∈ feat, fix, docs, test, refactor, chore, ci, perf
   scope ∈ api, worker, infra, ci, ops, docs, team
   ```
   Exemples : `feat(api): add /status route` · `fix(worker): send poison messages to DLQ` · `ci(ci): add trivy scan`
5. **Reviews substantielles** : un « LGTM » seul ne compte pas. Posez une question, proposez une amélioration ou dites **ce que vous avez vérifié et comment** (une approbation de moins de 20 caractères, hors espaces, déclenche un rappel automatique sur la PR et est comptée par `./scripts/check.sh team`).
6. **Le contrat est la loi** : si vous devez changer un nom, un champ ou un code HTTP, c'est une PR sur `docs/CONTRAT.md` relue par les rôles concernés.

Dans les consignes : 💻 = terminal de **votre** Codespace · 🌐 = site github.com.

---

## Séquence 0 — Lancement (30 min)

**Objectifs** : un dépôt d'équipe protégé, des rôles déclarés, un contrat validé.

### 0.1 Le dépôt de l'équipe (une seule personne : le rôle CI & Ops)

1. 🌐 Sur la page de ce modèle : **`Use this template`** → **`Create a new repository`** → owner : votre compte, visibilité **Public** → **Create**. Pas de *New repository* vide ni de copie à la main : le dépôt doit contenir le code, les workflows et `CODEOWNERS` du modèle.
2. 🌐 *Settings → Collaborators* : ajoutez les autres membres (rôle **Write**). L'enseignant n'a pas besoin d'accès : le dépôt est public, il le note à partir de son historique.
3. 🌐 Dans le README, remplacez `<owner>/<repo>` du badge (dans une PR, plus tard).
4. 💻 Protégez `main` (PR obligatoire, 1 review, règles d'équipe vérifiées) depuis un Codespace sur ce dépôt :
   ```bash
   gh api -X PUT "repos/{owner}/{repo}/branches/main/protection" --input - <<'EOF'
   {
     "required_status_checks": { "strict": false, "contexts": ["hygiene"] },
     "enforce_admins": false,
     "required_pull_request_reviews": { "required_approving_review_count": 1, "dismiss_stale_reviews": true },
     "restrictions": null
   }
   EOF
   ```
   > [!NOTE]
   > Pour l'instant seul `hygiene` est exigé : la CI complète (`ci-ok`) ne peut pas être verte tant que les briques ne sont pas codées. Vous l'ajouterez en **séquence 2**. Le check n'est proposé par GitHub qu'après une première exécution du workflow. Si l'appel échoue (dépôt privé sans offre Team, ou token du Codespace sans droit admin : `Resource not accessible by integration`), faites-le dans 🌐 *Settings → Branches → Add classic branch protection rule* (cochez *Require a pull request*, 1 approbation, *Require status checks* → `hygiene`), ou connectez-vous avec votre propre compte : `unset GITHUB_TOKEN && gh auth login`, puis relancez la commande.
5. 💻 Créez l'issue à laquelle se rattachent les PR de la séquence 0 (elles contiendront `Refs #1`), **avant que quiconque n'ouvre de PR** : sinon le n° 1 est pris par une PR et `hygiene` refuse `Refs #1` :
   ```bash
   gh issue create --title "Constituer l'équipe" --body "Chaque membre ajoute sa ligne dans EQUIPE.md, son placeholder CODEOWNERS et sa fiche equipe/<login>.md."
   ```
   C'est la première issue du dépôt : elle porte le numéro **#1**. Les PR d'équipe la **référencent** (`Refs #1`) sans la fermer : `Closes #1` la fermerait dès la première PR mergée. Vous la fermerez vous-même quand **tous** les membres seront inscrits (`gh issue close 1`).

> [!WARNING]
> **Ne forkez pas** le dépôt de l'équipe : travaillez directement dedans (vous êtes collaborateurs). Les PR venant d'un fork attendent une approbation manuelle avant que la CI ne tourne, et ne comptent pas comme les autres dans la notation.
> De même, **pas de branche `develop`** : toutes les PR visent `main` (c'est elle qui est protégée, déployée et notée).

### 0.2 Chacun son Codespace (tout le monde)

🌐 Dans le dépôt de l'équipe : **`Code` → `Codespaces` → `Create codespace on main`**. Les outils (Docker, `gh`, `aws`, Trivy, hadolint, actionlint, ruff) s'installent tout seuls (2-3 min).

> [!TIP]
> Si votre quota le permet, choisissez une machine **4 cœurs** (`…` → *New with options*). Et **arrêtez votre Codespace en fin de séance** : 🌐 [github.com/codespaces](https://github.com/codespaces) → `…` → *Stop codespace*.

### 0.3 Votre première PR (tout le monde)

💻 Chacun, sur **sa** branche. `<login>` est votre **login GitHub exact** (celui de l'URL `github.com/<login>`, affiché par `gh api user -q .login`), pas votre prénom :

```bash
git switch -c chore/team-<login>
cp equipe/_exemple.md equipe/<login>.md        # puis complétez-la
# Remplacez VOTRE ligne (tableau de votre rôle) dans EQUIPE.md et VOTRE placeholder @LOGIN_… dans .github/CODEOWNERS
git add -A && git commit -m "chore(team): add <login> as <rôle>"
git push -u origin HEAD
gh pr create --title "chore(team): add <login> as <rôle>" --body "Refs #1"
```

C'est **tout le jeton** `@LOGIN_…` qui est remplacé, suffixe compris. Exemple pour `alice-m`, rôle API :

| Fichier | ❌ Faux | ✅ Juste |
|---|---|---|
| `.github/CODEOWNERS` | `@alice-m_API` · `@Alice` (prénom) · `alice-m` (sans `@`) | `/api/   @alice-m` |
| `EQUIPE.md` | `\| @LOGIN_API \| API \| Alice Martin \|` | `\| @alice-m \| API \| Alice Martin \|` |
| fiche | `equipe/Alice.md` | `equipe/alice-m.md` |

Chaque rôle a son propre bloc dans `EQUIPE.md` et dans `CODEOWNERS` : ne touchez qu'au vôtre, et les quatre PR se mergent sans conflit, dans n'importe quel ordre. **Équipe de 3** : la personne qui cumule remplit le tableau Plateforme avec `Plateforme, CI & Ops`, supprime le tableau CI & Ops et remplace aussi `@LOGIN_OPS` dans `CODEOWNERS`.

> [!IMPORTANT]
> Le check `hygiene` vérifie chaque PR : **tous** ses commits au format `type(scope): message` (pas de commit « Update … » fait depuis l'interface web de GitHub) et `Closes #<issue>` (ou `Refs #1`) dans la description, qui doit viser une **issue** existante. Il refuse les PR venant d'un fork. Sur une PR d'équipe, il vérifie aussi que vos logins existent sur GitHub, que **votre** login figure dans `EQUIPE.md` (sans `< >` autour du nom) et remplace **tous** vos placeholders de `CODEOWNERS`, que `equipe/<login>.md` existe, et que la PR ne fait **disparaître aucun coéquipier** (ligne ou fiche). S'il est rouge, lisez son log : il affiche le commit fautif et la commande pour corriger. La description d'une PR se modifie après coup (🌐 *Edit* sur la PR, ou `gh pr edit --body "Refs #1"`) et le check repart tout seul. Il se relance aussi tout seul après chaque merge sur `main`.

Faites relire votre PR par un autre membre, puis mergez. Partez toujours de `main` à jour (`git switch main && git pull` avant `git switch -c`), jamais de la branche d'un coéquipier. Conflit malgré tout (vous avez touché au bloc d'un autre) ? `git pull --rebase origin main`, résolvez en **gardant les deux lignes** (la sienne et la vôtre), poussez. Le relecteur vérifie dans *Files changed* qu'aucune ligne d'un coéquipier ne disparaît.

> [!NOTE]
> Sur ces PR, le workflow `ci` est **vert** : une PR qui ne touche que l'équipe ou la documentation (`EQUIPE.md`, `equipe/`, `CODEOWNERS`, `docs/`, `README.md`, `RENDU.md`) ne relance pas lint et tests. Sur les autres PR, et sur `main`, `ci` reste **rouge** tant que les briques ne sont pas codées (tests unitaires des stubs, hadolint) : c'est normal en séquences 0 et 1, seul `hygiene` est exigé.

### 0.4 Le contrat d'interface (toute l'équipe, 15 min)

> [!IMPORTANT]
> Commencez **après le merge de toutes les PR 0.3**. Tant qu'il reste un `@LOGIN_` sur `main`, `hygiene` refuse toute PR qui ne modifie pas l'équipe, celle du contrat comprise. Ne contournez pas : terminez d'abord la 0.3. Vous pouvez rédiger le contrat en attendant, mais n'ouvrez la PR qu'ensuite.

1. 🌐 **Une seule personne** crée l'issue : *Issues → New issue →* **📜 Contrat d'interface**. Les autres la **commentent**, sans en créer une autre.
2. Ensemble, remplissez `docs/CONTRAT.md` (bucket, queue, DLQ, table, format du message SQS, item DynamoDB, routes, métriques, secrets). Une personne ouvre la PR, **chacun la relit**.
3. Chaque membre commente l'issue « ✅ validé pour le rôle … » et coche **sa** case « Validé par » dans `docs/CONTRAT.md` (☐ → ☑). La PR `Closes #<issue>` : ne la mergez qu'une fois les **4 rôles** validés.
4. Créez une **issue par grosse tâche** de chaque rôle (au moins 4 au total) : elles seront fermées par vos PR.

> [!IMPORTANT]
> Tant que la ligne « Validé par » de `docs/CONTRAT.md` contient un ☐ sur `main`, `hygiene` refuse toute PR de **code** (`api/`, `worker/`, `infra/`, compose, workflows, `observability/`…) : le contrat d'abord, le code ensuite. Les PR d'équipe et de documentation passent. Les PR de code déjà ouvertes se relancent seules au merge du contrat.

> ✅ **Checkpoint 0** — `./scripts/check.sh team` : `EQUIPE.md` rempli, fiches présentes, plus de `@LOGIN_` dans CODEOWNERS. Le contrat est mergé.

---

## Séquence 1 — Composants (1 h 30)

**Objectifs** : chaque rôle construit sa brique dans son Codespace, contre Floci lancé via compose. **Jalon : tous les services `healthy`.**

```bash
docker compose up -d --build          # lance tout (Floci, init, api, worker, prometheus, grafana)
docker compose ps                     # STATUS : healthy ?
./scripts/check.sh <votre rôle>       # votre score
```

> [!IMPORTANT]
> Les rôles dépendent les uns des autres : le worker ne reçoit rien tant que l'init (Plateforme) n'a pas créé la queue, et l'API ne répond pas `ok` sans bucket. **Plateforme : livrez `init-aws.sh` en premier** (≈ 20 min), puis le durcissement. Les autres : commencez par les tests unitaires (`pytest`, sans Floci, grâce à `moto`).

### Rôle API — `api/`

1. Métriques Prometheus (`uploads_total`, `http_requests_total{route,code}`, `upload_bytes`) et le hook `after_request`.
2. `POST /upload` : S3 → DynamoDB `PENDING` → SQS, **dans cet ordre**, puis `202`.
3. `GET /status/<job_id>` (`404` si inconnu) et `GET /healthz` (vérifie Floci).
4. `Dockerfile` **multi-stage**, utilisateur **10001**, `HEALTHCHECK`, `ARG APP_VERSION`. Comparez `docker history` avant/après.
5. 💻 `cd api && pytest -q` doit passer.

### Rôle Worker — `worker/`

1. Métriques (`jobs_processed_total`, `jobs_failed_total`, `job_processing_seconds`).
2. `compute_stats()` puis `process()` : lire le message, télécharger le fichier, écrire l'item `DONE`.
3. `handle()` : succès → `delete_message` ; fichier absent → `FAILED` ; message illisible → retry puis **DLQ**. **Le worker ne doit jamais planter.**
4. Boucle de long polling et arrêt propre sur `SIGTERM` (testez : `docker compose stop worker` doit prendre < 15 s).
5. `Dockerfile` multi-stage non-root avec `HEALTHCHECK` sur `:9100/metrics`. 💻 `cd worker && pytest -q`.

### Rôle Plateforme — `infra/`, `compose.yml`

1. `infra/init/init-aws.sh` **idempotent** : bucket, DLQ, queue + `RedrivePolicy` (`maxReceiveCount=3`), table. Testez : `docker compose run --rm init` deux fois de suite.
2. Réseaux `front` / `back` : le **worker n'est pas sur `front`**, Floci non plus.
3. Named volumes `floci-data`, `prometheus-data`, `grafana-data` + persistance Floci (`FLOCI_STORAGE_MODE`).
4. Durcissement `api` / `worker` : `user: "10001"`, `cap_drop: [ALL]`, `read_only: true` + `tmpfs: [/tmp]`, `no-new-privileges`.

### Rôle CI & Ops — `.github/workflows/`, `observability/`

1. Prometheus : jobs `api` et `worker` dans `observability/prometheus/prometheus.yml` → 🌐 port 9090, *Status → Targets* tout `UP`.
2. Dashboard Grafana provisionné (`observability/grafana/dashboards/pipeline.json`) : **≥ 4 panels** utiles (débit d'uploads, requêtes par code HTTP, jobs traités/échoués, latence p95 de traitement…). Construisez-le dans l'UI (admin/admin), puis *Export → JSON* dans le fichier. **Titres sans accents** (dashboard et panels : « Requetes par code HTTP ») : Grafana les envoie dans des en-têtes HTTP que le proxy des ports Codespaces rejette, et les panels restent vides (vérifié par `python3 scripts/grafana-titles.py`, en CI et par `check.sh ops`).
3. Commencez `ci.yml` : jobs `build` (images en artefacts) et `scan` (Trivy).

> ✅ **Checkpoint 1** — `docker compose ps` : api, worker, floci `healthy`, init `Exited (0)`. Chaque membre a ≥ 1 PR mergée. `./scripts/check.sh <rôle>` ≥ 70 % pour chaque rôle.

---

## Séquence 2 — Intégration & CI (1 h 15)

**Objectif** : le pipeline complet passe au **vert sur `main`**. C'est l'objectif de toute l'équipe : la CI est le seul endroit où le système entier est testé à partir du code mergé de tous.

```mermaid
flowchart LR
    lint --> e2e
    tests["unit-tests<br/>(api, worker)"] --> e2e
    build["build<br/>(api, worker)"] --> scan["scan Trivy<br/>CRITICAL = ❌"] --> e2e["e2e<br/>compose + tests/e2e.sh"] --> push["push GHCR<br/>(main, tags v*)"]
```

| Job | Contenu attendu |
|---|---|
| `lint` | `ruff`, `hadolint`, `yamllint` (fourni) |
| `unit-tests` | `pytest` en matrice `api` / `worker` (fourni) |
| `build` | `docker/build-push-action`, cache GHA, image exportée en artefact |
| `scan` | `aquasecurity/trivy-action` épinglé, SARIF dans l'onglet *Security*, puis **bloquant** : `severity: CRITICAL`, `ignore-unfixed: true`, `exit-code: 1` |
| `e2e` | `docker compose up -d --build --wait` → `tests/e2e.sh` → logs si échec → `down -v` |
| `push` | **uniquement sur `main`** après e2e vert : `ghcr.io/<owner>/<repo>/api` et `/worker`, tags `sha-xxxxxxx` + `latest` (semver sur tag `v*`) |
| `ci-ok` | agrège les résultats : c'est **le** check obligatoire de `main` (fourni, avec le job `changes` qui le rend vert sur les PR équipe/doc) |

- **Tout le monde** : lancez `tests/e2e.sh` en local avant de pousser ; corrigez ce que la CI révèle **dans la PR du rôle concerné**.
- **API & Worker** : faites passer `ruff` et `hadolint` sur vos fichiers.
- **Plateforme** : relisez le job `e2e` (c'est votre compose qui tourne en CI).
- **CI & Ops** : `pr-hygiene.yml` est fourni ; lisez-le et expliquez-le à l'équipe.

Dès que `main` est vert, **rendez la CI obligatoire** (CI & Ops) :

```bash
gh api -X PATCH "repos/{owner}/{repo}/branches/main/protection/required_status_checks" \
  --input - <<<'{"strict": false, "contexts": ["ci-ok", "hygiene"]}'
```

> ✅ **Checkpoint 2** — Badge vert sur `main`, `ci-ok` obligatoire. Onglet 🌐 *Packages* : images `api` et `worker` publiées. `./scripts/check.sh ops` au maximum.

---

## Séquence 3 — Production Swarm (1 h)

**Objectifs** : déployer la même application sur **Docker Swarm**, avec secrets, replicas, rolling update et rollback.

> [!NOTE]
> Pourquoi Swarm ? `docker compose` ne sait ni répartir des replicas, ni mettre à jour sans coupure, ni gérer des **secrets** : les **Docker secrets n'existent qu'en mode Swarm**. C'est une des raisons de passer à un orchestrateur.

Un seul membre lance la stack **dans son Codespace** et partage son écran ; les autres suivent dans Portainer et Grafana (onglet PORTS → visibilité *Public* le temps de la séquence), puis on tourne.

### 3.1 Déployer (Plateforme)

1. Complétez `stack.yml` (`TODO(infra)`) : secrets, durcissement, `deploy` (2 replicas, `update_config` `start-first` + `failure_action: rollback`, `rollback_config`).
2. 💻 `./scripts/swarm-up.sh` : Swarm 1 nœud, registry locale `localhost:5000`, build + push, `docker secret create`, `docker stack deploy`.
3. 💻 `docker stack services pipeline` · `docker service ps pipeline_api` · `tests/e2e.sh`.
4. 💻 Vérifiez le secret **dans** un conteneur : `docker exec $(docker ps -qf name=pipeline_api | head -1) ls -l /run/secrets`.

### 3.2 Rolling update sans coupure (API)

```bash
# Terminal 1 : on observe la version servie
while true; do curl -s localhost:8000/healthz; echo; sleep 0.5; done
# Terminal 2 : nouvelle version
TAG=1.1.0 docker compose build api && TAG=1.1.0 docker compose push api
docker service update --image localhost:5000/pipeline-api:1.1.0 pipeline_api
```

Observez dans le terminal 1 et dans 🌐 Portainer (port 9000) les versions coexister, puis basculer. **Aucune erreur ne doit apparaître.**

### 3.3 Rollback automatique (API + Plateforme)

```bash
printf 'FROM localhost:5000/pipeline-api:1.1.0\nCMD ["false"]\n' | docker build -t localhost:5000/pipeline-api:broken -
docker push localhost:5000/pipeline-api:broken
docker service update --image localhost:5000/pipeline-api:broken pipeline_api
docker service inspect pipeline_api --format '{{.UpdateStatus.State}} {{.Spec.TaskTemplate.ContainerSpec.Image}}'
```

Attendu : `rollback_completed` et retour à `1.1.0`, **sans** que le terminal 1 ne voie d'erreur.

### 3.4 Sous charge (Worker + CI & Ops)

```bash
./scripts/load.sh 200 8
```

Dans Grafana : le débit monte, les **deux** replicas du worker se partagent les jobs (panel par `instance`). En Swarm, Prometheus découvre chaque replica via `tasks.api` / `tasks.worker` (`prometheus.swarm.yml`).

> ✅ **Checkpoint 3** — `docker stack services pipeline` : api `2/2`, worker `2/2`. Rolling update et rollback démontrés (copiez les commandes et sorties dans `RENDU.md`, question E1). Puis 💻 `./scripts/swarm-down.sh` et `docker compose up -d` pour revenir en mode dev.

---

## Séquence 4 — Incident (30 min)

Vous déclenchez **vous-mêmes** une panne tirée au sort dans votre « production » : vous ne savez ni laquelle, ni quand elle arrive. Mode d'emploi complet, rôles, indices et exemple de post-mortem : **[`docs/INCIDENT.md`](docs/INCIDENT.md)**.

1. 💻 Stack lancée (`docker compose up -d`), un membre lance `./scripts/incident.sh` ; un autre est **responsable de l'incident**.
2. **Détecter** : uploads de test réguliers (`./scripts/load.sh 5 1`), Grafana, Prometheus *Targets*, logs.
3. 🌐 Ouvrir une issue avec le template **🚨 Incident** et noter la chronologie.
4. **Diagnostiquer** ensemble. Bloqués ? `./scripts/incident.sh hint` (3 indices au maximum, comptés au débrief).
5. **Réparer**, puis **corriger par une PR** relue qui empêche ou détecte plus tôt la même panne (`fix(<scope>): …`, `Closes #<incident>`).
6. Rédiger le **post-mortem** dans `RENDU.md` (section 6), puis `./scripts/incident.sh reveal` et `reset`.

> [!TIP]
> La séquence 5 ne dépend pas de l'incident : si vous bloquez, faites la release en parallèle.

---

## Séquence 5 — Release (15 min)

1. 💻 `git switch main && git pull && git tag -a v1.0.0 -m "v1.0.0" && git push origin v1.0.0`
2. 🌐 La CI publie les images `1.0.0` sur GHCR. Créez la **release** : *Releases → Draft a new release* → `v1.0.0` → *Generate release notes*, complétez (ce qui marche, limites connues, contributeurs).
3. **Démo de 3 min** à l'enseignant : un upload, son statut, le dashboard, le badge vert, et une PR dont vous êtes fiers.

> ✅ **Checkpoint final** — `./scripts/check.sh all`

---

## ⭐ Bonus (au choix, notés à part)

| Bonus | Idée |
|---|---|
| **Kubernetes** | Même stack sur k3d (déjà installé) : Deployments, Services, Secret, ConfigMap, Ingress. `kompose` est autorisé comme point de départ, pas comme rendu. |
| **Traces** | OpenTelemetry API → worker : propagez le contexte via un *message attribute* SQS (`traceparent`), visualisez la trace complète dans Jaeger. |
| **Terraform** | Remplacez `init-aws.sh` par du Terraform (provider AWS pointé vers Floci, voir la doc Floci). |
| **Distroless** | Image worker sur une base distroless ou `chainguard/python`, la plus petite possible (objectif < 100 Mo), sans shell. |

---

## 📦 Livrables

- [ ] Le **dépôt de l'équipe** (public) avec la CI **verte sur `main`**
- [ ] `EQUIPE.md`, une fiche `equipe/<login>.md` par membre, `docs/CONTRAT.md` validé
- [ ] `RENDU.md` complet (questions par rôle, questions d'équipe, post-mortem)
- [ ] Le tag et la **release `v1.0.0`**, images publiées sur GHCR
- [ ] L'**URL du dépôt** envoyée à l'enseignant
- [ ] **Codespaces arrêtés** 🛑

## 🧮 Barème (sur 20)

| Partie | Critère | Points |
|---|---|---|
| **Équipe (8 pts)** | Test e2e fonctionnel (`tests/e2e.sh` vert en CI) | 2 |
| | CI verte sur `main` avec scan Trivy bloquant | 2 |
| | Déploiement Swarm + rolling update + rollback démontrés | 2 |
| | Gestion de l'incident + post-mortem | 1 |
| | Qualité de `README` / `RENDU.md` | 1 |
| **Individuel (12 pts)** | Score `./scripts/check.sh <votre rôle>` | 6 |
| | Qualité de vos PR et commits (taille, messages, description, `Closes #`) | 3 |
| | Qualité des reviews que vous avez faites aux autres | 3 |

> La part individuelle s'appuie sur l'historique GitHub (commits, PR, reviews, issues) : un travail non tracé ne peut pas être noté.

## 🧯 Dépannage

Voir [`docs/DEPANNAGE.md`](docs/DEPANNAGE.md) : Codespaces, ports, Floci, Swarm, CI.
