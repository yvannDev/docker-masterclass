# 02 · Le Dockerfile, de zéro à senior

> **Objectif** : savoir écrire un Dockerfile rapide à construire, petit, sûr, et expliquer chaque ligne.

Un **Dockerfile** est la recette qui construit une image. Chaque instruction crée une couche (voir [chapitre 1](01-docker-fondamentaux.md#14-images-et-couches)).

## 2.1 Les instructions essentielles

| Instruction | Rôle | À savoir |
|---|---|---|
| `FROM image:tag` | Image de départ. Ouvre une nouvelle *étape* (stage). | Préférez un tag précis (`node:24-alpine`), jamais `latest`. Idéal : tag **+ digest**. |
| `WORKDIR /app` | Dossier de travail (créé s'il n'existe pas). | Évitez `RUN cd …`. |
| `COPY src dest` | Copie des fichiers du contexte de build vers l'image. | `--chown=user:group` règle les droits dès la copie. |
| `ADD` | Comme COPY + décompression d'archives + URL. | **Évitez** : comportements implicites. Utilisez `COPY` (Trivy : DS-0005). |
| `RUN cmd` | Exécute une commande pendant le **build**. | Chaîner avec `&&` pour limiter les couches ; nettoyer dans la même couche. |
| `ENV K=V` | Variable d'environnement (build **et** runtime). | **Jamais de secret** : visible via `docker inspect` et `docker history`. |
| `ARG K=V` | Variable disponible seulement pendant le build. | Pas pour les secrets non plus (utilisez `RUN --mount=type=secret`). |
| `EXPOSE 3000` | Documente le port d'écoute. | N'ouvre rien ! C'est `-p` / `ports:` qui publie. |
| `USER 1000` | Utilisateur du processus final. | **Toujours non-root.** Préférez un UID numérique. |
| `HEALTHCHECK` | Commande qui dit si l'app est saine. | Permet à Docker/Compose d'attendre qu'un service soit *vraiment* prêt. |
| `ENTRYPOINT` | Exécutable fixe du conteneur. | Rarement nécessaire pour une app simple. |
| `CMD` | Commande par défaut (remplaçable à `docker run`). | **Forme *exec*** : `["node","server.js"]`. |

### CMD : forme *shell* vs forme *exec* (piège classique)

```dockerfile
CMD npm start                     # ❌ forme shell → lance /bin/sh -c "npm start"
CMD ["node", "dist/server.js"]    # ✅ forme exec → node est le PID 1
```

Avec la forme *shell*, le PID 1 est un `sh` qui **ne relaie pas SIGTERM** à votre application : `docker stop` attend 10 secondes puis tue brutalement le conteneur (requêtes en cours coupées). Avec la forme *exec*, Node reçoit SIGTERM directement et peut s'arrêter proprement (c'est ce que fait `api/src/server.ts`).

## 2.2 Le cache de build : l'ordre des instructions est capital

Docker rejoue le Dockerfile de haut en bas et **s'arrête de réutiliser le cache à la première instruction modifiée** ; tout ce qui suit est reconstruit.

```dockerfile
# ❌ Lent : la moindre modification du code relance npm install
COPY . .
RUN npm install

# ✅ Rapide : npm ci ne se relance que si package*.json change
COPY package.json package-lock.json ./
RUN npm ci
COPY . .
```

Bonus BuildKit : un **cache monté** conserve le cache npm entre les builds, même quand la couche est invalidée :

```dockerfile
RUN --mount=type=cache,target=/root/.npm npm ci
```

## 2.3 Le build multi-stage

Le build d'une application a besoin d'outils (compilateur TypeScript, Tailwind, Vite, `node_modules` de dev…) dont la production n'a **pas** besoin. Le multi-stage utilise plusieurs `FROM` : on construit dans une étape lourde, puis on ne copie que le résultat dans une étape finale minimale.

### Notre front : `web/Dockerfile`

```dockerfile
# ── Étape 1 : build — Node, npm, TypeScript, Tailwind…
FROM node:24-alpine AS build
WORKDIR /app
COPY package.json package-lock.json ./
RUN --mount=type=cache,target=/root/.npm npm ci
COPY . .
RUN npm run build                          # tsc (types) + vite build → /app/dist

# ── Étape 2 : runtime — nginx non-root, rien d'autre
FROM nginxinc/nginx-unprivileged:1.30-alpine AS runtime
COPY --chown=nginx:nginx nginx.conf /etc/nginx/conf.d/default.conf
COPY --from=build --chown=nginx:nginx /app/dist /usr/share/nginx/html
USER 101:101
EXPOSE 8080
HEALTHCHECK --interval=10s --timeout=3s --start-period=3s --retries=3 \
  CMD wget -qO /dev/null http://127.0.0.1:8080/ || exit 1
```

Ce que ça apporte :

- **Poids** : l'image finale ne contient que nginx et trois fichiers (HTML/JS/CSS), pas Node ni 90 paquets npm.
- **Sécurité** : pas de compilateur, pas de npm, pas de code source dans l'image qui tourne en production → *beaucoup* moins de surface d'attaque et de CVE.
- **Séparation des préoccupations** : on change d'outil de build sans toucher au runtime.

### Notre API : `api/Dockerfile`

```dockerfile
FROM node:24-alpine AS build
WORKDIR /app
COPY package.json package-lock.json ./
RUN --mount=type=cache,target=/root/.npm npm ci
COPY tsconfig.json tsconfig.build.json ./
COPY src ./src
RUN npm run build                          # tsc → /app/dist

FROM node:24-alpine AS runtime
ENV NODE_ENV=production PORT=3000
RUN rm -rf /usr/local/lib/node_modules/npm /usr/local/bin/npm /usr/local/bin/npx \
           /opt/yarn-* /usr/local/bin/yarn /usr/local/bin/yarnpkg
WORKDIR /app
COPY --from=build --chown=node:node /app/dist ./dist
COPY --chown=node:node package.json ./
USER node
EXPOSE 3000
HEALTHCHECK --interval=10s --timeout=3s --start-period=5s --retries=3 \
  CMD ["node", "-e", "fetch('http://127.0.0.1:3000/health').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))"]
CMD ["node", "dist/server.js"]
```

Points à remarquer, ligne par ligne :

| Ligne | Pourquoi |
|---|---|
| `COPY package.json package-lock.json ./` puis `npm ci` | Cache de build + installation **exactement** conforme au lockfile (`npm ci` échoue si le lockfile et `package.json` divergent). |
| `rm -rf … npm npx yarn` | Le runtime n'exécute que `node` : npm et yarn embarquent leurs propres dépendances, donc leurs propres CVE. On les supprime. |
| `COPY --chown=node:node` | Les fichiers appartiennent à l'utilisateur non-root dès la copie (évite un `RUN chown` qui dupliquerait la couche). |
| `USER node` | Si l'application est compromise, l'attaquant n'est **pas root** dans le conteneur. |
| `HEALTHCHECK` avec `node -e` | Pas besoin d'installer `curl` (une dépendance de plus à scanner). |
| `CMD [...]` forme *exec* | `node` = PID 1 → reçoit SIGTERM → arrêt propre. |

## 2.4 Le fichier `.dockerignore`

Le *contexte de build* est le dossier envoyé au daemon Docker. `.dockerignore` (même principe que `.gitignore`) en exclut des fichiers :

```
node_modules
dist
.git
.env*
```

Trois raisons : **vitesse** (contexte léger), **cache** (un fichier non pertinent modifié ne casse pas le cache), **sécurité** (un `.env` ne doit jamais atterrir dans une image via un `COPY . .`).

## 2.5 Liste de contrôle d'un bon Dockerfile

- [ ] Image de base **précise** et **minimale** (`alpine`, `slim`, `distroless`), tag fixé.
- [ ] **Multi-stage** : outils de build absents de l'image finale.
- [ ] `USER` **non-root**, de préférence en UID numérique.
- [ ] Dépendances installées avec un **lockfile** (`npm ci`), jamais `npm install`.
- [ ] Manifestes copiés **avant** le code (cache).
- [ ] `.dockerignore` présent.
- [ ] **Aucun secret** dans `ENV`, `ARG`, ni dans un fichier copié.
- [ ] `HEALTHCHECK` défini.
- [ ] `CMD` en forme **exec**.
- [ ] `COPY` plutôt que `ADD`.
- [ ] Paquets système : `--no-install-recommends`, versions épinglées si possible, cache nettoyé **dans la même couche**.
- [ ] Le Dockerfile passe `trivy config` sans alerte (chapitre 6).

## 2.6 Exercice : un Dockerfile à ne pas imiter

[`examples/vulnerable/Dockerfile`](../examples/vulnerable/Dockerfile) cumule volontairement les erreurs. Trouvez-les toutes, puis comparez avec le verdict de Trivy au [chapitre 6](06-trivy.md#64-exemple-réel--un-dockerfile-bourré-derreurs). (Spoiler : il y en a 7 que Trivy détecte, dont un classé **CRITICAL**.)

➡️ Suite : [03 · Docker Compose](03-docker-compose.md)
