# 09 · Dépannage, glossaire et aller plus loin

## 9.1 Dépannage

### Démarrage

| Symptôme | Cause probable | Solution |
|---|---|---|
| `port is already allocated` / `address already in use` (8080) | Un autre programme utilise 8080 | Copiez `.env.example` en `.env` et changez `PROXY_PORT=8081`. |
| `docker compose up --wait` n'en finit pas, puis « unhealthy » | Un `HEALTHCHECK` échoue | `docker compose ps` puis `docker compose logs <service>`. Pour le proxy : syntaxe nginx ? (`docker compose logs proxy`). |
| `nginx: [emerg] host not found in upstream` | Un nom de service est écrit « en dur » dans `proxy_pass` ou `upstream` et n'existe pas encore | Gardez la **variable** + `resolver` (chapitre 4). |
| `exec ./docker-entrypoint.sh: no such file` / `bad interpreter` | Fins de ligne Windows (CRLF) dans un script | `.gitattributes` force LF ; sinon `git config core.autocrlf input` puis re-cloner. |
| `permission denied` à l'écriture dans un conteneur | `read_only: true` : voulu ! | Écrivez dans `/tmp` (tmpfs) ou ajoutez un **volume** dédié pour ce chemin précis. |
| `npm ci` échoue au build | `package-lock.json` désynchronisé de `package.json` | `npm install` en local, commitez le lockfile. |

### Scaling

| Symptôme | Cause probable | Solution |
|---|---|---|
| `--scale api=3` ne crée qu'un conteneur | `container_name:` ou `ports:` fixe sur le service | Supprimez-les (l'API n'en a pas). |
| nginx ne voit pas les nouvelles instances | Nom écrit en dur, pas de `resolver`, ou cache DNS (5 s) | Variable + `resolver 127.0.0.11 valid=5s`, puis patientez. |
| L'interface montre une seule couleur | Une seule instance en marche | `docker compose ps api` ; `make scale N=3`. |
| 502 Bad Gateway pendant quelques secondes après une panne | Normal : nginx découvre l'instance morte à l'usage | `proxy_next_upstream` réessaie ; vérifiez qu'il est bien configuré. |
| Nombreux 429 dans l'interface | La limite de débit fait son travail | Voulu avec « rafale » ; sinon ajustez `rate`/`burst`. |
| Tous les clients ont la même IP dans les logs (`172.x.0.1`) | Docker Desktop (Mac/Windows) masque l'IP réelle ; le rate limiting s'applique alors à « tout le monde » ensemble | Sans impact pour la démo ; en production, placez le proxy sur l'hôte réseau ou derrière un LB qui transmet `X-Forwarded-For`, et configurez `real_ip_header`. |

### Trivy

| Symptôme | Solution |
|---|---|
| `TOOMANYREQUESTS` en téléchargeant la base | Réessayez plus tard, ou `--db-repository public.ecr.aws/aquasecurity/trivy-db:2` ; en CI, laissez l'action mettre la base en cache. |
| Scan lent la première fois | Téléchargement de la base (quelques dizaines de Mo) ; ensuite, cache. |
| « Aucun résultat » alors que vous attendiez des CVE | Filtres : `--severity`, `--ignore-unfixed`. Essayez sans. |
| Trop d'alertes | `--severity HIGH,CRITICAL --ignore-unfixed`, puis réduisez la surface (multi-stage, base minimale). |
| `trivy config` ne dit rien sur mon Compose | Normal : il ne l'analyse pas (chapitre 7.4). |

## 9.2 Glossaire

