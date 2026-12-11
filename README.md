# 🐳 Docker Masterclass

**Docker · Dockerfile · Docker Compose · nginx (reverse proxy) · scaling horizontal · Trivy · CI/CD GitHub Actions**

[![CI](https://github.com/<VOTRE-UTILISATEUR>/docker-masterclass/actions/workflows/ci.yml/badge.svg)](https://github.com/<VOTRE-UTILISATEUR>/docker-masterclass/actions/workflows/ci.yml)
![Licence MIT](https://img.shields.io/badge/licence-MIT-blue)
![Docs en français](https://img.shields.io/badge/docs-fran%C3%A7ais-informational)

Un projet **pour apprendre en faisant** : une petite application (HTML + Tailwind CSS + TypeScript, avec une API Node/TypeScript) que l'on conteneurise, que l'on place derrière un reverse proxy nginx, que l'on **multiplie** pour répartir la charge, que l'on **attaque et scanne** pour vérifier sa sécurité, et que l'on livre avec un pipeline **CI/CD**. Chaque brique est expliquée, testée, et les tests peuvent être relancés par n'importe qui.

![Architecture du projet](docs/images/architecture.svg)

## Ce que vous allez apprendre

- **Docker** : conteneur vs VM, images, couches, cache, volumes, réseaux
- **Dockerfile** : multi-stage, utilisateur non-root, healthcheck, bonnes pratiques
- **Docker Compose** : multi-services, réseaux segmentés, durcissement, `--scale`
- **nginx en reverse proxy** : routage, en-têtes de sécurité, rate limiting, tolérance aux pannes
- **Scaling horizontal & load balancing** : DNS dynamique, stratégies de répartition, panne d'une instance
- **Trivy** : CVE, mauvaises configurations, secrets, SBOM, exceptions, intégration CI
- **Sécurité des conteneurs** : défense en profondeur, avec **des tests automatisés**
- **CI/CD GitHub Actions** : portes de qualité, publication sur ghcr.io, chaîne d'approvisionnement sécurisée

## Démarrage rapide

**Prérequis** : Docker avec Compose v2 (`docker compose version`). Node.js n'est *pas* nécessaire pour lancer la stack.

```bash
git clone https://github.com/<VOTRE-UTILISATEUR>/docker-masterclass.git
cd docker-masterclass

docker compose up -d --build --wait     # construit et démarre (2 instances d'API)
```

Ouvrez **http://localhost:8080** et cliquez sur « Envoyer 30 requêtes » : chaque carré coloré est une requête, sa couleur indique le conteneur qui a répondu.

![Aperçu de l'interface](docs/images/apercu-interface.svg)

### Multipliez les instances, sans rien arrêter

```bash
docker compose up -d --scale api=5 --no-recreate --wait    # ou : make scale N=5
```

Patientez ~5 s, relancez une série : **cinq couleurs**. Aucune configuration à changer.

### Testez

```bash
make test-lb            # la charge est-elle répartie ?
make chaos              # on tue une instance : personne ne doit s'en apercevoir
make test-security      # en-têtes, droits, réseau, rate limiting…
make scan               # Trivy : Dockerfile, dépendances, secrets, images
make demo-trivy         # Trivy sur un Dockerfile volontairement mauvais
make help               # toutes les commandes
```

Arrêter : `docker compose down`.

## La documentation

| # | Chapitre | Vous y trouverez |
|---|---|---|
| 01 | [Docker, les fondamentaux](docs/01-docker-fondamentaux.md) | Conteneur vs VM, couches, vocabulaire, aide-mémoire des commandes |
| 02 | [Le Dockerfile](docs/02-dockerfile.md) | Instructions, cache, **multi-stage**, non-root, check-list |
| 03 | [Docker Compose](docs/03-docker-compose.md) | Anatomie, réseaux `internal`, durcissement, healthchecks |
| 04 | [Reverse proxy nginx](docs/04-reverse-proxy-nginx.md) | Config commentée bloc par bloc, en-têtes, rate limiting |
| 05 | [Scaling horizontal & load balancing](docs/05-scaling-horizontal.md) | Stateless, démo, algorithmes, **panne d'une instance** |
| 06 | [Trivy, fonctionnement complet](docs/06-trivy.md) | Installation vérifiée, commandes, options, lecture d'un rapport, exceptions, SBOM, incident de mars 2026 |
| 07 | [Sécurité des conteneurs](docs/07-securite-conteneurs.md) | 5 couches de défense, **mini-tests de sécurité** |
| 08 | [CI/CD avec GitHub Actions](docs/08-cicd-github-actions.md) | Workflows, portes Trivy, SARIF, publication, garde-fous |
| 09 | [Dépannage, glossaire, suite](docs/09-depannage-et-aller-plus-loin.md) | Erreurs fréquentes, glossaire, parcours d'approfondissement |

**Par où commencer ?** Débutant : 01 → 02 → 03 → lancez la démo → 04 → 05. Vous connaissez déjà Docker : 04 → 05 → 06 → 07 → 08.

## Structure du dépôt

```
docker-masterclass/
├── api/                    API Node + TypeScript (zéro dépendance runtime), tests, Dockerfile multi-stage
├── web/                    Front : HTML + Tailwind CSS + TypeScript (Vite), Dockerfile multi-stage, nginx
├── proxy/
│   ├── nginx.conf          Reverse proxy + load balancer + protections (le cœur du projet)
│   └── examples/           Stratégies de répartition (least_conn, ip_hash, weight…)
├── docker-compose.yml      La stack complète, durcie, réseaux segmentés
├── scripts/
│   ├── test-loadbalancing.sh   Vérifie la répartition de charge
│   ├── chaos-test.sh           Tue une instance, vérifie la résilience
│   ├── test-security.sh        Mini-suite de tests de sécurité
│   ├── trivy-scan.sh           Scan Trivy complet (config, fs, images, SBOM)
│   └── demo-trivy.sh           Démo pédagogique de Trivy
├── examples/vulnerable/    Dockerfile VOLONTAIREMENT mauvais (cible de démo, ne pas imiter)
├── trivy.yaml · .trivyignore   Politique Trivy partagée local/CI
├── .github/
│   ├── workflows/ci.yml        CI : types, tests, Trivy, images, intégration
│   ├── workflows/release.yml   Publication sur ghcr.io (après la porte Trivy)
│   └── dependabot.yml          Mises à jour automatiques, avec délai de 7 jours
├── docs/                   Documentation (9 chapitres) + images/ (10 schémas SVG)
└── Makefile                Raccourcis : make up, scale, test, scan…
```

## Ce qui est vérifié (et comment)

Les composants ont été validés par exécution réelle lorsque c'était possible : tests unitaires de l'API, builds TypeScript, **vrai nginx** testé avec un DNS simulé (répartition, 429, en-têtes, panne d'une instance), `docker compose config` (vrai moteur Compose), **Trivy 0.70.0** sur les Dockerfile et les secrets, `actionlint` sur les workflows. Le détail honnête de ce qui a été exécuté — et de ce qui ne l'a pas pu être (builds Docker, tests *conteneurs*, scans de CVE d'images) — est dans [le chapitre 5.7](docs/05-scaling-horizontal.md#57-ce-qui-a-été-vérifié-et-comment). Le job `integration` de la CI exécute le reste à chaque changement.

## ⚠️ Avant de l'utiliser en production

C'est un **laboratoire pédagogique** : il écoute en HTTP, sans authentification, sans base de données. Lisez [7.4](docs/07-securite-conteneurs.md#74-ce-que-cette-suite-ne-couvre-pas-et-quil-faut-quand-même-faire) : HTTPS, gestion des secrets, supervision, durcissement de l'hôte restent à votre charge.

## Personnaliser avant de publier

1. Remplacez `<VOTRE-UTILISATEUR>` dans ce README, et `<VOTRE NOM>` dans `LICENSE`.
2. Poussez sur GitHub : la CI démarre toute seule (voir [8.6](docs/08-cicd-github-actions.md#86-mise-en-route-sur-votre-dépôt)).
3. Activez la protection de la branche `main` pour que la CI soit une vraie porte de qualité.

## Licence

[MIT](LICENSE) — utilisez, modifiez, partagez. Si ce projet vous a aidé, une ⭐ fait plaisir.
