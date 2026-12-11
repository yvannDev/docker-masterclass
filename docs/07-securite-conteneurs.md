# 07 · Sécuriser ses conteneurs : défense en profondeur

> **Objectif** : savoir *quoi* protéger, *comment*, et surtout **comment le vérifier** avec des tests automatisés.

## 7.1 Le modèle de menace en une page

Ne sécurisez pas « au hasard » : partez de ce qu'un attaquant peut faire.

| Scénario | Ce que ça donne | Ce qui l'arrête dans ce projet |
|---|---|---|
| Une **dépendance** de l'API contient une faille connue | Exécution de code dans le conteneur | Scan Trivy (CVE) en CI ; image minimale |
| L'API est **compromise** (exécution de code) | L'attaquant est dans le conteneur | Non-root, FS en lecture seule, `cap_drop ALL`, pas de réseau sortant, limites de ressources |
| L'attaquant veut **atteindre les autres services** | Mouvement latéral | Réseaux séparés : `web` ne voit pas `api`, aucun ne voit Internet |
| Un internaute **scanne / martèle** le site | Fuite d'info, déni de service | Rate limiting, version masquée, méthodes limitées, fichiers cachés en 404 |
| Une **XSS** injecte un script dans la page | Vol de session, défiguration | CSP stricte (`script-src 'self'`) |
| Un **secret** est commité par erreur | Fuite d'identifiants | Scanner de secrets Trivy ; `.gitignore` ; `.dockerignore` |
| Un **outil de la CI** est piraté (cf. incident de mars 2026) | Vol des secrets du pipeline | Actions épinglées par SHA, permissions minimales, cooldown Dependabot |

## 7.2 Cinq couches, cinq tests

![Défense en profondeur](images/defense-en-profondeur.svg)

Principe : **aucune couche n'est parfaite ; chacune limite les dégâts quand la précédente cède.**

### Couche 1 · L'image

| Mesure | Comment | Vérification |
|---|---|---|
| Base minimale | `alpine`, multi-stage, suppression de npm/yarn au runtime | `trivy image` : moins de paquets = moins de CVE |
| Non-root | `USER node` / `USER 101:101` | `trivy config` (DS-0002) + `docker compose exec api id -u` |
| Pas de secret | Rien dans `ENV`/`ARG`/fichiers copiés ; `.dockerignore` | `trivy config` (DS-0031) + `trivy fs --scanners secret` |
| Reproductible | Tags précis, `npm ci` + lockfile | revue + Dependabot |
| Healthcheck | `HEALTHCHECK` | `trivy config` (DS-0026) |

### Couche 2 · Le conteneur à l'exécution

| Mesure | Effet | Test dans `test-security.sh` |
|---|---|---|
| `read_only: true` + `tmpfs: /tmp` | Pas de dépôt d'outils ni de modification du code | `ReadonlyRootfs=true` pour chaque service |
| `cap_drop: [ALL]` | Aucune capability Linux | `CapEff = 0000000000000000` |
| `no-new-privileges` | Pas d'élévation de privilèges | `NoNewPrivs: 1` |
| Utilisateur non-root | Pas d'accès root dans le conteneur | `id -u` ≠ 0 |
| Limites CPU / mémoire / PIDs | Un conteneur fou ne tue pas l'hôte | `HostConfig.Memory` > 0 |

### Couche 3 · Le réseau

| Mesure | Effet | Test |
|---|---|---|
| Un seul `ports:` (proxy) | Seul le proxy est joignable de l'extérieur | Aucun `HostPort` sur `web` et `api` |
| `internal: true` | Aucune sortie vers Internet depuis `frontend`/`backend` | Un `fetch`/`wget` sortant depuis `api`/`web` **échoue** |
| Réseaux séparés | `web` ↔ `api` sans route directe | Revue du Compose |

### Couche 4 · Le reverse proxy

| Mesure | Effet | Test |
|---|---|---|
| `server_tokens off` | Version de nginx masquée | `Server: nginx` sans numéro |
| En-têtes de sécurité (CSP, X-Frame-Options…) | Anti-XSS, anti-clickjacking, etc. | Présence de chaque en-tête ; pas d'`unsafe-inline` |
| `limit_except GET HEAD` | Écritures refusées | `POST/PUT/DELETE/PATCH` → 403 |
| `location ~ /\.` | `.env`, `.git` introuvables | `/.env`, `/.git/config` → 404 |
| `client_max_body_size 16k` | Corps démesurés rejetés | 64 Ko → 413 |
| `limit_req` | Rafales freinées | 150 requêtes parallèles → des `429` |

### Couche 5 · La chaîne de livraison

Actions épinglées par SHA, permissions minimales, porte Trivy avant publication, Dependabot avec délai : voir [chapitre 8](08-cicd-github-actions.md).

## 7.3 Lancer les tests

```bash
docker compose up -d --build --wait
./scripts/test-security.sh          # ou : make test-security
```

Sortie type (illustrative pour la partie 2 ; voir 7.5 pour ce qui a réellement été exécuté) :

