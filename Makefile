# Ponto de entrada do projeto. `make help` lista os alvos.
SHELL := /bin/bash
.SHELLFLAGS := -euo pipefail -c
.DEFAULT_GOAL := help

PROJECT ?= kubeadm-gitops-aws
REGION  ?= us-east-1
DOMAIN  ?= kubeadm.eulerazevedo.eng.br
TF      := terraform
TF_BOOT := terraform/bootstrap
TF_INFRA:= terraform/infra
ANSIBLE := cd ansible && OBJC_DISABLE_INITIALIZE_FORK_SAFETY=YES ansible-playbook

export AWS_REGION := $(REGION)
export AWS_DEFAULT_REGION := $(REGION)

.PHONY: help
help: ## Lista os alvos
	@grep -hE '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN{FS=":.*?## "}{printf "  \033[36m%-14s\033[0m %s\n", $$1, $$2}'

# --- Ciclo de vida ------------------------------------------------------------
.PHONY: up
up: ## Do zero ao HTTPS: bootstrap + infra + cluster + platform (mede o tempo)
	@start=$$(date +%s); \
	$(MAKE) bootstrap infra cluster platform; \
	end=$$(date +%s); echo "make up levou $$(( (end-start)/60 )) min $$(( (end-start)%60 )) s"

.PHONY: bootstrap
bootstrap: ## Stack persistente: state, zona DNS, OIDC, KMS, Budget
	./scripts/state-bucket.sh
	cd $(TF_BOOT) && $(TF) init -input=false -backend-config=backend.hcl -reconfigure >/dev/null
	cd $(TF_BOOT) && $(TF) apply -input=false -auto-approve

.PHONY: infra
infra: ## Stack descartável: VPC, NAT, EC2, NLB, DNS (gera o inventário)
	./scripts/state-bucket.sh
	cd $(TF_INFRA) && $(TF) init -input=false -backend-config=backend.hcl -reconfigure >/dev/null
	cd $(TF_INFRA) && $(TF) apply -input=false -auto-approve
	./scripts/wait-ssm.sh

.PHONY: cluster
cluster: ## Ansible: hardening, containerd, kubeadm, Cilium, Argo CD
	$(ANSIBLE) site.yml

.PHONY: platform
platform: ## Inicializa o Vault e espera o Argo CD convergir e o HTTPS responder
	./scripts/vault-init.sh
	./scripts/wait-platform.sh

.PHONY: test
test: ## Testes de fumaça: DNS, TLS válido, HTTP->HTTPS, HSTS, API do app
	./scripts/smoke-test.sh https://$(DOMAIN)

.PHONY: destroy
destroy: ## Salva o TLS, remove volumes do CSI e destrói a stack infra
	-./scripts/tls-backup.sh save
	./scripts/pre-destroy.sh
	cd $(TF_INFRA) && $(TF) init -input=false -backend-config=backend.hcl -reconfigure >/dev/null
	cd $(TF_INFRA) && $(TF) destroy -input=false -auto-approve
	$(MAKE) cost-check

.PHONY: cost-check
cost-check: ## Lista o que ainda gera cobrança (falha se sobrar algo da infra)
	./scripts/cost-check.sh

# --- Acesso (port-forward sobre SSM; nada disso fica público) -------------------
.PHONY: kubeconfig
kubeconfig: ## Baixa o kubeconfig para ./.kube/config (usa 127.0.0.1:6443)
	./scripts/kubeconfig.sh

.PHONY: tunnel-api
tunnel-api: ## Túnel SSM para o API server em 127.0.0.1:6443
	./scripts/tunnel.sh api

.PHONY: grafana
grafana: ## Grafana em http://127.0.0.1:3000
	./scripts/tunnel.sh grafana

.PHONY: argocd
argocd: ## Argo CD em https://127.0.0.1:8080
	./scripts/tunnel.sh argocd

.PHONY: vault
vault: ## Vault UI em http://127.0.0.1:8200
	./scripts/tunnel.sh vault

.PHONY: shell
shell: ## Sessão SSM no control plane
	aws ssm start-session --target $$(cd $(TF_INFRA) && $(TF) output -raw control_plane_id)

# --- Qualidade ----------------------------------------------------------------
.PHONY: lint
lint: ## fmt/validate/tflint, ansible-lint, helm lint, kubeconform, go vet/test
	./scripts/lint.sh
