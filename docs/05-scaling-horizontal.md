# 05 · Scaling horizontal et load balancing

> **Objectif** : comprendre *pourquoi* et *comment* on multiplie les instances d'une application, voir la charge se répartir en direct, et provoquer une panne pour constater que personne ne s'en aperçoit.

## 5.1 Scale up ou scale out ?

![Scale up vs scale out](images/scaling-vertical-horizontal.svg)

| | **Vertical** (*scale up*) | **Horizontal** (*scale out*) |
|---|---|---|
| Principe | Une machine plus puissante | Plus de machines (ou conteneurs) identiques |
| Simplicité | ✅ Rien à changer dans l'appli | ⚠️ L'appli doit être conçue pour |
| Plafond | ❌ Limite physique, coût qui explose | ✅ Quasi illimité, coût linéaire |
| Panne | ❌ Point unique de défaillance | ✅ Les autres instances continuent |
| Mise à jour | ❌ Redémarrage = coupure | ✅ Instance par instance, sans coupure |

En pratique on combine les deux : une taille d'instance raisonnable, **et** plusieurs instances.

## 5.2 Le prérequis : une application *sans état* (stateless)

Si trois instances se partagent le trafic, **la requête suivante d'un même utilisateur peut arriver sur une autre instance**. Tout ce qui est gardé *dans la mémoire ou sur le disque d'une instance* devient alors un problème :

| Ce qui casse | Pourquoi | La solution |
|---|---|---|
| Sessions utilisateur en mémoire | L'instance B ne connaît pas la session ouverte sur A | Stockage partagé (Redis), ou **jeton signé** (JWT) côté client |
| Fichiers téléversés sur le disque local | Invisible depuis les autres instances | Stockage objet (S3…) ou volume partagé |
| Cache en mémoire | Chaque instance a son propre cache, incohérent | Cache partagé (Redis, Memcached) |
| Tâches planifiées (cron) dans l'appli | Exécutées N fois, une par instance | Un service dédié, ou un verrou distribué |
| Compteurs en mémoire | Chaque instance compte de son côté | Base de données / Redis |

> 🔎 **On le voit dans la démo** : `/api/whoami` renvoie `requestsServed`, un compteur **en mémoire**. Chaque instance a le sien. Si cet état était important, il serait faux dès la deuxième instance. L'API de ce projet est volontairement sans état *métier* ; ce compteur est là pour illustrer précisément le problème.

Règle d'or : *l'état vit dans un service dédié (base de données, cache), jamais dans l'instance*. C'est le facteur n°6 des « Twelve-Factor App » (processus sans état).

## 5.3 La démo : observer la répartition

```bash
docker compose up -d --build --wait         # démarre avec 2 instances d'API
open http://localhost:8080                  # (ou ouvrez-le dans votre navigateur)
```

Dans l'interface, cliquez sur **« Envoyer 30 requêtes »** : la bande de carrés se colore selon le conteneur qui a répondu ; deux couleurs apparaissent.