```
Cible : http://localhost:8080

1. Exposition HTTP
  PASS  L'en-tête Server ne révèle pas la version
  PASS  En-tête X-Content-Type-Options présent
  …
  PASS  GET /.env refusé (404)
  PASS  DELETE /api/whoami refusé (403)
  PASS  Corps de 64 Ko rejeté (413)

2. Durcissement des conteneurs
  PASS  [proxy] tourne en non-root (uid 101)
  PASS  [api] aucune capability (CapEff=0)
  …

3. Limitation de débit
  PASS  150 requêtes en rafale : 98 refusées (429)

Résultat : N réussis, 0 échecs, 0 ignorés
```

Le script **retourne un code de sortie non nul** s'il y a un échec : c'est ce qui fait échouer la CI.

### Essayez de casser quelque chose (le meilleur exercice)

Un test qui n'a jamais échoué ne prouve rien. Faites-le échouer volontairement :

1. Dans `docker-compose.yml`, supprimez `read_only: true` du service `api` → `docker compose up -d` → `./scripts/test-security.sh` : le test « racine en lecture seule » passe au rouge.
2. Ajoutez `ports: ["3000:3000"]` au service `api` → le test « aucun port publié » échoue.
3. Dans `proxy/nginx.conf`, mettez `server_tokens on;` → le test « version masquée » échoue.
4. Remettez tout en place.

## 7.4 Ce que cette suite ne couvre **pas** (et qu'il faut quand même faire)

| Sujet | Pourquoi / quoi faire |
|---|---|
| **HTTPS (TLS)** | Le projet écoute en HTTP pour rester simple. En production : TLS obligatoire + HSTS (chapitre 4.6). |
| **Authentification / autorisation** | Il n'y en a pas ici. Les failles *applicatives* (IDOR, injections…) ne sont pas vues par Trivy : revue de code, SAST (CodeQL, Semgrep), tests. |
| **Gestion des secrets** | Aucun secret dans ce projet. En vrai : gestionnaire de secrets, jamais dans Git ni dans l'image. |
| **Durcissement de l'hôte et du démon Docker** | Mises à jour du noyau, Docker *rootless*, accès au socket Docker (équivalent root : ne le montez jamais dans un conteneur sans excellente raison). Référence : **CIS Docker Benchmark**, outil `docker-bench-security`. |
| **Profils seccomp / AppArmor** | Docker applique un profil seccomp par défaut (bloque des dizaines d'appels système). Ne le désactivez jamais (`--privileged`, `seccomp=unconfined`). |
| **Détection à l'exécution et supervision** | Journaux centralisés, alertes, détection de comportement (Falco…). |
| **Signature d'images** | Signer (cosign) et vérifier les images avant déploiement. |
| **Sauvegardes, plan de reprise** | Hors sujet ici (aucune donnée), indispensable ailleurs. |

### Pourquoi Trivy ne dit rien sur le Compose (constat vérifié)

Pendant la rédaction, on a donné à Trivy 0.70.0 un `docker-compose.yml` volontairement dangereux (`privileged: true`, `user: root`, socket Docker monté) : **aucun fichier analysé, aucune alerte.** `trivy config` couvre les Dockerfile, Kubernetes, Terraform, etc., pas Compose. C'est précisément pour cela que `test-security.sh` **vérifie le durcissement sur les conteneurs réellement lancés** : il ne dépend pas d'un outil qui ne regarderait pas ce fichier. Moralité : *ne faites jamais confiance à un outil sans savoir ce qu'il regarde.*

Des outils complémentaires existent : **hadolint** (lint de Dockerfile), **dockle** (bonnes pratiques d'image), **docker-bench-security** (audit CIS), **checkov** (IaC).

## 7.5 Ce qui a été exécuté pour de vrai

Le script complet a été exécuté contre la vraie configuration nginx du proxy (avec un DNS simulé) : les parties 1 (HTTP) et 3 (limite de débit) donnent **17 réussis, 0 échec**. La partie 2 (inspection des conteneurs) nécessite un démon Docker, absent de l'environnement de rédaction : elle est affichée « SKIP » dans ce cas, et s'exécute dans le job `integration` de la CI. Détail dans [5.7](05-scaling-horizontal.md#57-ce-qui-a-été-vérifié-et-comment).

## 7.6 Check-list de revue avant de livrer

- [ ] `trivy config .` : 0 échec HIGH/CRITICAL.
- [ ] `trivy fs .` : pas de secret, pas de CVE HIGH/CRITICAL corrigeable.
- [ ] `trivy image` sur chaque image : idem.
- [ ] `./scripts/test-security.sh` : vert.
- [ ] Un seul port publié, et c'est celui du proxy.
- [ ] Aucun conteneur ne tourne en root.
- [ ] Aucun `privileged`, aucun montage du socket Docker, aucun `network_mode: host`.
- [ ] Toutes les actions de la CI sont épinglées par SHA.
- [ ] Les exceptions Trivy ont un motif et une date d'expiration.

➡️ Suite : [08 · CI/CD avec GitHub Actions](08-cicd-github-actions.md)
