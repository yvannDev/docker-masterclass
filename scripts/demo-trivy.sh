#!/usr/bin/env bash
# ══════════════════════════════════════════════════════════════════════════════
#  Démo pédagogique : voir Trivy DÉTECTER des problèmes, puis comparer avec notre version durcie.
#    ./scripts/demo-trivy.sh
#  Aucun secret réel : les "faux secrets" sont générés à la volée dans un dossier temporaire.
# ══════════════════════════════════════════════════════════════════════════════
set -euo pipefail
cd "$(dirname "$0")/.."
TRIVY_IMAGE="${TRIVY_IMAGE:-aquasec/trivy:0.70.0}"

if command -v trivy >/dev/null 2>&1; then
  trivy_run() { trivy "$@"; }
else
  trivy_run() { docker run --rm -v "$PWD":/work -w /work -v trivy-cache:/root/.cache/ "$TRIVY_IMAGE" "$@"; }
fi

echo "══ A. Dockerfile VOLONTAIREMENT mauvais (examples/vulnerable/Dockerfile) ══"
trivy_run config --severity LOW,MEDIUM,HIGH,CRITICAL examples/vulnerable || true

echo; echo "══ B. Notre Dockerfile durci (api/Dockerfile) ══"
trivy_run config --severity LOW,MEDIUM,HIGH,CRITICAL api || true

echo; echo "══ C. Détection de secrets (faux secrets générés dans un dossier temporaire) ══"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
rand() { LC_ALL=C tr -dc "$1" </dev/urandom | head -c "$2"; }
{
  echo "AWS_ACCESS_KEY_ID=AKIA$(rand 'A-Z2-7' 16)"
  echo "AWS_SECRET_ACCESS_KEY=$(rand 'A-Za-z0-9/+' 40)"
  echo "GITHUB_TOKEN=ghp_$(rand 'A-Za-z0-9' 36)"
} > "$tmp/leaked.env"
trivy_run fs --scanners secret --severity LOW,MEDIUM,HIGH,CRITICAL --skip-dirs none "$tmp" || true

echo; echo "══ D. Une vieille image pleine de CVE (nginx:1.18) — premier téléchargement un peu long ══"
trivy_run image --severity CRITICAL --ignore-unfixed --scanners vuln nginx:1.18 | tail -40 || true
