# 01 · Docker, les fondamentaux

> **Objectif** : comprendre ce qu'est vraiment un conteneur, pour ne plus jamais avoir l'impression d'utiliser une boîte noire.

## 1.1 Le problème que Docker résout

« Ça marche sur ma machine. » Sur celle du collègue : mauvaise version de Node. Sur le serveur : une bibliothèque système manquante. Docker résout ça en **emballant l'application avec tout son environnement** (runtime, bibliothèques, configuration) dans une unité qui s'exécute à l'identique partout.

## 1.2 Conteneur ≠ machine virtuelle

![Conteneur ou machine virtuelle](images/docker-vs-vm.svg)

| | Machine virtuelle | Conteneur |
|---|---|---|
| Ce qui est isolé | Un ordinateur complet (OS inclus) | Un **processus** (ou un groupe de processus) |
| Noyau | Un noyau par VM | **Le noyau de l'hôte, partagé** |
| Démarrage | Minutes | Secondes (voire moins) |
| Poids | Go | Mo |
| Isolation | Très forte | Forte, mais le noyau est partagé : d'où l'importance du durcissement (chapitre 7) |

Un conteneur Linux repose sur deux mécanismes du noyau :

- **Namespaces** : donnent au processus une *vue* isolée du système (ses propres processus, son réseau, ses points de montage, son hostname). Dans le conteneur, votre application est le processus n°1 et ne voit pas les autres.
- **cgroups** (control groups) : *limitent* les ressources (CPU, mémoire, nombre de processus). C'est ce qui est derrière `memory: 128M` dans notre `docker-compose.yml`.

> 💡 Conséquence directe : sur Mac et Windows, Docker Desktop fait tourner une petite VM Linux, car il faut un noyau Linux pour faire des conteneurs Linux.

## 1.3 Le vocabulaire à maîtriser

| Terme | Définition | Analogie |
|---|---|---|
| **Image** | Modèle en lecture seule : système de fichiers + métadonnées (commande de démarrage, utilisateur, ports…). Construite depuis un Dockerfile. | Une classe |
| **Conteneur** | Instance en cours d'exécution d'une image, avec sa fine couche inscriptible. | Un objet |
| **Registre** | Serveur qui stocke et distribue des images (Docker Hub, `ghcr.io`, ECR…). | npm pour les images |
| **Tag** | Étiquette lisible sur une image (`node:24-alpine`). **Mutable** : le même tag peut pointer vers un contenu différent demain. | Une branche Git |
| **Digest** | Empreinte SHA-256 du contenu (`@sha256:ab12…`). **Immuable**. | Un hash de commit |
| **Couche (layer)** | Une instruction du Dockerfile = une couche. Les couches sont partagées et mises en cache. | Un commit |
| **Volume** | Stockage qui survit à la vie du conteneur. | Un disque externe |
| **Réseau** | Réseau virtuel privé entre conteneurs, avec un DNS interne. | Un VLAN |

## 1.4 Images et couches

![Images, couches et build multi-stage](images/images-et-couches.svg)

Une image est une pile de couches **en lecture seule**. Quand un conteneur démarre, Docker ajoute par-dessus une couche **inscriptible** (« copy-on-write ») : tout ce que le conteneur écrit y va, et **disparaît** quand le conteneur est supprimé. C'est pour cela qu'on utilise des volumes pour les données persistantes et qu'on peut, en production, rendre tout le reste en lecture seule (`read_only: true`).

Conséquences pratiques :

1. **Le cache de build** : si une instruction et tout ce qui la précède n'ont pas changé, Docker réutilise la couche. On ordonne donc le Dockerfile du moins changeant (dépendances) au plus changeant (code).
2. **Ce qui entre dans une couche y reste** : supprimer un fichier secret dans une couche *suivante* ne l'enlève pas de l'image (il reste dans la couche précédente, lisible avec `docker history` ou en extrayant l'image). **Ne mettez jamais de secret dans une image.**
3. **Le poids compte** : moins une image contient de choses, moins elle a de vulnérabilités à corriger.

## 1.5 Cycle de vie d'un conteneur

```
 docker create          docker start            docker stop (SIGTERM, puis SIGKILL après 10 s)
      │                      │                        │
      ▼                      ▼                        ▼
  [ créé ] ───────────► [ en cours ] ───────────► [ arrêté ] ───── docker rm ───► [ supprimé ]
                             │  ▲
                  docker pause│  │docker unpause
                             ▼  │
                         [ en pause ]
```

`docker run` = `create` + `start`. `docker stop` envoie d'abord **SIGTERM** (demande polie d'arrêt) puis **SIGKILL** après un délai (10 s par défaut). Si votre application ne gère pas SIGTERM, elle sera tuée brutalement : voir `api/src/server.ts` et la forme *exec* du `CMD` (chapitre 2).

## 1.6 Aide-mémoire des commandes

### Images
```bash
docker pull node:24-alpine            # télécharger une image
docker images                         # lister les images locales
docker build -t mon-app:1.0 .         # construire depuis ./Dockerfile
docker history mon-app:1.0            # voir les couches (et leur taille)
docker image inspect mon-app:1.0      # métadonnées complètes (JSON)
docker rmi mon-app:1.0                # supprimer
docker image prune -a                 # supprimer toutes les images inutilisées
```

### Conteneurs
```bash
docker run -d --name web -p 8080:80 nginx   # -d : en arrière-plan, -p hôte:conteneur
docker run --rm -it alpine sh               # --rm : supprimé à la sortie, -it : terminal interactif
docker ps                                   # conteneurs en cours   (-a : tous)
docker logs -f --tail 100 web               # suivre les logs
docker exec -it web sh                      # ouvrir un shell dans un conteneur qui tourne
docker stats                                # CPU / RAM / réseau en direct
docker inspect web                          # tout savoir sur un conteneur
docker stop web && docker rm web            # arrêter puis supprimer
docker kill web                             # SIGKILL immédiat (utile pour simuler une panne)
```

### Réseaux et volumes
```bash
docker network ls                           # lister les réseaux
docker network inspect <réseau>             # qui est connecté, quelles adresses IP
docker volume create donnees
docker run -v donnees:/var/lib/data ...     # monter un volume
docker run -v "$PWD":/work ...              # "bind mount" : un dossier de l'hôte
```

### Nettoyage
```bash
docker system df                            # ce que Docker occupe sur le disque
docker system prune                         # supprime conteneurs arrêtés, réseaux et images orphelines
docker builder prune                        # vide le cache de build
```

## 1.7 Ce qu'il faut retenir

- Un conteneur est un **processus isolé** qui partage le noyau de l'hôte.
- Une image est **immuable** ; un conteneur est **jetable**. On ne « répare » pas un conteneur, on le remplace.
- Les **tags sont mutables** ; pour une reproductibilité totale, on épingle par **digest**.
- Tout ce qui est écrit dans un conteneur **disparaît** avec lui (sauf volume).

➡️ Suite : [02 · Dockerfile](02-dockerfile.md)
