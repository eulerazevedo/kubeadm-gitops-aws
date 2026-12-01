# 0024: Segredos com Vault (Raft + AWS KMS) e External Secrets Operator

- **Status:** aceita
- **Data:** 2026-11-30

## Decisão

O Vault roda pelo chart oficial, em HA com Raft integrado: 3 réplicas, uma por worker,
cada uma com PVC gp3 de 2Gi. O auto-unseal é `awskms` com a chave
`alias/kubeadm-gitops-aws-vault-unseal`, e as credenciais vêm do instance profile via
IMDS. O injector fica desligado e a UI não tem Ingress.

A inicialização acontece fora do Argo CD, no `scripts/vault-init.sh`, chamado pelo
`make platform`. O script faz o `vault operator init` (com recovery keys, já que o unseal
é automático), habilita o KV v2 em `secret/` e o auth `kubernetes` em `kubernetes/`, cria
a policy `demo-read` (leitura de `secret/data/demo/*`) e a role `external-secrets`,
ligada ao ServiceAccount `external-secrets/external-secrets` e com `audience=vault`: o ESO
pede o token já com essa audience, e um token do mesmo ServiceAccount emitido para outro
destino não serve para entrar no Vault. Ele é idempotente e guarda
a recovery key e o root token no SSM Parameter Store.

O External Secrets Operator usa o ClusterSecretStore `vault`
(`http://vault-active.vault.svc:8200`, `external-secrets.io/v1`) para levar o segredo até
o app.

## Consequências

- O listener do Vault está sem TLS. O tráfego do ESO para o Vault e entre as réplicas do
  Raft passa em texto claro dentro do cluster. As saídas possíveis são a criptografia
  transparente do Cilium (WireGuard) ou TLS no Vault com certificados do cert-manager.
- O Vault tem licença BSL (HashiCorp/IBM). Se isso for um problema, o OpenBao é a
  alternativa de código aberto compatível.
