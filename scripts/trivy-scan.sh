#!/usr/bin/env bash
# ══════════════════════════════════════════════════════════════════════════════
#  Scan de sécurité complet avec Trivy : config (Dockerfile) + fichiers + images + SBOM
#    ./scripts/trivy-scan.sh                 # rapport, ne fait jamais échouer
#    EXIT_CODE=1 ./scripts/trivy-scan.sh     # échoue si HIGH/CRITICAL (comme en CI)
#  Utilise le binaire `trivy` s'il est installé, sinon l'image Docker officielle (épinglée).
# ══════════════════════════════════════════════════════════════════════════════
set -euo pipefail
cd "$(dirname "$0")/.."

SEVERITY="${SEVERITY:-HIGH,CRITICAL}"
EXIT_CODE="${EXIT_CODE:-0}"
# Version épinglée (jamais "latest" pour un outil de sécurité : voir docs/06-trivy.md, incident de mars 2026).
TRIVY_IMAGE="${TRIVY_IMAGE:-aquasec/trivy:0.70.0}"
CACHE_VOLUME="trivy-cache"

mkdir -p reports

if command -v trivy >/dev/null 2>&1; then
  trivy_run() { trivy "$@"; }
  echo "→ Trivy local : $(trivy --version | head -1)"
else
  trivy_run() {
    docker run --rm -v "$PWD":/work -w /work -v "${CACHE_VOLUME}:/root/.cache/" "$TRIVY_IMAGE" "$@"
  }
  echo "→ Trivy via Docker : ${TRIVY_IMAGE}"
fi

echo; echo "══ 1/4  Mauvaises pratiques dans les Dockerfile (trivy config) ══"
trivy_run config --config trivy.yaml --severity "$SEVERITY" --exit-code "$EXIT_CODE" .

echo; echo "══ 2/4  Dépendances npm + secrets dans le dépôt (trivy fs) ══"
trivy_run fs --config trivy.yaml --severity "$SEVERITY" --exit-code "$EXIT_CODE" .

echo; echo "══ 3/4  Images construites (trivy image) ══"
docker compose build >/dev/null
for img in docker-masterclass/api:local docker-masterclass/web:local nginxinc/nginx-unprivileged:1.30-alpine; do
  echo; echo "── $img"
  # On exporte l'image en archive et on scanne l'archive : pas besoin de donner l'accès au socket Docker
  # (équivalent root sur l'hôte) au conteneur Trivy.
  tar="reports/$(echo "$img" | tr '/:' '__').tar"
  docker image inspect "$img" >/dev/null 2>&1 || docker pull -q "$img" >/dev/null
  docker save "$img" -o "$tar"
  trivy_run image --config trivy.yaml --severity "$SEVERITY" --exit-code "$EXIT_CODE" --input "$tar"
  rm -f "$tar"
done

echo; echo "══ 4/4  SBOM (inventaire des composants) de l'image api, format CycloneDX ══"
docker save docker-masterclass/api:local -o reports/api.tar
trivy_run image --format cyclonedx --output reports/api.sbom.cdx.json --input reports/api.tar
rm -f reports/api.tar
echo "SBOM écrit dans reports/api.sbom.cdx.json"