![Aperçu de l'interface](images/apercu-interface.svg)

*(Aperçu illustratif de l'interface.)*

Maintenant, **passez à 5 instances, sans rien arrêter** :

```bash
docker compose up -d --scale api=5 --no-recreate --wait
docker compose ps api
```

Attendez ~5 secondes, puis relancez une série : cinq couleurs. Aucune modification de configuration, aucun rechargement de nginx.

Reculez à 2 instances de la même façon (`--scale api=2`) : les couleurs en trop disparaissent.

En ligne de commande :

```bash
./scripts/test-loadbalancing.sh 30 3       # 30 requêtes, échoue s'il y a moins de 3 instances distinctes
```

```
Réponses reçues : 30/30 — instances distinctes : 3

  3f9a1c7b2d4e   10  █████████████
  a81e6d0c95f2   10  █████████████
  c27b45e8109a   10  █████████████

OK : la charge est répartie entre 3 instances.
```

*(Format de sortie réel du script ; les identifiants de conteneurs sont ici illustratifs. L'équilibre 10 / 10 / 10 est celui d'un essai réel sur simulation, voir 5.7.)*

## 5.4 Comment ça marche, de bout en bout

![Répartition de charge](images/load-balancing.svg)

1. Le navigateur envoie `GET /api/whoami` au proxy (port 8080).
2. nginx doit savoir à qui relayer. Il interroge le **DNS intégré de Docker** (`127.0.0.11`) pour le nom `api`.
3. Docker répond avec **toutes** les adresses des conteneurs du service `api` (par exemple `172.18.0.3`, `.4`, `.5`) ; l'ordre de la réponse tourne d'une requête à l'autre.
4. nginx choisit une adresse et relaie la requête ; l'instance répond ; nginx renvoie la réponse au navigateur.
5. Toutes les 5 secondes (`valid=5s`), nginx redemande la liste : les instances ajoutées ou retirées sont prises en compte.

### Équilibre « statistique », pas « chacun son tour » strict

Dans nos essais, 30 requêtes séquentielles se sont réparties 9 / 12 / 9 lors d'une série, puis 10 / 10 / 10 lors d'une autre. C'est normal : avec cette technique, la répartition dépend de l'**ordre des adresses renvoyées par le DNS**, qui tourne mais n'est pas un compteur strict. Sur beaucoup de requêtes, c'est équilibré ; sur 6 requêtes, pas forcément 2-2-2.

> C'est le compromis assumé de ce projet : on gagne la **découverte automatique** des instances (zéro configuration pour scaler) au prix d'un équilibre approximatif. Si vous avez besoin d'une stratégie précise (`least_conn`, pondération, sessions collantes), utilisez un bloc `upstream` explicite : voir `proxy/examples/upstream-strategies.conf.example`.

### Les stratégies de répartition de nginx

| Stratégie | Directive | Principe | Quand l'utiliser |
|---|---|---|---|
| Round-robin | *(défaut)* | Chacun son tour | Requêtes homogènes |
| Moins de connexions | `least_conn;` | Vers l'instance la moins occupée | Durées de requêtes très variables |
| Hash d'IP | `ip_hash;` | Même client → même instance | Si l'appli garde un état local (à éviter) |
| Pondération | `weight=3` | Plus de trafic vers les machines puissantes | Instances de tailles différentes |
| Secours | `backup` | N'est utilisée que si les autres sont HS | Instance de secours |

## 5.5 La panne d'une instance

![Panne et réessai](images/panne-et-reessai.svg)

Le but d'un load balancer n'est pas seulement de répartir : c'est aussi de **masquer les pannes**.

```bash
docker compose up -d --scale api=3 --no-recreate --wait
./scripts/chaos-test.sh
```

Le script tue une instance (`docker kill`), envoie 40 requêtes *immédiatement* et vérifie qu'aucune n'échoue, puis remet l'instance en place.

Ce qui se passe :

1. nginx ne sait pas encore que l'instance est morte (son cache DNS dure jusqu'à 5 s).
2. Quand il tombe dessus, la connexion échoue (refusée, ou *timeout* après 2 s selon la façon dont l'instance a disparu : `proxy_connect_timeout 2s`).
3. `proxy_next_upstream error timeout …` : nginx **réessaie** sur une autre instance et renvoie un `200` au navigateur.
4. Dans le journal d'accès, la trace est visible : `upstream=172.18.0.3:3000, 172.18.0.4:3000` signifie « essayé sur .3 (en échec), réussi sur .4 ».
5. Moins de 5 s plus tard, le DNS de Docker ne liste plus l'instance morte et plus aucun essai n'est perdu.

Résultat réel d'un essai (voir 5.7) : **40 requêtes sur 40 en `200`** malgré l'instance tuée ; 17 d'entre elles ont nécessité un réessai.

### Détection passive vs active

nginx open source ne fait que de la détection **passive** : il découvre qu'une instance est tombée *en lui envoyant une vraie requête* (d'où la requête retardée). La détection **active** (sondes périodiques sur `/health` avant d'y envoyer du trafic) est une fonction de nginx Plus, ou de HAProxy, Traefik, Envoy. Ici, Docker fait la sonde active à sa manière : une instance dont le `HEALTHCHECK` échoue est marquée *unhealthy* et `depends_on` en tient compte au démarrage. Pour que des instances *unhealthy* soient aussi retirées du trafic en cours de route, il faut un orchestrateur (Swarm, Kubernetes) ou un proxy à détection active.

## 5.6 Dimensionner : combien d'instances ?

Quelques repères, à vérifier par la mesure :

- **Pour la disponibilité** : minimum **2** instances (une peut tomber ou être mise à jour pendant que l'autre sert).
- **Pour la capacité** : mesurez le débit d'**une** instance sous charge (outils : `hey`, `wrk`, `k6`), puis `instances = charge visée ÷ débit par instance`, avec une marge (30 à 50 %) pour les pics et la perte d'une instance.
- Gardez à l'esprit que **Node.js exécute le JavaScript sur un seul cœur** par processus : pour une API *CPU-bound*, le gain du scaling horizontal est direct. Pour une API surtout *I/O-bound* (attente de base de données), une instance gère déjà beaucoup de requêtes concurrentes ; ajoutez surtout des instances pour la **résilience**.
- Pour un test de charge sur ce projet, relevez d'abord la limite `limit_req` du proxy (20 req/s), sinon c'est elle que vous mesurerez.

## 5.7 Ce qui a été vérifié, et comment

Transparence : l'environnement dans lequel cette documentation a été écrite n'avait pas de démon Docker. Voici ce qui a été **réellement exécuté** :

| Vérification | Comment |
|---|---|
| Config nginx du proxy (`proxy/nginx.conf`) | Testée **telle quelle**, avec un vrai nginx : round-robin vers 3 instances, 429 en rafale, en-têtes, `403` sur `DELETE`, `404` sur `/.env`, `413` sur un gros corps, **panne d'une instance → 40/40 en 200**. Seuls changent pour le test : l'adresse du resolver, le port d'écoute et le chemin du journal. Le DNS Docker était simulé par `dnsmasq` renvoyant plusieurs adresses pour `api` (comportement équivalent). |
| `docker-compose.yml` | Validé et résolu par le **vrai binaire Docker Compose** (`docker compose config`) : un conflit `pids_limit` / `deploy.resources.limits` a été détecté et corrigé. |
| API TypeScript | Tests unitaires (5/5), build, démarrage réel, arrêt gracieux sur SIGTERM. |
| Front | Type-check + build Vite ; HTML produit sans script ni style inline (compatible CSP). |
| Trivy (`config`, `fs` secrets) | Exécuté (v0.70.0, binaire vérifié par checksum) sur les Dockerfile, le dépôt et de faux secrets. |
| Workflows GitHub | Validés par `actionlint`. |
| **Non exécuté ici** | Les `docker build` / `docker compose up` eux-mêmes, les tests *conteneurs* de `test-security.sh` (partie 2), `chaos-test.sh`, et les scans de **CVE** d'images (la base de vulnérabilités n'était pas téléchargeable depuis ce réseau). Ils sont prévus pour tourner dans votre machine et dans la CI (job `integration`). |

Si l'un de ces scripts échoue chez vous, c'est une information précieuse : ouvrez une *issue* avec la sortie.

## 5.8 Les limites de `--scale` avec Compose

- **Une seule machine** : les réplicas partagent le même hôte. Si l'hôte tombe, tout tombe. Pour répartir sur plusieurs machines : Docker Swarm, Kubernetes, Nomad…
- **Pas de mise à jour progressive** intégrée (*rolling update*), pas d'autoscaling.
- **Un seul load balancer** : le proxy est lui-même un point unique de défaillance. En production, on en met 2+ derrière un load balancer du cloud ou une IP flottante.

Le même concept côté Kubernetes : un `Deployment` (`replicas: 3`) + un `Service` (le load balancer interne, équivalent du DNS « api ») + un `Ingress` (le reverse proxy) + un `HorizontalPodAutoscaler` (scaling automatique selon le CPU). Les notions apprises ici se transposent directement.

➡️ Suite : [06 · Trivy](06-trivy.md)
