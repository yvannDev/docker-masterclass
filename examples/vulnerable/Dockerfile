# ⚠️  DOCKERFILE VOLONTAIREMENT MAUVAIS — ne jamais s'en inspirer.
# Il sert uniquement de cible pédagogique à Trivy (voir scripts/demo-trivy.sh et docs/06-trivy.md).

FROM node:latest
# ^ tag flottant : build non reproductible + image énorme et chargée de CVE (Trivy/Hadolint le signalent)

ENV DB_PASSWORD=SuperSecret123
# ^ un secret dans l'image : visible par quiconque fait `docker history`

ADD . /app
# ^ ADD au lieu de COPY (comportements implicites : décompression, URL distantes)

WORKDIR /app
RUN apt-get update && apt-get install -y curl wget vim netcat
# ^ des outils d'attaque installés "au cas où" + cache apt jamais nettoyé + aucune version épinglée

RUN npm install
# ^ pas de lockfile (npm ci), devDependencies incluses, tout tourne en root

EXPOSE 22 3000
# ^ port SSH exposé sans raison

# Aucune instruction USER      → le processus tourne en root
# Aucune instruction HEALTHCHECK → Docker ne sait pas si l'app est vivante
CMD npm start
# ^ forme "shell" : node n'est pas PID 1, il ne reçoit pas SIGTERM (arrêt brutal après 10 s)
