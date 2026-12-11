#!/usr/bin/env bash
# Envoie N requêtes à /api/whoami et affiche combien chaque instance en a servi.
#   ./scripts/test-loadbalancing.sh [N=30] [MIN_INSTANCES=2]
# Variables : BASE_URL (défaut http://localhost:8080) · ID_FIELD (défaut "instance")
set -uo pipefail
N="${1:-30}"
MIN="${2:-2}"
BASE_URL="${BASE_URL:-http://localhost:${PROXY_PORT:-8080}}"
FIELD="${ID_FIELD:-instance}"

tmp="$(mktemp)"; trap 'rm -f "$tmp"' EXIT
for _ in $(seq 1 "$N"); do
  # (la réponse JSON n'a pas de saut de ligne final : on la passe par printf pour que sed produise une ligne propre)
  body="$(curl -s -m 8 "${BASE_URL}/api/whoami")"
  id="$(printf '%s\n' "$body" | sed -n "s/.*\"${FIELD}\":\"\{0,1\}\([^\",}]*\)\"\{0,1\}[,}].*/\1/p")"
  [ -n "$id" ] && printf '%s\n' "$id" >> "$tmp"
  sleep 0.1   # ~10 req/s : sous la limite de débit du proxy (20 req/s)
done

total="$(wc -l < "$tmp" | tr -d ' ')"
distinct="$(sort -u "$tmp" | wc -l | tr -d ' ')"
echo "Réponses reçues : ${total}/${N} — instances distinctes : ${distinct}"
echo
sort "$tmp" | uniq -c | sort -rn | while read -r count id; do
  bar=""; width=$((count * 40 / (total > 0 ? total : 1)))
  for ((i = 0; i < width; i++)); do bar+="█"; done   # (tr n'est pas sûr avec les caractères multi-octets)
  printf '  %-14s %3d  %s\n' "$id" "$count" "$bar"
done
echo

if [ "$total" -lt "$N" ]; then echo "ÉCHEC : ${N} requêtes envoyées, ${total} réponses valides."; exit 1; fi
if [ "$distinct" -lt "$MIN" ]; then
  echo "ÉCHEC : ${distinct} instance(s) vue(s), ${MIN} attendue(s) au minimum."
  echo "Astuce : docker compose up -d --scale api=3 --no-recreate, puis patientez 5 s (cache DNS de nginx)."
  exit 1
fi
echo "OK : la charge est répartie entre ${distinct} instances."
