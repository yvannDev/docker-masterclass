# 06 · Trivy : analyser la sécurité de vos conteneurs

> **Objectif** : comprendre comment fonctionne Trivy, l'installer **de façon sûre**, l'utiliser sur les images, les fichiers et les Dockerfile, lire un rapport, gérer les exceptions, et l'intégrer à la CI.

## 6.1 Qu'est-ce que Trivy ?

**Trivy** (Aqua Security, open source) est un scanner de sécurité tout-en-un. Il répond à quatre questions :

| Question | Scanner | Exemple de détection |
|---|---|---|
| Mes **dépendances et paquets système** contiennent-ils des failles connues ? | `vuln` | `lodash 4.17.20` est touché par CVE-2021-23337 |
| Ma **configuration** est-elle dangereuse ? | `misconfig` | Dockerfile sans `USER` (tourne en root) |
| Ai-je laissé un **secret** quelque part ? | `secret` | Clé AWS, jeton GitHub, clé privée dans un fichier ou une couche d'image |
| Mes dépendances ont-elles des **licences** problématiques ? | `license` | Licence GPL dans un produit propriétaire |

Et sur **quoi** ? Image de conteneur, dossier local, dépôt Git, fichiers d'infrastructure (Dockerfile, Kubernetes, Terraform, Helm, CloudFormation…), cluster Kubernetes, SBOM.

## 6.2 Comment ça marche

![Fonctionnement de Trivy](images/trivy-fonctionnement.svg)

### Les vulnérabilités (CVE)

1. **Inventaire.** Trivy lit l'image *couche par couche* et dresse la liste de ce qu'elle contient : paquets du système (`apk`, `dpkg`, `rpm`) et paquets des langages (il repère `package-lock.json`, `requirements.txt`, `go.mod`, `pom.xml`… même au fond d'une image, et les fichiers binaires Go/Rust qui embarquent leurs dépendances).
2. **Correspondance.** Il compare chaque *(paquet, version)* à sa **base de vulnérabilités** (`trivy-db`), compilée à partir de sources comme le NVD, les avis de sécurité des distributions (Alpine, Debian, Ubuntu, Red Hat…) et la GitHub Advisory Database. Cette base est téléchargée automatiquement, mise en cache localement, et republiée régulièrement (environ toutes les 6 heures). **C'est pourquoi un scan qui était propre hier peut ne plus l'être aujourd'hui, sans qu'une seule ligne de code n'ait changé.**
3. **Rapport.** Pour chaque correspondance : l'identifiant (CVE-…), la sévérité, la version installée, la **version corrigée** s'il y en a une.

Trivy ne *télécharge ni n'exécute* votre image : il lit son contenu. Un scan est rapide (secondes) et ne nécessite pas de démon Docker si on lui passe une archive (`--input`).

### Les mauvaises configurations

Trivy évalue vos fichiers d'infrastructure avec des **règles écrites en Rego** (le langage d'Open Policy Agent), regroupées dans un lot de « checks » embarqué dans le binaire et mis à jour automatiquement. Chaque règle a un identifiant : `DS-0002` pour Dockerfile, `KSV-…` pour Kubernetes, `AVD-AWS-…` pour le cloud.

### Les secrets

Des expressions régulières et des mots-clés (formats de clés AWS, GCP, jetons GitHub/GitLab/Slack, clés privées PEM…) appliqués au contenu des fichiers — y compris à ceux **enfouis dans les couches** d'une image.

## 6.3 Installation (de façon sûre)

Un outil de sécurité s'exécute avec beaucoup de confiance sur votre machine ou votre CI : **l'installer avec rigueur n'est pas optionnel** (voir l'incident de mars 2026 en 6.12).

### Option A — Binaire téléchargé, vérifié (recommandé hors Homebrew/apt)

