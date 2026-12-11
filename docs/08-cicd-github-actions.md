# 08 · CI/CD avec GitHub Actions

> **Objectif** : automatiser vérification, scan, tests et publication, de façon **sûre**. À chaque changement, la machine fait ce qu'un humain oublierait.

![Pipeline CI/CD](images/pipeline-cicd.svg)

## 8.1 CI, CD : de quoi parle-t-on ?

- **CI (intégration continue)** : à chaque *push* ou *pull request*, on construit, teste et analyse automatiquement. On découvre les problèmes en minutes, pas en production.
- **CD (livraison/déploiement continu)** : on publie (et éventuellement déploie) automatiquement ce qui a passé la CI. Ici, la publication des images sur `ghcr.io` quand on pousse un tag de version.

## 8.2 Le vocabulaire de GitHub Actions

| Terme | Sens |
|---|---|
| **Workflow** | Un fichier YAML dans `.github/workflows/`. |
| **Événement (`on:`)** | Ce qui le déclenche : `push`, `pull_request`, `schedule` (cron), tag, manuel (`workflow_dispatch`)… |
| **Job** | Un groupe d'étapes exécuté sur une machine (*runner*). Les jobs tournent **en parallèle** par défaut ; `needs:` crée des dépendances. |
| **Step** | Une commande (`run:`) ou une action réutilisable (`uses:`). |
| **Action** | Brique réutilisable écrite par d'autres (`actions/checkout`, `docker/build-push-action`, `aquasecurity/trivy-action`…). |
| **Matrix** | Lance le même job avec plusieurs valeurs (ici `api` et `web`). |
| **Runner** | La machine virtuelle (ici `ubuntu-24.04`) fournie par GitHub. |
| **Secret / `GITHUB_TOKEN`** | Valeurs confidentielles ; le `GITHUB_TOKEN` est un jeton temporaire généré à chaque exécution. |

## 8.3 Nos deux workflows

### `ci.yml` — à chaque push sur `main`, chaque PR, et **chaque lundi**

| Job | Ce qu'il fait | Échoue si… |
|---|---|---|
| `typescript` (×2 : api, web) | `npm ci` → type-check → tests (api) → build | une erreur de type, un test rouge, un build cassé |
| `trivy-repo` | `trivy fs` : CVE npm + secrets + Dockerfile → rapport SARIF → puis porte de qualité | un secret, ou un HIGH/CRITICAL |
| `images` (×2) | Build Docker → `trivy image` → rapport SARIF → porte de qualité | un HIGH/CRITICAL **corrigeable** dans l'image |
| `integration` | `docker compose up --scale api=3` → test de répartition → test de panne → tests de sécurité | un de ces scripts retourne ≠ 0 |

Le déclencheur **`schedule`** (lundi 03:17 UTC) est essentiel : de nouvelles CVE sortent chaque jour. Une image saine vendredi peut ne plus l'être lundi **sans qu'un seul commit n'ait eu lieu**. Sans rescan planifié, vous ne le sauriez pas.

### `release.yml` — quand on pousse un tag `vX.Y.Z`

```bash
git tag v1.0.0
git push origin v1.0.0
```

Pour chaque image (`api`, `web`) :

1. **Build local**, sans publier.
2. **Porte Trivy** : s'il reste un HIGH/CRITICAL corrigeable, le job s'arrête ici. **Rien n'est publié.**
3. **Build + push** sur `ghcr.io/<utilisateur>/<repo>/api` (et `/web`), avec les tags `1.0.0`, `1.0`, `sha-…`, une attestation de **provenance** et un **SBOM** attachés. Le second build réutilise le cache du premier : quasi instantané.

## 8.4 Deux étapes Trivy par job : pourquoi ?

```yaml
- name: Trivy fs (rapport SARIF, ne bloque pas)     # exit-code par défaut : 0
  with: { format: sarif, output: trivy-fs.sarif, … }

- name: Publier le rapport dans l'onglet Security   # if: always()
  uses: github/codeql-action/upload-sarif@…

- name: Trivy fs (porte de qualité, échoue si HIGH/CRITICAL)
  with: { format: table, exit-code: "1" }
```

- La **première** produit un rapport **SARIF** (format standard) qui est envoyé dans l'onglet **Security → Code scanning** du dépôt : alertes cliquables, suivies dans le temps. Elle ne bloque jamais, pour que le rapport soit *toujours* publié.
- La **seconde** est la **porte** : format lisible dans les logs, `exit-code: 1`. C'est elle qui rend le job rouge.

> ℹ️ L'onglet *Code scanning* est gratuit pour les dépôts **publics**. Pour un dépôt privé, il demande GitHub Advanced Security : sinon, supprimez les étapes `upload-sarif` (les portes de qualité continueront de fonctionner).

## 8.5 Les garde-fous de sécurité des workflows

Le pipeline **a accès à vos secrets et à votre dépôt** : c'est une cible de choix (cf. [incident de mars 2026](06-trivy.md#612-leçon-dactualité--quand-le-scanner-devient-la-cible-mars-2026)). Ce qui est en place :

### 1. Actions épinglées par SHA complet

```yaml
- uses: actions/checkout@9c091bb21b7c1c1d1991bb908d89e4e9dddfe3e0 # v7.0.0
```

