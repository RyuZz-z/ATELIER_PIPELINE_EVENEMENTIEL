# 🧯 Dépannage

Commencez toujours par : `docker compose ps -a` puis `docker compose logs <service> --tail 50`.

## Codespaces

| Symptôme | Cause probable | Solution |
|---|---|---|
| Une URL `*.app.github.dev` renvoie 401/404 | port privé ou pas encore transféré | onglet **PORTS** → clic droit → *Port Visibility* ; ou rouvrir l'URL depuis l'onglet |
| `docker: Cannot connect to the Docker daemon` | docker-in-docker pas encore démarré | attendre 30 s ; sinon *Rebuild Container* |
| Le Codespace est très lent / builds interminables | machine 2 cœurs, toute la stack + Swarm | `docker compose down` avant `swarm-up.sh` ; préférer une machine 4 cœurs |
| « Quota Codespaces épuisé » | Codespaces laissés allumés | [github.com/codespaces](https://github.com/codespaces) → *Stop codespace* en fin de séance |
| `check.sh` met longtemps la première fois | création du venv pytest dans `~/.cache` | normal, une seule fois |
| `gh api …/protection` : `Resource not accessible by integration` (403) | `gh` utilise le jeton du Codespace, sans droit admin | propriétaire du dépôt : `unset GITHUB_TOKEN && gh auth login`, ou 🌐 *Settings → Branches → Add classic branch protection rule* |
| Grafana : dashboard et dossier présents, mais panels vides ; requêtes `/api/ds/query` en **400** à corps vide (console du navigateur) | titre de dashboard ou de panel **accentué** : Grafana l'envoie dans les en-têtes `X-Dashboard-Title` / `X-Panel-Title`, que le proxy des ports Codespaces rejette (Grafana, lui, les accepte : `curl` sur `localhost:3000` passe) | titres en ASCII (« Requetes », « Jobs traites ») ; `python3 scripts/grafana-titles.py` liste les titres fautifs |
| Grafana : ni datasource ni dashboard, `permission denied` dans `docker compose logs grafana` | fichiers d'`observability/` illisibles par l'utilisateur de Grafana (472) | `chmod -R a+rX observability && docker compose up -d --force-recreate grafana` |

## Floci / AWS

| Symptôme | Cause probable | Solution |
|---|---|---|
| Le worker reçoit `QueueUrl=http://localhost:4566/...` et n'arrive pas à lire la queue | `FLOCI_HOSTNAME` absent | `FLOCI_HOSTNAME: floci` dans le service floci |
| `NoCredentialsError` dans l'API ou le worker | ni secret ni variable d'env | compose : `AWS_ACCESS_KEY_ID=test` ; Swarm : `docker secret ls`, et le **nom** du secret = celui lu par le code |
| `QueueDoesNotExist` / `NoSuchBucket` | le service `init` a échoué | `docker compose logs init` ; relancer `docker compose run --rm init` |
| `init` exit 254 sur `create-queue` | `create-queue` avec des attributs différents d'une queue existante | appliquer les attributs avec `set-queue-attributes` (idempotent) |
| Les données disparaissent après `down` | mode mémoire ou `down -v` | `FLOCI_STORAGE_MODE=persistent` + volume `floci-data` ; ne pas utiliser `-v` |
| Utiliser l'AWS CLI depuis le terminal | — | `aws --endpoint-url http://localhost:4566 sqs list-queues` (variables déjà définies dans le Codespace) |

## Images & sécurité

| Symptôme | Cause probable | Solution |
|---|---|---|
| `PermissionError` au démarrage (read-only file system) | l'appli écrit hors de `/tmp` | écrire dans `/tmp` (tmpfs) uniquement |
| gunicorn : `No usable temporary directory found` | `read_only: true` sans tmpfs `/tmp` | compose : `tmpfs: [/tmp]` ; **Swarm : `tmpfs:` est ignoré**, utiliser `volumes: - {type: tmpfs, target: /tmp}` |
| Healthcheck `unhealthy` alors que l'appli marche | `curl` absent de l'image slim | healthcheck en Python (`urllib.request`) |
| Trivy rouge en CI | CVE CRITICAL corrigée dans une version plus récente de la base | mettre à jour le tag de l'image de base (épinglé !) |
| hadolint DL3008/DL3013 | paquets non épinglés | épingler, ou justifier avec `# hadolint ignore=…` |

## Swarm

| Symptôme | Cause probable | Solution |
|---|---|---|
| `could not choose an IP address to advertise` | plusieurs interfaces réseau | `docker swarm init --advertise-addr 127.0.0.1` (fait par `swarm-up.sh`) |
| `No such image: localhost:5000/...` | image pas poussée dans la registry locale | `docker compose build && docker compose push` (fait par `swarm-up.sh`) |
| `failed to update config ...: only updates to Labels are allowed` | un `config` Swarm est immuable | `swarm-up.sh` nomme les configs avec un hash du contenu (`CFG_HASH`) |
| `secret not found: aws_access_key_id` | secrets non créés | `docker secret ls` ; relancer `swarm-up.sh` |
| `bind: address already in use` sur 8000/3000/9090 | la stack compose tourne encore | `docker compose down` (fait par `swarm-up.sh`) |
| Service bloqué en `0/2`, tâches `Failed` | voir l'erreur exacte | `docker service ps --no-trunc pipeline_api` puis `docker service logs pipeline_api` |
| Service à `0/2`, tâches `Complete` (pas `Failed`), jamais relancées | conteneur tué car *unhealthy*, sorti en code 0, avec `restart_policy: on-failure` | `restart_policy: {condition: any}` pour les services longue durée |
| Portainer : « timed out for security purposes » | compte admin non créé dans les 5 min | `docker service update --force pipeline_portainer` |
| Le rolling update ne revient pas en arrière | `failure_action` absent ou `monitor` trop court | `update_config: {failure_action: rollback, monitor: 30s}` |

## CI GitHub Actions

| Symptôme | Cause probable | Solution |
|---|---|---|
| `pr-hygiene` rouge : commits non conformes | message hors convention | `git rebase -i origin/main` → `reword` → `git push --force-with-lease` |
| `pr-hygiene` rouge : `Closes #` absent | description de PR (ligne du template non remplie, `Closes #NUMERO_5`…) | éditer la description : `Closes #12` (chiffres seuls), le job se relance |
| `pr-hygiene` rouge : « #N est une Pull Request » | le numéro de la PR au lieu de celui de l'issue | `Closes #<numéro de l'issue>` (onglet *Issues*) ; séquence 0 : `Refs #1` |
| `pr-hygiene` rouge : « cette PR vient d'un fork » | invitation de collaborateur non acceptée | accepter l'invitation, pousser la branche dans le dépôt de l'équipe, rouvrir la PR |
| `pr-hygiene` toujours rouge après le merge des PR d'équipe | ancien résultat | il se relance seul (workflow `hygiene-rerun`) ; sinon *Re-run jobs* sur la PR |
| PR mergée alors que `hygiene` était rouge | `hygiene` n'est pas un check obligatoire de `main` | refaire la commande de protection de la séquence 0.1 ; `./scripts/check.sh team` le vérifie |
| `pr-hygiene` rouge : « n'est pas un login GitHub » | placeholder mal remplacé (`@alice_API`, prénom, login sans `@`) | tout le jeton `@LOGIN_…` devient `@<login exact>` (README 0.3) |
| `pr-hygiene` rouge : « Votre login … n'est pas dans EQUIPE.md / CODEOWNERS » | ligne de l'équipe ou placeholder oublié | remplacez **votre** ligne de `EQUIPE.md` et **tous** vos placeholders de CODEOWNERS |
| `pr-hygiene` rouge : « ce compte GitHub n'existe pas » | faute de frappe dans un login | `gh api users/<login>` ; votre login exact : `gh api user -q .login` |
| `pr-hygiene` rouge : « Placeholders @LOGIN_ restants sur main » | une PR 0.3 n'est pas encore mergée | mergez toutes les PR d'équipe : le check se relance ensuite tout seul |
| `pr-hygiene` rouge : « Validé par » | contrat pas validé par les 4 rôles, ou ligne supprimée | gardez la ligne « Validé par » ; chaque rôle remplace sa case ☐ par ☑ |
| `pr-hygiene` rouge : « Contrat d'interface non validé sur main » | PR de code ouverte avant le merge du contrat (séquence 0.4) | mergez d'abord la PR de `docs/CONTRAT.md` validée par les 4 rôles : le check de la PR de code se relance seul |
| `pr-hygiene` rouge : « votre placeholder @LOGIN_… reste » | rôle déclaré dans `EQUIPE.md` sans son placeholder remplacé (équipe de 3 : `@LOGIN_INFRA` **et** `@LOGIN_OPS`) | remplacez dans `CODEOWNERS` chaque placeholder des rôles que vous déclarez |
| `pr-hygiene` rouge : « retirez les chevrons » | nom laissé entre `< >` dans `EQUIPE.md` | `\| @alice-m \| API \| Alice Martin \|` |
| `pr-hygiene` rouge : « @x a disparu » / « fiche d'un coéquipier » | branche partie d'une autre branche, ou conflit résolu en écrasant la ligne d'un coéquipier | repartir de `main` à jour : `git fetch origin && git reset --soft origin/main`, ne garder que **votre** ligne, vos placeholders et **votre** fiche ; départ réel d'un membre : « Retire @x » dans la description |
| `pr-hygiene` rouge : « la ligne de @x passe à un autre login » | ligne d'un coéquipier réécrite avec un autre compte (second compte, compte créé pour l'occasion) | chacun garde **un seul** login, celui de ses PR et reviews : annulez la modification. Départ réel d'un membre : « Retire @x » dans la description |
| `pr-hygiene` rouge : « cette PR efface N réponse(s) » (RENDU.md) ou « décoche N validation(s) » (contrat) | branche partie d'un vieux `main`, ou conflit résolu en gardant « … » / ☐ | `git fetch origin && git checkout origin/main -- RENDU.md` (ou `docs/CONTRAT.md`), remettez **seulement** votre réponse, commit, push. Contrat modifié exprès : « Revalidation du contrat » dans la description |
| Job `push` rouge : `unknown blob` (ou `500` / `timeout`) sur GHCR | erreur passagère du registre | relancez : `gh run rerun --failed <id>` (id : `gh run list --branch main -L 1`) |
| `incident.sh` : « lancez d'abord la stack » / la panne n'arrive jamais | stack arrêtée, ou lancée dans le Codespace d'un autre membre | lancez le script dans le Codespace où tourne la stack ; la panne arrive 1 à 4 min après (`cat .git/incident.log` en cas d'erreur) |
| L'enseignant annonce un correctif du modèle, ou une vérification décrite ici n'existe pas dans votre dépôt | dépôt créé avant le correctif | rôle CI & Ops : `./scripts/sync-template.sh --dry-run`, puis sans `--dry-run` (ouvre une PR à faire relire). Script absent : `git fetch https://github.com/<owner>/<modèle> main && git show FETCH_HEAD:scripts/sync-template.sh > /tmp/sync.sh && bash /tmp/sync.sh` |
| `pr-hygiene` rouge : « #N n'existe pas » alors que l'issue vient d'être créée | résultat calculé avant la création de l'issue | il se relance seul à la création d'une issue (`hygiene-rerun`) ; sinon *Re-run all jobs* |
| Commentaire « approbation de N caractères » sur une PR | approbation sans explication (« LGTM ») | *Review changes → Comment* : dites ce que vous avez vérifié et comment |
| Upload SARIF en échec | code scanning désactivé (dépôt privé) | dépôt public, ou ignorer (l'étape est `continue-on-error`) |
| Push GHCR `denied` | permissions du token | `permissions: packages: write` sur le job, et *Settings → Actions → Workflow permissions* |
| e2e rouge en CI mais vert en local | ordre de démarrage, timeout | lire l'étape « Logs en cas d'échec » ; `--wait-timeout` |

## Commandes utiles

```bash
docker compose ps -a                         # état + healthchecks
docker compose logs -f worker                # suivre les logs
docker compose run --rm init                 # rejouer l'init (idempotent)
aws --endpoint-url http://localhost:4566 sqs get-queue-attributes \
  --queue-url http://localhost:4566/000000000000/jobs-dlq --attribute-names All
docker inspect --format '{{json .NetworkSettings.Networks}}' pipeline-worker-1
docker stack services pipeline && docker service ps pipeline_api --no-trunc
```
