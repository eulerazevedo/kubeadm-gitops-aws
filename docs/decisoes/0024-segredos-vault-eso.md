# 0024: Segredos com Vault (Raft + AWS KMS) e External Secrets Operator

- **Status:** aceita
- **Data:** 2026-11-30

## Decisão

- Vault oficial em HA com Raft integrado, 3 réplicas (uma por worker), PVC gp3 2Gi,
  auto-unseal `awskms` com a chave `alias/kubeadm-gitops-aws-vault-unseal` (credenciais do
  instance profile via IMDS). Injector desligado; UI sem Ingress.
- Inicialização fora do Argo CD (script/Ansible): `vault operator init` (recovery keys),
  KV v2 em `secret/`, auth `kubernetes` em `kubernetes/`, policy `demo-read`
  (leitura de `secret/data/demo/*`) e role `external-secrets` ligada ao ServiceAccount
  `external-secrets/external-secrets`.
- External Secrets Operator com ClusterSecretStore `vault`
  (`http://vault-active.vault.svc:8200`, `external-secrets.io/v1`).

## Consequências e pendências

- Listener do Vault sem TLS: o tráfego ESO -> Vault e entre réplicas Raft é texto claro
  dentro do cluster. Mitigações possíveis: criptografia transparente do Cilium
  (WireGuard) ou TLS do Vault com certificados do cert-manager.
- Licença BSL do Vault (HashiCorp/IBM). OpenBao é a alternativa de código aberto
  compatível, caso a licença seja um problema.
