## Contexte

<!-- Pourquoi cette PR ? Quel problème résout-elle ? -->

<!-- Obligatoire (vérifié par hygiene) : remplacez la ligne ci-dessous par « Closes #<numéro de l'issue> »,
     par exemple Closes #12. Séquence 0, PR d'équipe : « Refs #1 ». -->
Closes #<numéro de l'issue>

## Ce qui change

-

## Comment tester

```bash
# commandes exactes que le relecteur peut copier-coller
docker compose up -d --build
./scripts/check.sh <rôle>
```

## Checklist

- [ ] Mes commits respectent `type(scope): message` (scope = api, worker, infra, ci, ops, docs, team)
- [ ] `./scripts/check.sh <mon rôle>` ne régresse pas
- [ ] Le contrat (`docs/CONTRAT.md`) est respecté, ou modifié **avec** l'accord de l'équipe

### Sécurité

- [ ] Aucun secret, mot de passe ou token dans le code ni dans les logs
- [ ] Les images tournent en non-root, sans capability inutile
- [ ] Les versions d'images et d'actions sont épinglées (pas de `latest`)

## Pour le relecteur

<!-- Un « LGTM » seul ne compte pas : posez une question, proposez une amélioration,
     ou expliquez ce que vous avez vérifié (et comment). -->
