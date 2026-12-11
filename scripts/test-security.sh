#!/usr/bin/env bash
# ══════════════════════════════════════════════════════════════════════════════
#  Mini-suite de tests de sécurité — à lancer quand la stack tourne.
#    docker compose up -d --build --wait && ./scripts/test-security.sh
#
#  Partie 1 : tests HTTP (ce que voit un attaquant de l'extérieur)
#  Partie 2 : tests "conteneur" (ce qu'un attaquant ayant pris un conteneur pourrait faire)
#  Variables : BASE_URL (défaut http://localhost:8080)
# ══════════════════════════════════════════════════════════════════════════════
set -uo pipefail
cd "$(dirname "$0")/.."

BASE_URL="${BASE_URL:-http://localhost:${PROXY_PORT:-8080}}"
PASS=0; FAIL=0; SKIP=0

if [ -t 1 ]; then G=$'\e[32m'; R=$'\e[31m'; Y=$'\e[33m'; B=$'\e[1m'; N=$'\e[0m'; else G=; R=; Y=; B=; N=; fi
pass() { PASS=$((PASS+1)); printf '  %sPASS%s  %s\n' "$G" "$N" "$1"; }
fail() { FAIL=$((FAIL+1)); printf '  %sFAIL%s  %s\n         → %s\n' "$R" "$N" "$1" "${2:-}"; }
skip() { SKIP=$((SKIP+1)); printf '  %sSKIP%s  %s\n' "$Y" "$N" "$1"; }
code() { curl -s -m 8 -o /dev/null -w '%{http_code}' "$@"; }

echo "${B}Cible : ${BASE_URL}${N}"
if ! curl -s -m 5 -o /dev/null "${BASE_URL}/healthz"; then
  echo "${R}Le proxy ne répond pas. Lancez d'abord : docker compose up -d --build --wait${N}"; exit 2
fi

# ─────────────────────────────────────────────────────────────────────────────
echo; echo "${B}1. Exposition HTTP${N}"

HEADERS="$(curl -sI -m 8 "${BASE_URL}/")"

# 1.1 La version du serveur ne doit pas fuiter (aide l'attaquant à cibler des CVE précises).
if printf '%s' "$HEADERS" | grep -qiE '^server: *nginx/[0-9]'; then
  fail "L'en-tête Server ne révèle pas la version" "$(printf '%s' "$HEADERS" | grep -i '^server:')"
else pass "L'en-tête Server ne révèle pas la version"; fi

# 1.2 En-têtes de sécurité présents.
for h in X-Content-Type-Options X-Frame-Options Content-Security-Policy Referrer-Policy Permissions-Policy; do
  if printf '%s' "$HEADERS" | grep -qi "^$h:"; then pass "En-tête $h présent"
  else fail "En-tête $h présent" "absent de la réponse"; fi
done

# 1.3 La CSP n'affaiblit pas la protection XSS.
if printf '%s' "$HEADERS" | grep -i '^content-security-policy:' | grep -qE "unsafe-inline|unsafe-eval"; then
  fail "La CSP n'autorise ni 'unsafe-inline' ni 'unsafe-eval'" "directive dangereuse trouvée"
else pass "La CSP n'autorise ni 'unsafe-inline' ni 'unsafe-eval'"; fi

# 1.4 Fichiers cachés inaccessibles.
for p in /.env /.git/config /api/.env; do
  c="$(code "${BASE_URL}${p}")"
  if [ "$c" = "404" ] || [ "$c" = "403" ]; then pass "GET $p refusé ($c)"; else fail "GET $p refusé" "code $c"; fi
done

# 1.5 Méthodes d'écriture refusées sur l'API (la démo n'en a pas besoin).
for m in POST PUT DELETE PATCH; do
  c="$(code -X "$m" "${BASE_URL}/api/whoami")"
  if [ "$c" = "403" ] || [ "$c" = "405" ]; then pass "$m /api/whoami refusé ($c)"; else fail "$m /api/whoami refusé" "code $c"; fi
done

# 1.6 Corps de requête démesuré rejeté (client_max_body_size).
c="$(head -c 65536 /dev/zero | tr '\0' 'a' | curl -s -m 8 -o /dev/null -w '%{http_code}' -X POST --data-binary @- "${BASE_URL}/")"
if [ "$c" = "413" ]; then pass "Corps de 64 Ko rejeté (413)"; else fail "Corps de 64 Ko rejeté" "code $c"; fi

# ─────────────────────────────────────────────────────────────────────────────
echo; echo "${B}2. Durcissement des conteneurs${N}"

if ! command -v docker >/dev/null 2>&1 || ! docker compose ps -q >/dev/null 2>&1 || [ -z "$(docker compose ps -q 2>/dev/null)" ]; then
  skip "Docker Compose indisponible ou stack non démarrée : tests conteneurs ignorés"
