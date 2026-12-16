#!/usr/bin/env bash
# Récupère du modèle de l'atelier les correctifs des fichiers de l'enseignant (vérifications
# d'hygiène, check.sh, dépannage) et les propose à l'équipe dans une PR relue comme les autres.
# Ne touche à AUCUN fichier des rôles : api/, worker/, infra/, compose, stack, ci.yml,
# observability/, EQUIPE.md, equipe/, docs/CONTRAT.md, RENDU.md, README.md.
#
# Usage (rôle CI & Ops, dans le Codespace du dépôt de l'équipe) :
#   ./scripts/sync-template.sh            # crée l'issue, la branche et la PR
#   ./scripts/sync-template.sh --dry-run  # montre seulement ce qui changerait
# Dépôt créé avant l'arrivée de ce script : depuis la racine du dépôt de l'équipe,
#   git fetch https://github.com/<owner>/<modèle> main && git show FETCH_HEAD:scripts/sync-template.sh > /tmp/sync.sh
#   bash /tmp/sync.sh
# Variables : TEMPLATE=owner/repo (sinon : le modèle d'où le dépôt a été créé),
#             TEMPLATE_URL=<url ou chemin git> (sinon : https://github.com/$TEMPLATE)
set -euo pipefail
cd "$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "❌ lancez ce script dans le dépôt de l'équipe" >&2; exit 1; }

DRY=0
case "${1:-}" in
  --dry-run|-n) DRY=1 ;;
  "") ;;
  *) echo "Usage : $0 [--dry-run]" >&2; exit 2 ;;
esac

# Fichiers de l'enseignant (chemins dans le modèle). Un fichier absent du modèle est ignoré.
FILES=(
  .github/workflows/pr-hygiene.yml
  .github/workflows/hygiene-rerun.yml
  .github/workflows/review-hygiene.yml
  .github/ISSUE_TEMPLATE
  .github/pull_request_template.md
  scripts/check.sh
  scripts/checks
  scripts/grafana-titles.py
  scripts/incident.sh
  scripts/sync-template.sh
  docs/DEPANNAGE.md
  docs/INCIDENT.md
)

die() { echo "❌ $*" >&2; exit 1; }

if [ -z "${TEMPLATE_URL:-}" ]; then
  if [ -z "${TEMPLATE:-}" ]; then
    command -v gh >/dev/null || die "gh introuvable : précisez TEMPLATE=owner/repo"
    TEMPLATE=$(gh repo view --json templateRepository -q '.templateRepository | "\(.owner.login)/\(.name)"' 2>/dev/null || true)
    case "$TEMPLATE" in ""|null/null|/) die "modèle introuvable : relancez avec TEMPLATE=owner/repo $0" ;; esac
  fi
  TEMPLATE_URL="https://github.com/$TEMPLATE"
fi

if [ $DRY = 0 ] && [ -n "$(git status --porcelain)" ]; then
  die "des modifications ne sont pas commitées : commitez-les ou mettez-les de côté (git stash) d'abord"
fi

echo "Modèle : $TEMPLATE_URL"
git fetch -q "$TEMPLATE_URL" main || die "impossible de lire la branche main du modèle"
TPL=$(git rev-parse FETCH_HEAD)
git fetch -q origin main
MAIN=$(git rev-parse origin/main)

present=()
for f in "${FILES[@]}"; do
  git cat-file -e "$TPL:$f" 2>/dev/null && present+=("$f")
done
[ ${#present[@]} -gt 0 ] || die "aucun fichier de l'enseignant trouvé dans le modèle"

# Fichiers ajoutés ou modifiés par le modèle (les fichiers supprimés côté modèle restent en place)
changes=$(git diff --stat --diff-filter=AM "$MAIN" "$TPL" -- "${present[@]}")
if [ -z "$changes" ]; then
  echo "✅ Déjà à jour : rien à synchroniser"; exit 0
fi
echo "$changes"
if [ $DRY = 1 ]; then
  echo "(--dry-run : rien n'a été modifié)"; exit 0
fi

command -v gh >/dev/null || die "gh introuvable : il faut gh pour créer l'issue et la PR"
branch="chore/sync-template-$(date +%Y%m%d-%H%M)"
start=$(git branch --show-current)
git switch -q -c "$branch" "$MAIN"
git checkout "$TPL" -- "${present[@]}"
git add -- "${present[@]}"
git commit -q -m "chore(ci): sync teacher files from the workshop template" \
  -m "Source : $TEMPLATE_URL@${TPL:0:7}"

if ! git push -q -u origin HEAD; then
  git switch -q "$start"
  die "push refusé. Si le message parle de « workflow », le jeton n'a pas le droit de modifier .github/workflows : unset GITHUB_TOKEN && gh auth login -s workflow, puis : git switch $branch && git push -u origin HEAD"
fi

issue=$(gh issue create --title "Mettre à jour les fichiers de l'enseignant depuis le modèle" \
  --body "Le modèle de l'atelier a reçu des correctifs (vérifications d'hygiène, check.sh, dépannage). Aucun fichier des rôles n'est modifié." \
  | grep -oE '[0-9]+$')
gh pr create --head "$branch" --title "chore(ci): sync teacher files from the workshop template" --body "Closes #$issue

## Ce qui change
Mise à jour des fichiers de l'enseignant depuis le modèle (\`${TPL:0:7}\`) :

\`\`\`
$changes
\`\`\`

## Comment tester
Relire le diff : seuls des fichiers de l'enseignant changent. Lancer \`./scripts/check.sh team\`."
git switch -q "$start"
echo "✅ PR ouverte : faites-la relire par un coéquipier, puis mergez."
