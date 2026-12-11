# 04 · Le reverse proxy nginx

> **Objectif** : comprendre pourquoi on place nginx devant ses applications, et lire notre `proxy/nginx.conf` ligne par ligne.

## 4.1 Proxy, reverse proxy : quelle différence ?

- Un **proxy** (« forward ») est placé devant les **clients** : il sort sur Internet *à leur place* (proxy d'entreprise).
- Un **reverse proxy** est placé devant les **serveurs** : les clients croient parler au serveur, mais parlent au proxy qui relaie vers les applications en coulisses.

```
 Navigateur ──► [ reverse proxy nginx :8080 ] ──┬──►  web   (fichiers statiques)
                                                └──►  api ×N (répartis)
```

## 4.2 Ce que le reverse proxy apporte

| Rôle | Bénéfice | Dans ce projet |
|---|---|---|
| **Point d'entrée unique** | Un seul port exposé ; les applications restent privées | `ports:` uniquement sur `proxy` |
| **Répartition de charge** | Plusieurs instances derrière un seul nom | `/api/` → toutes les instances `api` |
| **Routage** | `/` → front, `/api/` → backend, sur le même domaine (donc pas de CORS) | `location /` et `location /api/` |
| **Durcissement centralisé** | En-têtes de sécurité, limitation de débit, filtrage, un seul endroit à surveiller | blocs `add_header`, `limit_req`, `limit_except` |
| **Terminaison TLS** | HTTPS géré à un seul endroit (non activé ici, voir 4.6) | — |
| **Tolérance aux pannes** | Réessaie sur une autre instance | `proxy_next_upstream` |
| **Observabilité** | Un journal d'accès central avec l'instance choisie | `log_format lb … upstream=` |

## 4.3 `proxy/nginx.conf`, bloc par bloc

### Journal d'accès enrichi

```nginx
log_format lb '$remote_addr "$request" $status rt=$request_time upstream=$upstream_addr';
```

`$upstream_addr` indique **quelle instance** a répondu. Avec `docker compose logs proxy`, on *voit* la répartition :

```
127.0.0.1 "GET /api/whoami HTTP/1.1" 200 rt=0.001 upstream=127.0.0.3:3000
127.0.0.1 "GET /api/whoami HTTP/1.1" 200 rt=0.000 upstream=127.0.0.2:3000
```

### Limitation de débit

```nginx
limit_req_zone $binary_remote_addr zone=api_limit:10m rate=20r/s;
limit_req_status 429;
…
location /api/ {
    limit_req zone=api_limit burst=40 nodelay;
```

Algorithme du *seau percé* (leaky bucket), **par adresse IP** :

- `rate=20r/s` : débit moyen autorisé.
- `burst=40` : on tolère un pic de 40 requêtes d'un coup (une page qui fait plusieurs appels simultanés ne doit pas être punie).
- `nodelay` : les requêtes du pic sont servies immédiatement (sinon nginx les ralentit pour lisser).
- Au-delà → **429 Too Many Requests**. C'est ce que déclenche le bouton « rafale de 100 » de l'interface.

Protège contre : force brute, scraping agressif, petits dénis de service. (Ce n'est **pas** une défense contre une attaque distribuée massive : cela se traite en amont, chez un CDN / WAF.)

### Résolution DNS dynamique : le cœur du scaling

```nginx
resolver 127.0.0.11 valid=5s ipv6=off;
…
set $api_upstream http://api:3000;
proxy_pass $api_upstream;
```

Le piège : avec `proxy_pass http://api:3000;` écrit « en dur », nginx résout le nom **une seule fois, au démarrage**, et garde l'adresse en mémoire. Si vous lancez ensuite `--scale api=5`, nginx ne verra jamais les trois nouvelles instances.

La parade, en deux temps :

1. `resolver 127.0.0.11` désigne le DNS intégré de Docker, et `valid=5s` limite à 5 secondes la durée de vie du cache DNS de nginx.
2. Utiliser une **variable** dans `proxy_pass` force nginx à passer par ce resolver à l'exécution plutôt qu'au démarrage.

Docker répond à « api » avec **toutes** les adresses des conteneurs du service ; nginx répartit les requêtes entre elles.

### En-têtes de sécurité

```nginx
add_header X-Content-Type-Options "nosniff" always;
add_header X-Frame-Options "DENY" always;
add_header Referrer-Policy "no-referrer" always;
add_header Permissions-Policy "geolocation=(), microphone=(), camera=()" always;
add_header Cross-Origin-Opener-Policy "same-origin" always;
add_header Content-Security-Policy "default-src 'self'; script-src 'self'; style-src 'self'; …; frame-ancestors 'none'" always;
```

| En-tête | Protège contre |
|---|---|
| `X-Content-Type-Options: nosniff` | Le navigateur qui « devine » le type d'un fichier et exécute un fichier texte comme du script. |
| `X-Frame-Options: DENY` + `frame-ancestors 'none'` | **Clickjacking** : votre page affichée dans une iframe invisible sur un site piégé. |
| `Content-Security-Policy` | **XSS** : n'autorise que les scripts/styles servis par votre propre origine ; un script injecté est refusé. |
| `Referrer-Policy: no-referrer` | Fuite d'URL internes vers d'autres sites. |
| `Permissions-Policy` | Accès à la caméra, au micro, à la géolocalisation. |

`always` : l'en-tête est aussi envoyé sur les réponses d'erreur (404, 502…).

> ⚠️ **Piège nginx n°1** : si un bloc `location` contient *un seul* `add_header`, il **remplace tous** ceux hérités du bloc `server`. C'est pourquoi les en-têtes de sécurité sont déclarés au niveau `server` et qu'aucun `location` n'en ajoute.
>
> 💡 **Pourquoi la CSP est stricte ici** : notre front n'a ni script inline ni style inline (le build Vite produit des fichiers externes ; la barre de progression de l'interface est réglée via `element.style.width` en JavaScript, ce que `style-src 'self'` autorise, contrairement à un attribut `style="…"` écrit dans le HTML).

### Fermer les portes

```nginx
server_tokens off;                     # pas de numéro de version dans « Server: nginx »
client_max_body_size 16k;              # corps de requête borné (413 au-delà)
client_body_timeout 10s;               # un client lent ne monopolise pas une connexion
location ~ /\. { return 404; }         # .env, .git, .htaccess… introuvables
location /api/ {
    limit_except GET HEAD { deny all; }   # écriture refusée (403) : cette API n'en a pas besoin
```

`limit_except GET HEAD { deny all; }` signifie : « pour toute méthode **sauf** GET et HEAD, refuser ». Dès qu'une vraie API aura besoin de `POST`, on l'autorisera explicitement, route par route.

### Tolérance aux pannes

```nginx
proxy_connect_timeout 2s;
proxy_read_timeout 10s;
proxy_next_upstream error timeout http_502 http_503 http_504;
proxy_next_upstream_tries 3;
```

Si l'instance choisie refuse la connexion, ne répond pas dans les 2 s, ou renvoie 502/503/504, nginx **réessaie** sur une autre (jusqu'à 3 essais). nginx ne rejoue jamais automatiquement une requête non idempotente (`POST`…). Illustré au [chapitre 5](05-scaling-horizontal.md#55-la-panne-dune-instance).

## 4.4 Observer le proxy

```bash
docker compose logs -f proxy                          # journal d'accès avec upstream=…
curl -sI http://localhost:8080/ | head                # voir les en-têtes de sécurité
curl -i -X DELETE http://localhost:8080/api/whoami    # → 403
curl -i http://localhost:8080/.env                    # → 404
```

## 4.5 Tester avant de déployer

```bash
# Valider la syntaxe d'une configuration nginx sans la lancer (avec le même binaire que la prod) :
docker run --rm -v "$PWD/proxy/nginx.conf:/etc/nginx/conf.d/default.conf:ro" \
  nginxinc/nginx-unprivileged:1.30-alpine nginx -t
```

> Notre configuration ne résout aucun nom au démarrage (les noms `api` et `web` sont dans des variables résolues à la volée), donc `nginx -t` fonctionne même hors du réseau Compose.

## 4.6 Pour la production : HTTPS

Ce projet écoute en HTTP pour rester simple. En production :

1. Ajoutez un `server { listen 8443 ssl; … }` avec vos certificats (Let's Encrypt via `certbot`, ou un proxy frontal type Caddy / Traefik qui les gère automatiquement), ou terminez le TLS chez votre fournisseur (load balancer cloud, CDN).
2. Ajoutez `Strict-Transport-Security: max-age=63072000; includeSubDomains` (à ne mettre qu'une fois HTTPS réellement en place, car le navigateur s'en souvient longtemps).
3. Redirigez HTTP → HTTPS.

## 4.7 À retenir

- Le reverse proxy est l'endroit idéal pour **centraliser** sécurité et répartition.
- Pour que nginx suive les conteneurs qui apparaissent et disparaissent : `resolver` Docker + **variable** dans `proxy_pass`.
- Les protections se testent : voir `scripts/test-security.sh`.

➡️ Suite : [05 · Scaling horizontal et load balancing](05-scaling-horizontal.md)
