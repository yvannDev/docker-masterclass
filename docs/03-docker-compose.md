# 03 · Docker Compose

> **Objectif** : décrire une application multi-conteneurs dans **un seul fichier**, la lancer en une commande, et comprendre chaque ligne de notre `docker-compose.yml`.

## 3.1 Pourquoi Compose ?

Notre application a trois services (proxy, web, api). Sans Compose, il faudrait créer à la main les réseaux, lancer trois `docker run` avec une dizaine d'options chacun, dans le bon ordre. Compose remplace tout ça par un fichier **déclaratif** versionnable dans Git : on décrit l'état voulu, Compose s'occupe de l'atteindre.

```bash
docker compose up -d --build --wait   # construit, crée réseaux + conteneurs, attend qu'ils soient "healthy"
docker compose down                   # supprime conteneurs et réseaux
```

> `docker compose` (avec un espace) est la version actuelle, intégrée à Docker. L'ancien `docker-compose` (avec un tiret) n'est plus maintenu.

## 3.2 Anatomie d'un fichier Compose

```yaml
name: docker-masterclass        # nom du projet (préfixe des conteneurs et réseaux)

services:                        # les conteneurs à faire tourner
  api:
    build: ./api                 # construire depuis un Dockerfile…
    image: docker-masterclass/api:local   # …et nommer l'image obtenue
    environment: { PORT: "3000" }
    expose: ["3000"]             # port visible des AUTRES conteneurs (n'ouvre rien sur l'hôte)
    networks: [backend]
    healthcheck: {…}
    depends_on: {…}
    deploy: { replicas: 2, resources: { limits: {…} } }

networks:                        # réseaux virtuels
  backend: { internal: true }

volumes: {}                      # volumes nommés (aucun ici : notre app est sans état)
```

### `ports` vs `expose` : la différence qui protège

| | Effet | Dans notre projet |
|---|---|---|
| `ports: ["8080:8080"]` | **Publie** le port sur l'hôte : accessible depuis votre machine (et le réseau, selon l'IP d'écoute). | Seulement `proxy`. |
| `expose: ["3000"]` | Documente le port ; accessible **uniquement** depuis les autres conteneurs du même réseau. | `web` et `api`. |

Un attaquant extérieur ne peut donc atteindre ni l'API ni le serveur de fichiers directement : tout passe par le proxy, où sont centralisées les protections (chapitre 4).

## 3.3 Notre `docker-compose.yml`, commenté

### Le bloc de durcissement réutilisable (ancre YAML)

```yaml
x-hardening: &hardening
  restart: unless-stopped
  read_only: true
  tmpfs: [/tmp]
  cap_drop: [ALL]
  security_opt: ["no-new-privileges:true"]
  logging:
    driver: json-file
    options: { max-size: "10m", max-file: "3" }
```

`x-…` est une *extension* (ignorée par Compose) ; `&hardening` crée une **ancre**, que chaque service réutilise avec `<<: *hardening`. Un seul endroit à modifier pour durcir toute la stack.

| Option | Ce qu'elle empêche |
|---|---|
| `read_only: true` | Un attaquant ne peut pas déposer un outil, modifier le code ou la config dans le conteneur. |
| `tmpfs: [/tmp]` | Seul endroit inscriptible, **en mémoire** : rien ne survit au redémarrage. |
| `cap_drop: [ALL]` | Retire toutes les *capabilities* Linux (`NET_RAW`, `CHOWN`, `SETUID`…). Servir du HTTP n'en nécessite aucune. |
| `no-new-privileges` | Interdit à un processus de gagner des privilèges (binaires setuid, etc.). |
| `logging … max-size` | Évite qu'un service bavard remplisse le disque de l'hôte. |
| `restart: unless-stopped` | Redémarre le conteneur s'il plante (pas si vous l'avez arrêté vous-même). |

### Les réseaux : segmentation par rôle