Un tag (`@v7`) est un pointeur **modifiable** : si le compte du mainteneur est piraté, le tag peut être redirigé vers du code malveillant que **votre** pipeline exécutera au prochain run. Un SHA de commit est **immuable**. Le commentaire `# v7.0.0` garde la lisibilité, et Dependabot sait mettre à jour SHA **et** commentaire.

> ⚠️ Un SHA doit être **vérifié**, pas copié au hasard : prenez-le sur la page de la release officielle de l'action, et préférez un commit **récent** (cf. nuance de l'avis).

### 2. Permissions minimales

```yaml
permissions:
  contents: read          # par défaut pour TOUT le workflow
…
jobs:
  trivy-repo:
    permissions:
      contents: read
      security-events: write   # seulement ici : envoyer le SARIF
```

Par défaut le `GITHUB_TOKEN` peut parfois beaucoup. On commence à **zéro** et chaque job demande exactement ce dont il a besoin. Seul `release` a `packages: write`.

### 3. `persist-credentials: false`

L'action `checkout` laisse par défaut le jeton dans la configuration Git du runner : tout code qui s'exécute ensuite peut le lire. On le désactive.

### 4. Pas d'injection par les entrées non fiables

On n'interpole **jamais** `${{ github.event.pull_request.title }}` (ou une branche, un message de commit…) directement dans un `run:` : un attaquant pourrait y glisser une commande. Ici, les `${{ }}` dans les scripts ne portent que des valeurs de matrice que nous contrôlons. Et on n'utilise pas `pull_request_target`, qui donnerait des droits d'écriture à du code venant d'un fork.

### 5. Délai avant adoption (Dependabot)

```yaml
cooldown: { default-days: 7 }
```

Dependabot attend 7 jours après la sortie d'une version avant de la proposer : les compromissions de la chaîne d'approvisionnement sont souvent détectées en heures ou en jours.

### 6. Concurrence

```yaml
concurrency:
  group: ci-${{ github.ref }}
  cancel-in-progress: true
```

Un nouveau push sur la même branche annule le run précédent : économie de minutes et de bruit.

## 8.6 Mise en route sur votre dépôt

1. **Créez le dépôt** sur GitHub, puis poussez le code :
   ```bash
   git init && git add . && git commit -m "feat: docker masterclass"
   git branch -M main
   git remote add origin git@github.com:<vous>/docker-masterclass.git
   git push -u origin main
   ```
2. **Actions** : activées par défaut. Onglet *Actions* → le workflow CI se lance.
3. **Paquets** : pour que `release.yml` pousse sur `ghcr.io`, rien à configurer (le `GITHUB_TOKEN` suffit). Après la première publication, réglez la visibilité du paquet (public/privé) dans *Packages*.
4. **Protégez `main`** (*Settings → Branches → Add rule*) : exiger que les jobs `typescript`, `trivy-repo`, `images`, `integration` soient verts avant de fusionner une PR. C'est ce qui transforme la CI en **vraie** porte de qualité.
5. **Dependabot** : `dependabot.yml` est déjà là, activez *Dependabot alerts* dans *Settings → Code security*.
6. **Tirez les badges** : ajoutez en haut du README
   ```markdown
   [![CI](https://github.com/<vous>/docker-masterclass/actions/workflows/ci.yml/badge.svg)](https://github.com/<vous>/docker-masterclass/actions/workflows/ci.yml)
   ```

## 8.7 Déboguer un workflow

| Symptôme | Piste |
|---|---|
| Le job `images` échoue sur Trivy | Lisez le tableau dans les logs : mettez à jour la dépendance ou reconstruisez l'image de base ; sinon exception **datée** dans `.trivyignore`. |
| `Resource not accessible by integration` à l'envoi du SARIF | PR depuis un fork (jeton en lecture seule) ou `security-events: write` manquant. Les étapes sont déjà protégées pour les forks. |
| `TOOMANYREQUESTS` lors du téléchargement de la base Trivy | Limitation de débit du registre : utilisez un miroir de la base (`--db-repository`), ou laissez l'action mettre la base en cache. |
| `integration` : port 8080 déjà pris | Un autre service du runner/de votre machine : changez `PROXY_PORT` (`.env`). |
| Le test de répartition voit 2 instances au lieu de 3 | Cache DNS de nginx (5 s) : le script réessaie ; augmentez la pause avant le test si besoin. |
| Un workflow ne se lance pas | Erreur de syntaxe YAML : validez avec `actionlint` (utilisé pour ce projet). |

## 8.8 Aller plus loin

- **Déployer** : ajouter un job `deploy` (SSH + `docker compose pull && up -d`, ou `kubectl`/Helm) déclenché après `release`, protégé par un *environment* GitHub avec **approbation manuelle**.
- **Signer les images** avec `cosign` (signature « keyless » via OIDC GitHub) et **vérifier** la signature avant de déployer.
- **OIDC vers le cloud** (AWS/GCP/Azure) plutôt que des clés d'accès stockées en secrets : des identifiants de courte durée, rien à voler.
- **Scan planifié des images déjà publiées**, pour être alerté d'une nouvelle CVE sur ce qui tourne en production.
- **Tests de charge** automatisés (`k6`) sur l'environnement de pré-production.

➡️ Suite : [09 · Dépannage et aller plus loin](09-depannage-et-aller-plus-loin.md)