else
  for svc in proxy web api; do
    # 2.1 Jamais root.
    uid="$(docker compose exec -T "$svc" id -u 2>/dev/null | tr -d '\r')"
    if [ -n "$uid" ] && [ "$uid" != "0" ]; then pass "[$svc] tourne en non-root (uid $uid)"; else fail "[$svc] tourne en non-root" "uid='$uid'"; fi

    # 2.2 Système de fichiers racine en lecture seule.
    #     (On lit la config Docker : tester une écriture dans "/" serait trompeur, un non-root ne peut de toute façon pas y écrire.)
    ro="$(docker inspect -f '{{.HostConfig.ReadonlyRootfs}}' "$(docker compose ps -q "$svc" | head -1)" 2>/dev/null)"
    if [ "$ro" = "true" ]; then pass "[$svc] système de fichiers racine en lecture seule"; else fail "[$svc] système de fichiers racine en lecture seule" "ReadonlyRootfs='$ro'"; fi

    # 2.3 Aucune capability Linux.
    caps="$(docker compose exec -T "$svc" sh -c "grep CapEff /proc/1/status" 2>/dev/null | awk '{print $2}' | tr -d '\r')"
    if [ "$caps" = "0000000000000000" ]; then pass "[$svc] aucune capability (CapEff=0)"; else fail "[$svc] aucune capability" "CapEff='$caps'"; fi

    # 2.4 no-new-privileges actif.
    nnp="$(docker compose exec -T "$svc" sh -c "grep NoNewPrivs /proc/1/status" 2>/dev/null | awk '{print $2}' | tr -d '\r')"
    if [ "$nnp" = "1" ]; then pass "[$svc] no-new-privileges actif"; else fail "[$svc] no-new-privileges actif" "NoNewPrivs='$nnp'"; fi
  done

  # 2.5 Seul le proxy publie un port sur l'hôte.
  leak=""
  for svc in web api; do
    for cid in $(docker compose ps -q "$svc"); do
      if docker inspect -f '{{json .NetworkSettings.Ports}}' "$cid" | grep -q '"HostPort":"[0-9]'; then leak="$leak $svc"; fi
    done
  done
  if [ -z "$leak" ]; then pass "web et api ne publient aucun port sur l'hôte"; else fail "web et api ne publient aucun port" "ports publiés pour :$leak"; fi

  # 2.6 Pas d'accès sortant depuis api et web (réseaux "internal").
  if docker compose exec -T api node -e "fetch('https://example.com',{signal:AbortSignal.timeout(4000)}).then(()=>process.exit(1)).catch(()=>process.exit(0))" >/dev/null 2>&1
  then pass "[api] n'a pas d'accès à Internet"; else fail "[api] n'a pas d'accès à Internet" "la requête sortante a abouti"; fi
  if docker compose exec -T web sh -c 'wget -T 4 -qO /dev/null http://1.1.1.1' >/dev/null 2>&1
  then fail "[web] n'a pas d'accès à Internet" "la requête sortante a abouti"; else pass "[web] n'a pas d'accès à Internet"; fi

  # 2.7 Limites de ressources posées.
  for svc in proxy web api; do
    mem="$(docker inspect -f '{{.HostConfig.Memory}}' "$(docker compose ps -q "$svc" | head -1)")"
    if [ "${mem:-0}" -gt 0 ]; then pass "[$svc] limite mémoire définie ($((mem/1024/1024)) Mo)"; else fail "[$svc] limite mémoire définie" "aucune limite"; fi
  done
fi

# ─────────────────────────────────────────────────────────────────────────────
# Toujours en dernier : on sature volontairement la limite de débit.
echo; echo "${B}3. Limitation de débit${N}"
sleep 1
n429="$(seq 1 150 | xargs -P 30 -I{} curl -s -m 8 -o /dev/null -w '%{http_code}\n' "${BASE_URL}/api/whoami" | grep -c '^429$')"
if [ "$n429" -gt 0 ]; then pass "150 requêtes en rafale : $n429 refusées (429)"; else fail "La rafale de 150 requêtes déclenche des 429" "aucun 429 reçu"; fi
sleep 3
c="$(code "${BASE_URL}/api/whoami")"
if [ "$c" = "200" ]; then pass "Le service répond de nouveau après la rafale (200)"; else fail "Le service répond après la rafale" "code $c"; fi

# ─────────────────────────────────────────────────────────────────────────────
echo; printf '%sRésultat : %s%d réussis%s, %s%d échecs%s, %s%d ignorés%s\n' "$B" "$G" "$PASS" "$N$B" "$R" "$FAIL" "$N$B" "$Y" "$SKIP" "$N"
[ "$FAIL" -eq 0 ]