```bash
V=0.70.0   # une version précise, jamais "latest"
BASE="https://github.com/aquasecurity/trivy/releases/download/v${V}"
curl -fsSLO "${BASE}/trivy_${V}_Linux-64bit.tar.gz"
curl -fsSLO "${BASE}/trivy_${V}_checksums.txt"
curl -fsSLO "${BASE}/trivy_${V}_Linux-64bit.tar.gz.sigstore.json"

# 1) INTÉGRITÉ : l'empreinte SHA-256 du fichier correspond à la liste publiée
grep "trivy_${V}_Linux-64bit.tar.gz" "trivy_${V}_checksums.txt" | sha256sum -c -

# 2) AUTHENTICITÉ : la signature Sigstore prouve que le fichier a été produit par le workflow officiel
cosign verify-blob \
  --certificate-identity-regexp 'https://github\.com/aquasecurity/' \
  --certificate-oidc-issuer 'https://token.actions.githubusercontent.com' \
  --bundle "trivy_${V}_Linux-64bit.tar.gz.sigstore.json" \
  "trivy_${V}_Linux-64bit.tar.gz"

tar xzf "trivy_${V}_Linux-64bit.tar.gz" trivy
sudo install -m 0755 trivy /usr/local/bin/trivy
trivy --version
```

