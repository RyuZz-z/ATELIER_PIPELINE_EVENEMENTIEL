#!/usr/bin/env bash
# Outils de l'atelier, versions épinglées. Exécuté une fois à la création du Codespace.
set -euo pipefail

TRIVY_VERSION=0.77.0
HADOLINT_VERSION=2.15.1
ACTIONLINT_VERSION=1.7.12
K3D_VERSION=5.9.0
KUBECTL_VERSION=1.37.3
BIN=/usr/local/bin
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT

echo "==> Trivy ${TRIVY_VERSION}"
curl -fsSL "https://github.com/aquasecurity/trivy/releases/download/v${TRIVY_VERSION}/trivy_${TRIVY_VERSION}_Linux-64bit.tar.gz" | tar xz -C "$TMP" trivy
sudo install "$TMP/trivy" "$BIN/trivy"

echo "==> hadolint ${HADOLINT_VERSION} / actionlint ${ACTIONLINT_VERSION}"
sudo curl -fsSL -o "$BIN/hadolint" "https://github.com/hadolint/hadolint/releases/download/v${HADOLINT_VERSION}/hadolint-linux-x86_64"
sudo chmod +x "$BIN/hadolint"
curl -fsSL "https://github.com/rhysd/actionlint/releases/download/v${ACTIONLINT_VERSION}/actionlint_${ACTIONLINT_VERSION}_linux_amd64.tar.gz" | tar xz -C "$TMP" actionlint
sudo install "$TMP/actionlint" "$BIN/actionlint"

echo "==> k3d ${K3D_VERSION} / kubectl ${KUBECTL_VERSION} (bonus Kubernetes)"
sudo curl -fsSL -o "$BIN/k3d" "https://github.com/k3d-io/k3d/releases/download/v${K3D_VERSION}/k3d-linux-amd64"
sudo curl -fsSL -o "$BIN/kubectl" "https://dl.k8s.io/release/v${KUBECTL_VERSION}/bin/linux/amd64/kubectl"
sudo chmod +x "$BIN/k3d" "$BIN/kubectl"

echo "==> Outils Python (ruff, yamllint) et venv de check.sh"
pip install --user --no-cache-dir ruff==0.17.6 yamllint==1.38.0
python3 -m venv "$HOME/.cache/atelier-check-venv"
"$HOME/.cache/atelier-check-venv/bin/pip" install -q -r api/requirements-dev.txt -r worker/requirements-dev.txt

chmod +x scripts/*.sh tests/e2e.sh infra/init/*.sh
echo "✅ Codespace prêt. Étape suivante : docker compose up -d --build"
