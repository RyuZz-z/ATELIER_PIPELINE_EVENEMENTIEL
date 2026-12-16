# shellcheck shell=bash
# Vérifications du rôle CI & Ops (sourcé par scripts/check.sh)
CI=.github/workflows/ci.yml
# Contenu de ci.yml sans les lignes de commentaire (les TODO ne comptent pas !)
ci_code() { grep -v '^[[:space:]]*#' "$CI"; }
GRAFANA="${GRAFANA_URL:-http://localhost:3000}"

workflows_present() { [ -f "$CI" ] && [ -f .github/workflows/pr-hygiene.yml ]; }
actionlint_ok() {
  if command -v actionlint >/dev/null; then actionlint
  else docker run --rm -v "$ROOT:/repo" -w /repo rhysd/actionlint:1.7.12; fi
}
ci_has_jobs() { local c; c=$(ci_code); for j in lint unit-tests build scan e2e push; do grep -Eq "^  $j:" <<<"$c" || return 1; done; }
trivy_blocking() {
  local c; c=$(ci_code)
  grep -q 'aquasecurity/trivy-action@' <<<"$c" && grep -Eq "exit-code: *['\"]?1" <<<"$c" \
    && grep -Eq "severity: *['\"]?CRITICAL" <<<"$c"
}
e2e_job() { local c; c=$(ci_code); grep -q 'tests/e2e.sh' <<<"$c" && grep -q 'docker compose' <<<"$c"; }
push_ghcr() { local c; c=$(ci_code); grep -q 'ghcr.io' <<<"$c" && grep -q 'refs/heads/main' <<<"$c"; }
prom_targets() {
  curl -fsS -m 5 http://localhost:9090/api/v1/targets | jsonq "
    {t['labels']['job'] for t in d['data']['activeTargets'] if t['health'] == 'up'} >= {'api', 'worker'}"
}
grafana_titles_ascii() { python3 "$ROOT/scripts/grafana-titles.py" "$ROOT/observability/grafana/dashboards"; }
grafana_datasource() { curl -fsS -m 5 -u admin:admin "$GRAFANA/api/datasources/uid/prometheus" | jsonq "d.get('type') == 'prometheus'"; }
grafana_panels() { # au moins un dashboard provisionné avec >= 4 panels (rows comprises)
  local uid
  for uid in $(curl -fsS -m 5 -u admin:admin "$GRAFANA/api/search?type=dash-db" | jsonp "' '.join(x['uid'] for x in d)"); do
    curl -fsS -m 5 -u admin:admin "$GRAFANA/api/dashboards/uid/$uid" \
      | jsonq "sum(len(p.get('panels', [])) if p.get('type') == 'row' else 1 for p in d['dashboard'].get('panels', [])) >= 4" && return 0
  done
  return 1
}

check_ops() {
  section ops "Rôle CI & Ops (.github/workflows/, observability/)"
  check "Workflows ci.yml et pr-hygiene.yml présents" ".github/workflows/" workflows_present
  check "Workflows valides (actionlint)" "actionlint .github/workflows/*.yml" actionlint_ok
  check "ci.yml contient les jobs lint, unit-tests, build, scan, e2e, push" "voir le README, séquence 2" ci_has_jobs
  check "Scan Trivy bloquant (CRITICAL, exit-code 1)" "aquasecurity/trivy-action avec exit-code: 1" trivy_blocking
  check "Job e2e : docker compose + tests/e2e.sh" "docker compose up -d --build --wait puis tests/e2e.sh" e2e_job
  check "Push GHCR uniquement depuis main" "if: github.ref == 'refs/heads/main'" push_ghcr
  check "Grafana : titres du dashboard sans accents (ASCII)" "python3 scripts/grafana-titles.py" grafana_titles_ascii
  if need_stack; then
    check "Prometheus : cibles api et worker UP" "http://localhost:9090/targets" prom_targets
    check "Grafana : datasource Prometheus provisionnée (uid prometheus)" "provisioning/datasources/datasource.yml" grafana_datasource
    check "Grafana : un dashboard provisionné avec ≥ 4 panels" "observability/grafana/dashboards/pipeline.json" grafana_panels
  else
    for e in "Prometheus targets" "datasource Grafana" "dashboard Grafana"; do check "$e" "stack non démarrée" false; done
  fi
}
