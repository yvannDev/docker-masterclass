.DEFAULT_GOAL := help
SHELL := /bin/bash
N ?= 3

.PHONY: help up down scale logs ps build test test-lb test-security chaos scan demo-trivy clean

help: ## Affiche cette aide
	@grep -E '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[1m%-14s\033[0m %s\n", $$1, $$2}'

up: ## Construit et démarre la stack (http://localhost:8080)
	docker compose up -d --build --wait

down: ## Arrête et supprime conteneurs et réseaux
	docker compose down

scale: ## Change le nombre d'instances de l'API : make scale N=5
	docker compose up -d --scale api=$(N) --no-recreate --wait

ps: ## État des conteneurs (et de leur healthcheck)
	docker compose ps

logs: ## Suit les logs de tous les services
	docker compose logs -f --tail=50

build: ## Reconstruit les images sans cache
	docker compose build --no-cache

test: test-lb test-security ## Tous les tests (stack démarrée)

test-lb: ## Vérifie que la charge est répartie entre plusieurs instances
	./scripts/test-loadbalancing.sh 30 2

test-security: ## Mini-suite de tests de sécurité
	./scripts/test-security.sh

chaos: ## Tue une instance de l'API et vérifie que personne ne s'en aperçoit
	./scripts/chaos-test.sh

scan: ## Scan Trivy complet (Dockerfile, dépendances, secrets, images) : EXIT_CODE=1 make scan pour échouer
	./scripts/trivy-scan.sh

demo-trivy: ## Démo pédagogique : Trivy sur un Dockerfile volontairement mauvais
	./scripts/demo-trivy.sh

clean: ## Supprime conteneurs, réseaux, volumes, images locales et rapports
	docker compose down -v --rmi local
	rm -rf reports api/dist api/.test-dist web/dist
