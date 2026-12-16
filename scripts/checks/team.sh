# shellcheck shell=bash
# Vérifications du travail d'équipe (sourcé par scripts/check.sh)
# Les vérifications GitHub nécessitent `gh` authentifié ; sinon elles sont « non vérifiables ».

# Logins déclarés dans EQUIPE.md (lignes de tableau commençant par « | @login »)
team_logins() { grep -oE '^\|[[:space:]]*@[A-Za-z0-9-]+' EQUIPE.md 2>/dev/null | sed 's/^|[[:space:]]*@//' | sort -u; }
equipe_filled() {
  [ "$(team_logins | grep -vc '^LOGIN_')" -ge 3 ] && ! grep -q '@LOGIN_' EQUIPE.md \
    && ! grep -q '<nom' EQUIPE.md
}
roles_covered() { for r in API Worker Plateforme 'CI & Ops'; do grep -E '^\|[[:space:]]*@' EQUIPE.md | grep -qi "$r" || return 1; done; }
fiches_ok() { local l; for l in $(team_logins); do [ -s "equipe/$l.md" ] || return 1; done; [ -n "$(team_logins)" ]; }
codeowners_ok() { ! grep -q '@LOGIN_' .github/CODEOWNERS; }
# Propriétaires de CODEOWNERS (hors commentaires) et 1re colonne du tableau de EQUIPE.md, tels quels
codeowners_owners() { grep -Ev '^[[:space:]]*(#|$)' .github/CODEOWNERS | awk '{for (i = 2; i <= NF; i++) print $i}' | sort -u; }
equipe_first_col() {
  grep -E '^\|' EQUIPE.md | grep -Ev '^\|[[:space:]]*(Login GitHub|-)' | cut -d'|' -f2 | sed 's/[[:space:]]//g; /^$/d' | sort -u
}
# Logins au format GitHub (@login, sans « _ »), et les mêmes membres dans les deux fichiers
logins_valid() {
  local re='^@[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?$' o m
  o=$(codeowners_owners); m=$(equipe_first_col)
  [ -n "$o" ] && [ -n "$m" ] || return 1
  ! grep -Evq "$re" <<<"$o" && ! grep -Evq "$re" <<<"$m" || return 1
  [ "$(tr '[:upper:]' '[:lower:]' <<<"$o" | sort -u)" = "$(tr '[:upper:]' '[:lower:]' <<<"$m" | sort -u)" ]
}
logins_exist() { local l; for l in $(team_logins); do gh api "users/$l" --silent || return 1; done; }
tag_v1() { git tag -l v1.0.0 | grep -q . || git ls-remote --tags origin v1.0.0 2>/dev/null | grep -q .; }

gh_ready() { command -v gh >/dev/null && gh auth status >/dev/null 2>&1 && REPO=$(gh repo view --json nameWithOwner -q .nameWithOwner 2>/dev/null); }
PRS_JSON=""
merged_prs() { [ -n "$PRS_JSON" ] || PRS_JSON=$(gh pr list -R "$REPO" --state merged -L 300 --json number,author,body,reviews,closingIssuesReferences); echo "$PRS_JSON"; }
issues_closed_by_pr() {
  merged_prs | jsonq "len({i['number'] for p in d for i in p.get('closingIssuesReferences', [])}) >= 4"
}
branch_protected() {
  # Règle classique (branch protection) OU ruleset s'appliquant à main
  gh api "repos/$REPO/branches/main/protection" >/dev/null 2>&1 && return 0
  gh api "repos/$REPO/rules/branches/main" 2>/dev/null | jsonq "any(r.get('type') == 'pull_request' for r in d)"
}
hygiene_required() {
  # Check `hygiene` obligatoire : branch protection classique OU ruleset sur main
  gh api "repos/$REPO/branches/main/protection/required_status_checks" --jq '.contexts[]' 2>/dev/null | grep -qx hygiene && return 0
  gh api "repos/$REPO/rules/branches/main" 2>/dev/null \
    | jsonq "any(c.get('context') == 'hygiene' for r in d if r.get('type') == 'required_status_checks' for c in r.get('parameters', {}).get('required_status_checks', []))"
}
# Chaque PR mergée a été approuvée par quelqu'un d'autre que son auteur (pas de merge en contournant la protection)
merged_with_approval() {
  merged_prs | jsonq "all(any(r['state'] == 'APPROVED' and r['author']['login'] != p['author']['login']
    for r in p.get('reviews', [])) for p in d)"
}
# Approbations commentées : ≥ 80 % font au moins 20 caractères hors espaces (un « LGTM » seul ne compte pas)
reviews_substantial() {
  merged_prs | jsonq "(lambda a: not a or sum(len(''.join(r.get('body', '').split())) >= 20 for r in a) >= 0.8 * len(a))(
    [r for p in d for r in p.get('reviews', []) if r['state'] == 'APPROVED'])"
}
everyone_merged_and_reviewed() {
  local logins; logins=$(team_logins | tr '\n' ' ')
  merged_prs | jsonq "all(
    any(p['author']['login'].lower() == l.lower() for p in d) and
    any(r['author']['login'].lower() == l.lower() for p in d for r in p.get('reviews', []))
    for l in '$logins'.split())"
}

check_team() {
  section team "Travail d'équipe"
  check "EQUIPE.md rempli (≥ 3 membres, plus de placeholder)" "remplacez @LOGIN_… et <nom…>" equipe_filled
  check "Les 4 rôles sont attribués dans EQUIPE.md" "API, Worker, Plateforme, CI & Ops" roles_covered
  check "Une fiche equipe/<login>.md par membre" "cp equipe/_exemple.md equipe/<login>.md" fiches_ok
  check "CODEOWNERS sans placeholder @LOGIN_" ".github/CODEOWNERS" codeowners_ok
  check "Logins au format @login, mêmes membres dans CODEOWNERS et EQUIPE.md" \
    "le jeton entier devient @<login exact> : pas @alice_API, ni un prénom, ni un login sans @" logins_valid
  check "Tag v1.0.0 présent" "git tag v1.0.0 && git push origin v1.0.0" tag_v1
  if gh_ready; then
    check "Chaque login de EQUIPE.md existe sur GitHub" "faute de frappe ? gh api users/<login>" logins_exist
    check "≥ 4 issues fermées par une PR (Closes #…)" "« Closes #12 » dans la description de PR" issues_closed_by_pr
    if gh api "repos/$REPO/branches/main/protection" >/dev/null 2>&1 || gh api "repos/$REPO/rules/branches/main" >/dev/null 2>&1; then
      check "main protégée (PR obligatoire)" "voir README, séquence 0 (gh api …/protection)" branch_protected
      check "Check hygiene obligatoire sur main" "contexts [\"hygiene\"] (puis \"ci-ok\") dans la protection, README 0.1" hygiene_required
    else
      skip "main protégée" "droits insuffisants pour lire la protection"
    fi
    check "Chaque membre a ≥ 1 PR mergée et ≥ 1 review" "gh pr list --state merged" everyone_merged_and_reviewed
    check "Aucune PR mergée sans l'approbation d'un coéquipier" "jamais de merge « bypass » ni gh pr merge --admin" merged_with_approval
    check "Approbations commentées (≥ 80 % avec ≥ 20 caractères)" "dites ce que vous avez vérifié et comment, pas « LGTM »" reviews_substantial
  else
    skip "Issues fermées par PR, protection de main, PR et reviews par membre" "gh non authentifié (gh auth login)"
  fi
}