| Terme | Définition |
|---|---|
| **Capability (Linux)** | Un fragment de pouvoir de root (ex. changer le propriétaire d'un fichier). `cap_drop: ALL` les retire toutes. |
| **cgroup** | Mécanisme du noyau qui limite les ressources d'un groupe de processus. |
| **CVE** | *Common Vulnerabilities and Exposures* : identifiant public d'une faille connue (CVE-2021-23337). |
| **CVSS** | Score de 0 à 10 de la gravité d'une faille. |
| **CSP** | *Content Security Policy* : en-tête qui dit au navigateur d'où le contenu peut être chargé. |
| **Digest** | Empreinte SHA-256 immuable d'une image (`@sha256:…`). |
| **DNS round-robin** | Un nom qui renvoie plusieurs adresses IP, dans un ordre qui tourne. |
| **Healthcheck** | Commande qui indique si une application est réellement fonctionnelle. |
| **Idempotent** | Qu'on peut rejouer sans changer le résultat (GET, oui ; POST, non). |
| **Load balancer** | Répartiteur de charge : distribue les requêtes entre plusieurs instances. |
| **Multi-stage** | Dockerfile à plusieurs `FROM` : on ne garde que le résultat final. |
| **Namespace** | Mécanisme du noyau qui donne une vue isolée du système à un processus. |
| **OCI** | *Open Container Initiative* : standards des formats d'image et d'exécution. |
| **Rate limiting** | Limitation du nombre de requêtes par client et par durée. |
| **Registre** | Serveur qui stocke des images (Docker Hub, ghcr.io…). |
| **Reverse proxy** | Serveur placé devant des applications, qui relaie les requêtes. |
| **SARIF** | Format standard de rapports d'analyse de sécurité, lu par GitHub. |
| **SBOM** | *Software Bill of Materials* : inventaire des composants d'un logiciel. |
| **Scale out / up** | Ajouter des instances / agrandir une instance. |
| **Stateless** | Sans état local : n'importe quelle instance peut traiter n'importe quelle requête. |
| **Supply chain attack** | Attaque via les outils et dépendances utilisés pour construire/livrer un logiciel. |
| **VEX** | Déclaration « cette faille n'affecte pas mon produit, voici pourquoi ». |

## 9.3 Pour aller plus loin : un parcours en 8 étapes

1. **Ajoutez HTTPS** au proxy (certificat auto-signé en local, Let's Encrypt/Caddy en vrai).
2. **Ajoutez une base de données** (PostgreSQL) avec un **volume** nommé et un mot de passe via `secrets:` de Compose ; faites évoluer l'API pour stocker un vrai compteur partagé (c'est la correction du « problème du compteur en mémoire », 5.2).
3. **Ajoutez Redis** et partagez-y les sessions : constatez que les sessions survivent au changement d'instance.
4. **Observabilité** : exposez des métriques (`/metrics`), collectez-les avec Prometheus, visualisez avec Grafana ; journaux au format JSON (déjà le cas) vers Loki.
5. **Test de charge** avec `k6`, avec une route CPU-bound, pour **mesurer** le gain réel du scaling horizontal.
6. **Rolling update** : changez la version de l'API et mettez à jour les instances une par une sans coupure (Compose seul ne sait pas le faire : c'est le moment de passer à Swarm ou Kubernetes).
7. **Kubernetes** : transposez en `Deployment` + `Service` + `Ingress` + `HorizontalPodAutoscaler` ; scannez les manifestes avec `trivy config` et le cluster avec `trivy k8s`.
8. **Signature et vérification** des images avec `cosign`, politique d'admission qui refuse les images non signées.

## 9.4 Ressources

- Documentation Docker : <https://docs.docker.com> (Dockerfile reference, Compose file reference, Build best practices)
- Documentation Trivy : <https://trivy.dev>
- nginx : <https://nginx.org/en/docs/> (modules `ngx_http_upstream_module`, `ngx_http_limit_req_module`, `ngx_http_proxy_module`)
- Sécurité des actions GitHub : <https://docs.github.com/en/actions/reference/security/secure-use>
- Avis de l'incident Trivy : <https://github.com/aquasecurity/trivy/security/advisories/GHSA-69fq-xp46-6x23>
- CIS Docker Benchmark et OWASP Docker Security Cheat Sheet
- *The Twelve-Factor App* : <https://12factor.net>

## 9.5 Contribuer

Une coquille, une amélioration, un test qui échoue chez vous ? Ouvrez une *issue* ou une *pull request*. Les contributions de débutants sont bienvenues : ce dépôt est fait pour apprendre.
