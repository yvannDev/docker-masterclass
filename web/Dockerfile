# syntax=docker/dockerfile:1.7
# ──────────────────────────────────────────────────────────────────────────────
# Front (HTML + Tailwind + TypeScript) — Node pour COMPILER, nginx pour SERVIR
# ──────────────────────────────────────────────────────────────────────────────

# ── Étape 1 : build — Node, npm, TypeScript, Tailwind… (~400 Mo). Rien de tout ça ne part en prod.
FROM node:25-alpine AS build
WORKDIR /app

COPY package.json package-lock.json ./
RUN --mount=type=cache,target=/root/.npm npm ci

COPY . .
# "npm run build" = vérification des types (tsc) + build Vite (HTML/JS/CSS minifiés dans /app/dist)
RUN npm run build

# ── Étape 2 : runtime — nginx "unprivileged" : tourne en utilisateur non-root (uid 101), port 8080.
FROM nginxinc/nginx-unprivileged:1.30-alpine AS runtime

COPY --chown=nginx:nginx nginx.conf /etc/nginx/conf.d/default.conf
COPY --from=build --chown=nginx:nginx /app/dist /usr/share/nginx/html

# L'image de base tourne déjà en uid 101, mais on le DÉCLARE explicitement :
#  · un lecteur (ou Trivy, règle DS-0002) voit tout de suite que le conteneur n'est pas root ;
#  · un UID numérique permet à Kubernetes de vérifier "runAsNonRoot" (il ne sait pas résoudre un nom).
USER 101:101

EXPOSE 8080

HEALTHCHECK --interval=10s --timeout=3s --start-period=3s --retries=3 \
  CMD wget -qO /dev/null http://127.0.0.1:8080/ || exit 1

# CMD hérité de l'image de base : nginx -g 'daemon off;'
