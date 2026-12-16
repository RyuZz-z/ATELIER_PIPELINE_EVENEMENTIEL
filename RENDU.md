# 📝 Rendu de l'équipe

> Chaque section est rédigée par le(s) titulaire(s) du rôle, **dans une PR relue par un autre
> membre**. Réponses courtes et précises : 3 à 6 lignes, avec une commande ou un extrait de
> code quand c'est utile. Le post-mortem est rédigé ensemble.

**Équipe** : … · **Dépôt** : … · **Release** : `v1.0.0`

---

## 1. Rôle API — @…

**Q1.** Pourquoi `POST /upload` renvoie-t-il `202 Accepted` et pas `200 OK` ? Que doit faire le client ensuite ?

> …

**Q2.** Dans quel ordre l'API écrit-elle dans S3, DynamoDB et SQS ? Que se passerait-il si on envoyait le message SQS **avant** d'écrire `PENDING` ?

> …

**Q3.** Comment l'API obtient-elle ses identifiants AWS en compose, puis en Swarm ? Pourquoi garder un « repli » sur les variables d'environnement ?

> …

**Q4.** Comparez `docker history` de votre image avant / après le multi-stage. Qu'est-ce qui a disparu de l'image finale, et pourquoi la taille ne baisse-t-elle pas autant qu'espéré ?

> …

## 2. Rôle Worker — @selyanboudia92-afk

**Q1.** Que se passe-t-il si le worker plante **entre** `receive_message` et `delete_message` ? Le fichier est-il perdu ? Peut-il être traité deux fois ?

> Rien n'est perdu : `receive_message` ne supprime pas le message, il le rend seulement invisible pendant le *visibility timeout*. Sans `delete_message`, il redevient visible et un worker (le même redémarré, ou l'autre replica) le reprend. Le fichier reste dans S3. Il peut donc être traité **deux fois** (livraison *at-least-once*) : c'est sans danger car le traitement est **idempotent**, le second `put_item` réécrit le même item `DONE` avec les mêmes `lines`/`words`/`bytes`/`sha256` (seul `processed_at` change).

**Q2.** Quelle différence faites-vous entre une erreur « définitive » (→ `FAILED`) et une erreur « passagère » (→ retry puis DLQ) ? Donnez un exemple de chaque.

> Une erreur **définitive** ne disparaîtra pas en réessayant : le fichier S3 n'existe pas (`NoSuchKey`). Le worker lève `PermanentError`, écrit `status=FAILED` avec `error="fichier introuvable : s3://…"`, puis supprime le message : l'étudiant voit tout de suite l'échec. Une erreur **passagère** peut réussir plus tard : Floci injoignable, timeout. Le worker remet la visibilité à 0 (`change_message_visibility`) pour un nouvel essai. Un message illisible (JSON invalide) suit le même chemin : après `maxReceiveCount=3` réceptions, SQS le déplace dans `jobs-dlq` pour examen, sans jamais bloquer les autres messages.

**Q3.** Pourquoi un long polling (`WaitTimeSeconds=10`) plutôt qu'une boucle `receive_message` + `sleep(1)` ?

> Avec le long polling, la requête reste ouverte jusqu'à 10 s et rend la main **dès** qu'un message arrive : pas de latence ajoutée (jusqu'à 1 s avec `sleep(1)`) et environ 10 fois moins d'appels quand la queue est vide (6 requêtes/min au lieu de 60, moins de coût sur un vrai AWS). Il interroge aussi tous les serveurs SQS, donc moins de réponses vides à tort. Contrepartie : un `SIGTERM` peut attendre la fin du poll en cours, d'où `stop_grace_period: 15s` (> 10 s).

**Q4.** Avec 2 replicas du worker en Swarm, comment SQS évite-t-il qu'un même message soit traité par les deux en même temps ? Montrez-le avec une requête PromQL.

> Quand un replica reçoit un message, SQS le rend **invisible** aux autres pendant le *visibility timeout* : l'autre replica reçoit d'autres messages. Les deux se partagent donc la charge sans doublon (hors plantage, voir Q1). Pendant `./scripts/load.sh 200 8` :
>
> ```promql
> sum by (instance) (rate(jobs_processed_total[1m]))
> ```
>
> On voit deux courbes (une par replica, découvertes via `tasks.worker`) d'environ la moitié du débit chacune, et leur somme `sum(increase(jobs_processed_total[10m]))` vaut le nombre d'uploads : aucun job n'est compté deux fois.

## 3. Rôle Plateforme — @…

**Q1.** Pourquoi le worker n'est-il **pas** sur le réseau `front` ? Quel risque concret cela évite-t-il ?

> …

**Q2.** Named volume ou bind mount : lequel avez-vous utilisé pour quoi, et pourquoi ?

> …

**Q3.** Pourquoi `docker stack deploy` a-t-il besoin d'une registry, alors que `docker compose` non ?

> …

**Q4.** Les Docker secrets n'existent qu'en mode Swarm. Où se trouve le secret dans le conteneur, et en quoi est-ce mieux qu'une variable d'environnement ?

> …

## 4. Rôle CI & Ops — @…

**Q1.** Pourquoi scanner l'image **avant** de la pousser sur GHCR, et pas après ?

> …

**Q2.** Pourquoi la protection de `main` exige-t-elle le job `ci-ok` plutôt que directement `e2e` ? (Indice : que vaut un job *sauté* pour GitHub ?)

> …

**Q3.** Pourquoi Prometheus utilise-t-il `tasks.api` en Swarm et pas `api` ?

> …

**Q4.** Collez une capture (ou la requête PromQL) du panel Grafana le plus utile pendant `./scripts/load.sh`, et expliquez ce qu'il montre.

> …

## 5. Questions d'équipe

**E1.** Décrivez le rolling update de l'API (version affichée par `/healthz` avant/après) et le rollback sur l'image cassée : commandes, durée, y a-t-il eu une coupure ?

> …

**E2.** Quelle modification du contrat (`docs/CONTRAT.md`) avez-vous dû négocier entre rôles ? Lien vers l'issue ou la PR.

> …

**E3.** Quelle review vous a fait trouver un vrai problème ? Lien vers le commentaire.

> …

**E4.** Si vous deviez passer de 1 à 3 nœuds Swarm, que faudrait-il changer (registry, volumes, Floci…) ?

> …

## 6. Post-mortem d'incident (séquence 4)

| | |
|---|---|
| Issue | #… |
| PR de correction | #… |
| Détecté à / résolu à | … / … |

**Résumé** (2 lignes, compréhensible par un non-technicien) :

> …

**Chronologie** :

| Heure | Événement |
|---|---|
| | |

**Cause racine** (les « 5 pourquoi ») :

> …

**Ce qui a bien marché / ce qui a mal marché** :

> …

**Actions pour que ça ne se reproduise pas** (avec un responsable chacune) :

- [ ] …
