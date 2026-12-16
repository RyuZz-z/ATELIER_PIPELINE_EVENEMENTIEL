# 🚨 Séquence 4 — Jouer un incident en équipe (30 min)

Personne n'attend la panne de l'extérieur : **l'équipe la déclenche elle-même**. Un script tire au sort
une panne parmi quatre et l'injecte dans votre « production » (la stack qui tourne), après un délai
aléatoire. Même la personne qui le lance ne sait ni laquelle, ni quand. Le dépôt n'est pas modifié.

Il faut que la stack tourne dans **un** Codespace : `docker compose up -d` (ou `./scripts/swarm-up.sh` si votre
Swarm de la séquence 3 tourne encore). Une seule des deux à la fois : 2 cœurs et 8 Go suffisent, pas pour les deux.

## Les rôles (5 min)

| Qui | Fait quoi |
|---|---|
| **Déclencheur** (le rôle Worker, ou celui qui a le moins mergé) | lance la panne dans le Codespace où tourne la stack, puis diagnostique avec les autres |
| **Responsable de l'incident** (un autre membre) | ouvre l'issue, tient la chronologie, décide quand demander un indice |
| **Tout le monde** | surveille, diagnostique, relit la PR de correction, écrit le post-mortem |

## Déroulé

1. **Déclencher** (le déclencheur, Codespace où tourne la stack) :
   ```bash
   ./scripts/incident.sh
   ```
2. **Surveiller** : dans un terminal, un upload de test par minute, et Grafana (port 3000) ouvert :
   ```bash
   while true; do ./scripts/load.sh 5 1; sleep 60; done
   ```
   Regardez aussi Prometheus → *Targets* (port 9090) et les logs : `docker compose logs -f api worker`
   (Swarm : `docker service logs -f pipeline_worker`).
3. **Détecter** : dès que quelque chose cloche (erreur 500, jobs bloqués en `PENDING`, courbe à plat,
   erreurs dans les logs…), le responsable ouvre une issue avec le template **🚨 Incident** et note l'heure.
4. **Diagnostiquer** ensemble. Commandes utiles : `docker compose ps`, `docker service ps --no-trunc <service>`,
   logs, `aws --endpoint-url http://localhost:4566 sqs list-queues` / `dynamodb list-tables` / `s3 ls` (compose),
   `curl localhost:8000/status/<job_id>`. Notez chaque piste dans la chronologie de l'issue.
5. **Bloqués ?** Un indice à la fois (3 au maximum, comptés au débrief), par exemple à 10 et à 20 min :
   ```bash
   ./scripts/incident.sh hint
   ```
6. **Réparer** la production (la commande de réparation fait partie du diagnostic), puis **corriger par une PR**
   relue (`fix(<scope>): …`, `Closes #<issue incident>`) qui **empêche ou détecte plus tôt** la même panne :
   code plus robuste, test, healthcheck, alerte ou panel Grafana, initialisation idempotente…
7. **Post-mortem** dans `RENDU.md` (section 6), ensemble, sans chercher de coupable (exemple ci-dessous).
8. **Débrief** : seulement une fois le post-mortem écrit,
   ```bash
   ./scripts/incident.sh reveal   # la panne, ce qui a été fait, la correction attendue
   ./scripts/incident.sh reset    # remet la stack en état
   ```

> [!TIP]
> Panne trouvée en 5 minutes ? Comparez votre diagnostic avec `reveal`, faites `reset`, changez de
> déclencheur et rejouez : une deuxième panne enrichit le post-mortem. La **séquence 5 (release)** ne dépend
> pas de l'incident : si vous êtes bloqués, faites-la en parallèle.

## Exemple de post-mortem rempli (incident fictif, différent des vôtres)

| | |
|---|---|
| Issue | #41 |
| PR de correction | #43 |
| Détecté à / résolu à | 14 h 12 / 14 h 31 |

**Résumé** : pendant 19 minutes, le dashboard affichait 0 fichier reçu alors que les uploads fonctionnaient.
Personne n'a perdu de données, mais nous étions aveugles.

**Chronologie** :

| Heure | Événement |
|---|---|
| 14 h 09 | Merge de la PR #39 (renommage des métriques de l'API) |
| 14 h 12 | Le panel « Fichiers reçus » tombe à 0 alors que `load.sh` répond 202 : issue #41 |
| 14 h 18 | Prometheus *Targets* : l'API est UP. `curl localhost:8000/metrics` : la métrique s'appelle `uploads_total` |
| 14 h 22 | Cause trouvée : le dashboard interroge encore `files_received_total` |
| 14 h 31 | PR #43 mergée : dashboard corrigé et métrique ajoutée au contrat |

**Cause racine** (5 pourquoi) : le panel était vide → la requête visait une métrique disparue → la PR #39
l'a renommée → le nom n'était écrit nulle part dans le contrat → personne n'a vu que le dashboard en dépendait.

**Ce qui a bien marché / mal marché** : détection en 3 minutes grâce à l'upload de test périodique. Mais la
review de la PR #39 n'a regardé que le code de l'API, pas ce qui consomme les métriques.

**Actions** :

- [ ] Ajouter les noms des métriques dans `docs/CONTRAT.md` (@api)
- [ ] Un test e2e qui vérifie que la métrique existe dans `/metrics` (@ops)
- [ ] Checklist de PR : « qui consomme ce que je renomme ? » (@infra)
