# syntax=docker/dockerfile:1.7
# ──────────────────────────────────────────────────────────────────────────────
# API Node + TypeScript — build multi-stage, image finale minimale et non-root
# ──────────────────────────────────────────────────────────────────────────────

# ── Étape 1 : "build" — outils de compilation (TypeScript). Jetée après le build.
FROM node:25-alpine AS build
WORKDIR /app

# On copie d'abord les manifestes seuls : tant qu'ils ne changent pas,
# Docker réutilise la couche "npm ci" depuis le cache (build beaucoup plus rapide).
COPY package.json package-lock.json ./
RUN --mount=type=cache,target=/root/.npm npm ci

COPY tsconfig.json tsconfig.build.json ./
COPY src ./src
RUN npm run build

# ── Étape 2 : "runtime" — ce qui part réellement en production.
FROM node:25-alpine AS runtime
ENV NODE_ENV=production \
    PORT=3000

# Réduction de la surface d'attaque : l'API n'a besoin ni de npm, ni de npx, ni de yarn.
# (Moins de paquets embarqués = moins de CVE détectées par Trivy.)
RUN rm -rf /usr/local/lib/node_modules/npm /usr/local/bin/npm /usr/local/bin/npx \
           /opt/yarn-* /usr/local/bin/yarn /usr/local/bin/yarnpkg

WORKDIR /app
# --chown : les fichiers appartiennent à l'utilisateur non-root "node" (uid 1000, déjà présent dans l'image).
COPY --from=build --chown=node:node /app/dist ./dist
COPY --chown=node:node package.json ./

# Jamais root en runtime : si l'app est compromise, l'attaquant n'a pas les droits root dans le conteneur.
USER node
EXPOSE 3000

# Le "healthcheck" permet à Docker/Compose de savoir si l'app répond VRAIMENT (pas seulement si le process tourne).
HEALTHCHECK --interval=10s --timeout=3s --start-period=5s --retries=3 \
  CMD ["node", "-e", "fetch('http://127.0.0.1:3000/health').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))"]

# Forme "exec" (tableau JSON) : node devient le PID 1 et reçoit directement SIGTERM (arrêt propre).
CMD ["node", "dist/server.js"]
