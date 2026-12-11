#!/usr/bin/env bash
# Test de résilience : on TUE une instance de l'API et on vérifie que les utilisateurs ne voient rien.
#   ./scripts/chaos-test.sh
# Prérequis : stack lancée avec au moins 2 instances d'API.
set -uo pipefail
cd "$(dirname "$0")/.."
BASE_URL="${BASE_URL:-http://localhost:${PROXY_PORT:-8080}}"

mapfile -t CIDS < <(docker compose ps -q api)
REPLICAS="${#CIDS[@]}"
if [ "$REPLICAS" -lt 2 ]; then
  echo "Il faut au moins 2 instances : docker compose up -d --scale api=3 --no-recreate"; exit 2
fi

VICTIM="${CIDS[0]}"
echo "Instances actives : ${REPLICAS}. On tue ${VICTIM:0:12} (docker kill)…"
docker kill "$VICTIM" >/dev/null

echo "40 requêtes juste après la panne (nginx ne le sait pas encore, il va réessayer ailleurs) :"
tmp="$(mktemp)"; trap 'rm -f "$tmp"' EXIT
for _ in $(seq 1 40); do
  curl -s -m 12 -o /dev/null -w '%{http_code}\n' "${BASE_URL}/api/whoami" >> "$tmp"
  sleep 0.1
done
sort "$tmp" | uniq -c | sed 's/^/  code HTTP /'
bad="$(grep -vc '^200$' "$tmp")"

echo "Remise en état : docker compose recrée l'instance manquante…"
docker compose up -d --scale api="$REPLICAS" --no-recreate --wait >/dev/null 2>&1

if [ "$bad" -eq 0 ]; then
  echo "OK : 0 erreur visible côté client malgré la panne d'une instance."
else
  echo "ÉCHEC : ${bad} requête(s) en erreur pendant la panne."; exit 1
fi
