#!/usr/bin/env bash
# Mesmas validações da CI, para rodar localmente antes do commit.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"; cd "$ROOT"
step() { printf '\n\033[36m== %s\033[0m\n' "$*"; }

step "terraform fmt/validate/tflint"
terraform fmt -check -recursive terraform
for s in bootstrap infra; do
  (cd "terraform/$s" && terraform init -backend=false -input=false >/dev/null && terraform validate)
done
tflint --init >/dev/null && tflint --recursive --chdir terraform

step "ansible-lint"
(cd ansible && ansible-lint)

step "helm lint + kubeconform"
helm lint charts/web
helm template web charts/web | kubeconform -strict -ignore-missing-schemas -summary
kubeconform -strict -ignore-missing-schemas -summary platform/root.yaml platform/apps platform/manifests

step "go vet/test"
(cd app && go vet ./... && go test ./...)

step "segredos (gitleaks) e IaC (trivy)"
gitleaks dir --no-banner .
trivy config --quiet --severity HIGH,CRITICAL --exit-code 1 terraform charts app/Dockerfile