```yaml
networks:
  edge: {}                       # accès sortant ; sert uniquement à publier le port du proxy
  frontend: { internal: true }   # proxy ↔ web
  backend:  { internal: true }   # proxy ↔ api
```

Un réseau **`internal: true`** n'a **aucune** route vers l'extérieur : un conteneur de l'API compromis ne peut ni télécharger un outil d'attaque, ni exfiltrer des données vers Internet. Le proxy est le seul à toucher `edge`. `web` ne peut pas parler à `api` (réseaux différents) : on applique le **principe du moindre privilège** au réseau.

### Healthchecks et `depends_on`

```yaml
proxy:
  depends_on:
    web: { condition: service_healthy }
    api: { condition: service_healthy }
```

`depends_on` seul garantit seulement l'**ordre de démarrage**, pas que le service soit prêt. Avec `condition: service_healthy`, Compose attend que le `HEALTHCHECK` (défini dans les Dockerfile de `api` et `web`, et dans le Compose pour `proxy`) passe au vert. Avec `up --wait`, la commande ne rend la main que lorsque tout est opérationnel : parfait en CI.

### Limites de ressources

```yaml
deploy:
  resources:
    limits: { cpus: "0.50", memory: 128M, pids: 128 }
```

Sans limites, un conteneur qui fuit en mémoire peut faire tomber toute la machine. Avec : seul **ce** conteneur est tué (OOM) puis redémarré. `pids` protège contre les *fork bombs*.

### Pas de `container_name`, pas de `ports` sur l'API

C'est **ce qui rend le scaling possible** : un nom de conteneur fixe ou un port hôte fixe interdisent d'avoir deux instances. Voir [chapitre 5](05-scaling-horizontal.md).

## 3.4 Commandes de tous les jours

```bash
docker compose up -d --build --wait        # démarrer (et reconstruire si le code a changé)
docker compose ps                          # état + santé de chaque conteneur
docker compose logs -f proxy               # logs d'un service (sans nom : tous)
docker compose exec api sh                 # shell dans un conteneur qui tourne
docker compose exec -T api id -u           # -T : sans terminal (scripts, CI)
docker compose up -d --scale api=5 --no-recreate   # changer le nombre d'instances
docker compose build --no-cache            # reconstruire sans cache
docker compose config                      # affiche le fichier RÉSOLU (ancres, variables) et le VALIDE
docker compose down -v                     # tout supprimer, volumes compris
```

> 💡 `docker compose config` est votre ami : il valide la syntaxe et montre le résultat final après fusion des ancres et substitution des variables. (C'est ainsi que, pendant la rédaction de ce projet, un conflit entre `pids_limit` et `deploy.resources.limits` a été détecté avant même de lancer quoi que ce soit.)

## 3.5 Variables d'environnement et secrets

- `${PROXY_PORT:-8080}` : substitution avec valeur par défaut. On les définit dans un fichier `.env` à côté du compose (modèle : `.env.example`). Le vrai `.env` est dans `.gitignore`.
- Pour de **vrais secrets** (mots de passe de base de données, clés d'API), n'utilisez pas `environment:` en clair dans Git : préférez `secrets:` de Compose, ou un gestionnaire de secrets (Vault, secrets du cloud, GitHub Secrets en CI).

## 3.6 Compose, c'est pour quoi faire ?

| Usage | Adapté ? |
|---|---|
| Développement local, démos, tutoriels | ✅ Idéal |
| Tests d'intégration en CI | ✅ Idéal (voir `integration` dans le workflow) |
| Petite production sur **une seule** machine | ⚠️ Possible, avec les garde-fous ci-dessus |
| Production multi-machines, haute disponibilité, mises à jour progressives | ❌ → Kubernetes, Nomad, ou un service managé (voir chapitre 9) |

➡️ Suite : [04 · Reverse proxy nginx](04-reverse-proxy-nginx.md)