> 🔎 **Pourquoi deux vérifications ?** Un fichier de checksums publié *au même endroit* que le binaire prouve que le téléchargement n'a pas été corrompu, **pas** qu'il est authentique : quelqu'un qui contrôle la release contrôle aussi le fichier de checksums. Seule la **signature**, liée à l'identité du workflow GitHub qui l'a produite, est une vraie preuve. C'est la procédure recommandée par l'avis officiel de l'incident de mars 2026 (6.12).
>
> **Ce qui a été fait pour ce chapitre, en toute transparence** : le checksum a été vérifié (identique, `Version: 0.70.0`). La vérification de signature, elle, **n'a pas pu être menée à terme** depuis l'environnement de rédaction (pas d'accès au dépôt de confiance TUF de Sigstore). L'inspection hors-ligne du bundle montre un certificat émis pour le workflow `aquasecurity/trivy/.github/workflows/reusable-release.yaml@refs/tags/v0.70.0`, daté du 17 avril 2026 (donc postérieur à l'incident) : c'est cohérent, mais **ce n'est pas une preuve**. Faites la vérification complète chez vous.

> 🔒 Évitez `curl … | sh` : vous exécutez du code sans l'avoir vérifié. Si vous le faites, épinglez la version et lisez le script.

### Option B — Gestionnaire de paquets

```bash
brew install trivy                      # macOS / Linux (Homebrew : la formule officielle compile depuis les sources)
# Debian/Ubuntu, RHEL/Fedora : dépôts apt/rpm officiels, voir la documentation de Trivy
```

### Option C — Conteneur (aucune installation)

```bash
docker run --rm -v trivy-cache:/root/.cache/ -v "$PWD":/work -w /work \
  aquasec/trivy:0.70.0 fs .
```

Notre `scripts/trivy-scan.sh` utilise cette option automatiquement si `trivy` n'est pas installé. Pour un scan d'**image**, on évite de monter le socket Docker (`/var/run/docker.sock`, équivalent d'un accès root à l'hôte) : on exporte l'image dans une archive (`docker save -o img.tar …`) puis `trivy image --input img.tar`.

> ℹ️ Un tag Docker est **mutable** : pour un durcissement maximal, épinglez le **digest** (`aquasec/trivy@sha256:…`).

### Option D — GitHub Actions

Voir [chapitre 8](08-cicd-github-actions.md) : action **épinglée par SHA de commit**.

## 6.4 Exemple réel : un Dockerfile bourré d'erreurs

Le dépôt contient [`examples/vulnerable/Dockerfile`](../examples/vulnerable/Dockerfile), écrit pour cumuler les mauvaises pratiques :

```dockerfile
FROM node:latest
ENV DB_PASSWORD=SuperSecret123
ADD . /app
WORKDIR /app
RUN apt-get update && apt-get install -y curl wget vim netcat
RUN npm install
EXPOSE 22 3000
CMD npm start
```

On le scanne (ce scanner n'a besoin d'aucune base de CVE : il ne lit que le fichier) :

```console
$ trivy config examples/vulnerable
```

Résultat **réel** (Trivy 0.70.0) :

| Règle | Sévérité | Problème détecté | Correctif |
|---|---|---|---|
| `DS-0031` | **CRITICAL** | Secret passé via `ENV` / `ARG` | Retirer le secret de l'image ; l'injecter à l'exécution (secrets Compose, variable de la CI) |
| `DS-0002` | **HIGH** | L'image s'exécute en `root` | Ajouter `USER 1000` (ou un UID non-root) |
| `DS-0029` | **HIGH** | `apt-get install` sans `--no-install-recommends` | Ajouter l'option (moins de paquets inutiles) |
| `DS-0001` | MEDIUM | Tag `:latest` | Épingler une version précise |
| `DS-0004` | MEDIUM | Port 22 exposé | Supprimer (aucune raison de faire du SSH dans un conteneur) |
| `DS-0005` | LOW | `ADD` au lieu de `COPY` | Utiliser `COPY` |
| `DS-0026` | LOW | Pas de `HEALTHCHECK` | Ajouter un `HEALTHCHECK` |

`Tests: 27 (SUCCESSES: 20, FAILURES: 7)` — 7 échecs, dont **1 CRITICAL**.

Et nos Dockerfile durcis ?

```console
$ trivy config api web
api/Dockerfile (dockerfile)   Tests: 27 (SUCCESSES: 27, FAILURES: 0)
web/Dockerfile (dockerfile)   Tests: 27 (SUCCESSES: 27, FAILURES: 0)
```

### Une anecdote qui vaut un cours

Lors de la rédaction de ce projet, Trivy a **signalé un défaut dans notre propre `web/Dockerfile`** : règle `DS-0002` (HIGH), « image user should not be root ». Pourtant l'image de base (`nginx-unprivileged`) tourne bien en non-root… *mais* le Dockerfile ne le **disait** nulle part : l'utilisateur était hérité de l'image de base, invisible pour Trivy comme pour un relecteur. Correctif : une ligne explicite.

```dockerfile
USER 101:101
```

Deux leçons : (1) **ce qui n'est pas explicite n'est pas vérifiable** ; (2) un UID *numérique* permet à Kubernetes de vérifier `runAsNonRoot` (il ne sait pas résoudre le nom `nginx`). Le scanner a fait son travail, y compris sur le code de l'auteur du tutoriel.

## 6.5 Les commandes

| Commande | Cible | Exemple |
|---|---|---|
| `trivy image` | Une image de conteneur | `trivy image docker-masterclass/api:local` |
| `trivy fs` | Un dossier local (dépendances, secrets, IaC) | `trivy fs .` |
| `trivy repo` | Un dépôt Git distant | `trivy repo https://github.com/user/projet` |
| `trivy config` | Fichiers d'infrastructure uniquement | `trivy config .` |
| `trivy rootfs` | Un système de fichiers racine (hôte, conteneur monté) | `trivy rootfs /` |
| `trivy sbom` | Un SBOM existant (CycloneDX/SPDX) | `trivy sbom api.cdx.json` |
| `trivy k8s` | Un cluster Kubernetes | `trivy k8s --report summary cluster` |
| `trivy vm` | Une image de machine virtuelle | `trivy vm disque.vmdk` |
| `trivy clean` | Vider les caches | `trivy clean --all` |

### Scanner une image

```bash
docker compose build

# Depuis le démon Docker local (nécessite l'accès au démon) :
trivy image docker-masterclass/api:local

# Ou depuis une archive (aucun accès au démon requis, idéal dans un conteneur Trivy) :
docker save docker-masterclass/api:local -o api.tar
trivy image --input api.tar

# Ne montrer que le grave ET ce qui a un correctif :
trivy image --severity HIGH,CRITICAL --ignore-unfixed docker-masterclass/api:local

# Plusieurs scanners à la fois :
trivy image --scanners vuln,secret,misconfig docker-masterclass/api:local
```

### Scanner le projet

```bash
trivy fs .                              # dépendances (package-lock.json), secrets, Dockerfile
trivy fs --scanners secret .            # uniquement les secrets
trivy config .                          # uniquement les fichiers d'infrastructure
```

### Tout d'un coup avec nos scripts

```bash
make scan                      # = ./scripts/trivy-scan.sh : config + fs + 3 images + SBOM, rapport sans échec
EXIT_CODE=1 make scan          # même chose, mais échoue si HIGH/CRITICAL (comportement de la CI)
make demo-trivy                # démo pédagogique : mauvais Dockerfile, faux secrets, vieille image
```

## 6.6 Les options qui comptent

| Option | Rôle |
|---|---|
| `--severity UNKNOWN,LOW,MEDIUM,HIGH,CRITICAL` | Filtre par gravité. |
| `--exit-code 1` | Code de retour **non nul** si au moins un résultat correspond aux filtres → **fait échouer la CI**. Par défaut : toujours `0`. |
| `--ignore-unfixed` | Ignore les CVE **sans correctif** disponible. Réduit le bruit : on ne bloque pas une équipe sur ce qu'elle ne peut pas corriger. |
| `--scanners vuln,misconfig,secret,license` | Choisit les scanners actifs. |
| `--pkg-types os,library` | Limite aux paquets système ou aux bibliothèques applicatives. |
| `--format table\|json\|sarif\|cyclonedx\|spdx\|spdx-json\|template` | Format de sortie. |
| `--output fichier` | Écrit dans un fichier plutôt qu'à l'écran. |
| `--skip-dirs d1,d2` / `--skip-files f1` | Exclut des chemins du scan. |
| `--ignorefile .trivyignore` | Fichier d'exceptions (6.8). |
| `--input archive.tar` | Scanne une archive `docker save`. |
| `--list-all-pkgs` | Liste tous les paquets, même sans vulnérabilité (utile avec `json`). |
| `--cache-dir` / `--timeout` | Emplacement du cache ; durée maximale du scan. |
| `--skip-db-update` / `--offline-scan` | Environnements sans accès réseau (la base doit être déjà présente). |
| `--db-repository <registre>` | Source alternative de la base. Utile quand le registre par défaut applique une limitation de débit (erreur `TOOMANYREQUESTS`) : des miroirs existent (ex. `public.ecr.aws/aquasecurity/trivy-db:2`). |
| `--vex <fichier>` | Applique des déclarations VEX (6.8). |
| `--config trivy.yaml` | Fichier de configuration (6.9). |

Toute option existe aussi en **variable d'environnement** `TRIVY_…` (ex. `TRIVY_SEVERITY=HIGH,CRITICAL`), pratique en CI.

## 6.7 Lire un rapport

Exemple de **format** d'un rapport de vulnérabilités (valeurs illustratives, mais la CVE citée est réelle) :

```
api/package-lock.json (npm)
===========================
Total: 1 (HIGH: 1)

┌─────────┬────────────────┬──────────┬────────┬───────────────────┬───────────────┬───────────────────────────────┐
│ Library │ Vulnerability  │ Severity │ Status │ Installed Version │ Fixed Version │ Title                         │
├─────────┼────────────────┼──────────┼────────┼───────────────────┼───────────────┼───────────────────────────────┤
│ lodash  │ CVE-2021-23337 │ HIGH     │ fixed  │ 4.17.20           │ 4.17.21       │ Command injection via template│
└─────────┴────────────────┴──────────┴────────┴───────────────────┴───────────────┴───────────────────────────────┘
```

| Colonne | Signification |
|---|---|
| **Library** | Le paquet concerné. |
| **Vulnerability** | Identifiant (CVE, GHSA…). Tapez-le dans un moteur de recherche ou sur avd.aquasec.com pour le détail. |
| **Severity** | CRITICAL > HIGH > MEDIUM > LOW > UNKNOWN. Issue du score **CVSS** et/ou de l'évaluation de la distribution. |
| **Status** | `fixed` : un correctif existe · `affected` : vulnérable, pas de correctif connu · `will_not_fix` : l'éditeur ne corrigera pas · `fix_deferred` : correctif reporté · `end_of_life` : version plus supportée · `under_investigation`, `not_affected`, `unknown`. |
| **Installed / Fixed Version** | Où vous en êtes / la version à viser. |

### Que faire d'une alerte ? L'arbre de décision

1. **Un correctif existe (`fixed`)** → mettez à jour : la dépendance (`npm update lodash`, ou `npm audit fix`), ou **l'image de base** (`FROM node:24-alpine` → reconstruire avec `--pull` récupère souvent des correctifs système), puis re-scannez.
2. **Pas de correctif (`affected`, `will_not_fix`)** → évaluez le risque réel : le code vulnérable est-il appelé ? Peut-on retirer le paquet (cf. notre `rm -rf npm yarn`) ? Existe-t-il une image de base alternative (Alpine ⇄ Debian slim ⇄ distroless) sans ce paquet ? À défaut, **documentez** et acceptez temporairement (6.8).
3. **Ce n'est pas exploitable chez vous** → exception **motivée et datée**, jamais un silence définitif.

> ⚖️ **La sévérité n'est pas le risque.** Une CVE « CRITICAL » dans un outil de build absent de l'image finale n'a aucune importance ; une « MEDIUM » dans le parseur qui reçoit les requêtes de vos utilisateurs peut être urgente. Le *multi-stage* (chapitre 2) fait disparaître d'emblée une grande partie du bruit.

## 6.8 Exceptions : faux positifs et risques acceptés

### `.trivyignore`

```
# <ID> [exp:AAAA-MM-JJ]   # justification
CVE-2099-12345 exp:2027-03-31   # le code vulnérable n'est pas appelé (ticket #42)
```

Toujours : **une raison** et **une date d'expiration** (`exp:`). Passé cette date, la CVE réapparaît : l'exception ne devient pas un oubli. Dans ce dépôt, `.trivyignore` est **vide à dessein**.

### VEX (*Vulnerability Exploitability eXchange*)

Format standard (OpenVEX, CycloneDX VEX, CSAF) qui permet à un éditeur de déclarer « telle CVE **n'affecte pas** mon produit, voici pourquoi ». Trivy peut l'appliquer (`--vex`). C'est la façon moderne et partageable de traiter les faux positifs, en particulier pour les images que d'autres consomment.

### Politique en Rego

`--ignore-policy fichier.rego` permet d'exprimer des règles d'ignorance complexes (par sévérité, par paquet, par chemin…).

## 6.9 Le fichier `trivy.yaml`

Plutôt que de répéter dix options partout, on les range dans un fichier que Trivy charge automatiquement quand il s'appelle `trivy.yaml` à la racine (on l'a constaté : `Loaded file_path="trivy.yaml"`).

```yaml
format: table
severity:
  - HIGH
  - CRITICAL
scan:
  scanners: [vuln, secret, misconfig]
  skip-dirs: [node_modules, reports, examples]
vulnerability:
  ignore-unfixed: true
```

L'ordre de priorité : **option de ligne de commande > variable `TRIVY_*` > fichier de configuration > valeur par défaut**. La CI et le poste local partagent ainsi la même politique.

## 6.10 SBOM : l'inventaire de ce que vous livrez

Un **SBOM** (*Software Bill of Materials*) est la « liste d'ingrédients » exacte d'une image : tous les paquets, avec leurs versions. Quand une nouvelle faille est annoncée (comme Log4Shell), on peut répondre en minutes à *« est-ce que j'en ai ? et où ? »* sans rescanner le monde.

```bash
trivy image --format cyclonedx --output api.sbom.cdx.json --input api.tar    # génère
trivy sbom api.sbom.cdx.json                                                  # scanne un SBOM existant
```

Formats : **CycloneDX** et **SPDX**. Dans le workflow de release, `docker/build-push-action` attache aussi un SBOM et une attestation de provenance à l'image publiée.

## 6.11 Dans la CI

Le principe de la **porte de qualité** : Trivy renvoie un code de sortie non nul → l'étape échoue → le pipeline s'arrête → *rien n'est publié*. Détail, avec les rapports SARIF affichés dans l'onglet *Security* de GitHub : [chapitre 8](08-cicd-github-actions.md).

## 6.12 Leçon d'actualité : quand le scanner devient la cible (mars 2026)

> ℹ️ Faits tels que rapportés par l'avis officiel **GHSA-69fq-xp46-6x23** et la fiche **CVE-2026-33634** (consultez-les pour la version à jour, l'enquête étant susceptible d'évoluer).

Le **19 mars 2026**, un attaquant disposant d'identifiants compromis a publié une version malveillante de Trivy (**v0.69.4**), réécrit **76 des 77 tags** de l'action `aquasecurity/trivy-action` et les 7 tags de `aquasecurity/setup-trivy` pour qu'ils pointent vers du code volant des secrets. Quelques jours plus tard, des images Docker Hub malveillantes (0.69.5 et 0.69.6) ont aussi été publiées. Il ne s'agissait **pas** d'une faille du moteur d'analyse : c'était une attaque sur la **chaîne de distribution** de l'outil. Toute CI qui référençait ces actions **par tag** a pu exécuter le code de l'attaquant avec accès à ses secrets.

L'ironie est instructive : un outil de sécurité, par nature, s'exécute avec de larges accès. **C'est aussi une dépendance, et elle se protège comme les autres.**

Ce qui protège (et que ce projet applique) :

| Mesure | Pourquoi | Où dans le projet |
|---|---|---|
| **Épingler les actions par SHA de commit complet** | Un tag Git peut être réécrit ; un SHA est immuable. | Tous les `uses:` des workflows (`…@9c091bb2… # v7.0.0`) |
| Vérifier les **checksums** des binaires | Détecte un binaire altéré. | Chapitre 6.3, option A |
| **Permissions minimales** du `GITHUB_TOKEN` | Un code malveillant ne peut pas faire plus que ce que le jeton autorise. | `permissions: contents: read` par défaut |
| `persist-credentials: false` | Le jeton ne reste pas sur le disque du runner après le checkout. | Étapes `actions/checkout` |
| **Délai avant adoption** d'une nouvelle version | Les compromissions sont en général détectées en heures ou jours. | `cooldown: default-days: 7` dans Dependabot |
| Ne pas exposer de secrets aux jobs qui n'en ont pas besoin | Rien à voler. | Seuls `release` (jeton de publication) et les jobs SARIF ont des droits d'écriture |
| Épingler le **digest** des images d'outils | Un tag Docker est réécrivable aussi. | Conseil pour `aquasec/trivy` |

> ⚠️ **Nuance importante (tirée de l'avis).** Épingler par SHA ne protège que si ce SHA est **sain et récent**. Une version de `trivy-action` épinglée sur un commit *antérieur au 9 avril 2025* restait sûre en elle-même, mais appelait `setup-trivy` **sans l'épingler** : elle récupérait donc la version malveillante. Épingler, c'est donc *épingler un commit vérifié*, pas n'importe lequel. À l'inverse, l'avis indique comme **non affectés** : les images référencées **par digest**, les binaires compilés depuis les sources, et la formule Homebrew officielle (qui compile depuis les sources). Versions saines indiquées : Trivy v0.69.2 / v0.69.3 (puis les versions publiées après la remédiation), `trivy-action` v0.35.0, `setup-trivy` v0.2.6. L'usage de `version: latest` pendant la fenêtre d'exposition était, lui aussi, à risque.
>
> **Dans ce projet** : `trivy-action` **v0.36.0** (publiée après la remédiation), épinglée par son SHA complet ; Trivy **0.70.0** pour les scripts.

Si vous avez utilisé ces actions par tag durant la période concernée, suivez les recommandations de l'avis officiel : vérifier les journaux d'exécution, **faire tourner (rotation) tous les secrets** accessibles à ces pipelines, et rechercher les traces décrites dans l'avis.

## 6.13 Les limites de Trivy (et la bonne attitude)

Trivy **ne remplace pas** une démarche de sécurité, il en est une brique. Il ne détecte pas :

- les **failles dans votre propre code** (injection SQL, contrôle d'accès cassé) → revue de code, SAST (CodeQL, Semgrep), tests ;
- les **failles inconnues** (0-day) ou pas encore dans la base ;
- ce qui se passe **à l'exécution** (comportement suspect) → outils de détection runtime (Falco…) ;
- l'exploitabilité réelle d'une CVE dans *votre* contexte (d'où le travail de tri).

Bonnes pratiques :

1. **Scannez à plusieurs moments** : sur le poste (retour rapide), en CI à chaque PR (porte de qualité), **et** de façon récurrente sur ce qui est déjà déployé (nouvelles CVE chaque jour — c'est le `cron` du workflow).
2. **Commencez par `HIGH,CRITICAL --ignore-unfixed`** pour ne pas noyer l'équipe, puis resserrez progressivement.
3. **Réduisez à la source** : base minimale + multi-stage éliminent plus de CVE que n'importe quel tri.
4. **Reconstruisez régulièrement** (`--pull`) : les correctifs arrivent par les images de base.
5. **Traitez les exceptions comme de la dette** : motif + date d'expiration.

## 6.14 Exercices

1. Lancez `make demo-trivy`. Corrigez mentalement chaque ligne de `examples/vulnerable/Dockerfile` selon le tableau 6.4.
2. Ajoutez volontairement `ENV API_KEY=abc123` dans `api/Dockerfile` : relancez `trivy config api`. Que se passe-t-il ? Annulez.
3. Créez un fichier `test.env` contenant un faux jeton `ghp_` suivi de 36 caractères alphanumériques : `trivy fs --scanners secret .` le trouve-t-il ? Supprimez-le.
4. Remplacez `FROM node:24-alpine` par une très vieille version dans `api/Dockerfile` et lancez `make scan` : comparez le nombre de CVE.
5. Dans `.github/workflows/ci.yml`, trouvez les deux étapes Trivy de chaque job : pourquoi y en a-t-il une qui ne bloque pas et une qui bloque ?

➡️ Suite : [07 · Sécurité des conteneurs](07-securite-conteneurs.md)
