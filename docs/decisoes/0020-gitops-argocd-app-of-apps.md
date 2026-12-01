# 0020: GitOps com Argo CD no padrão app-of-apps

- **Status:** aceita
- **Data:** 2026-11-30

## Contexto

A plataforma (ingress, certificados, observabilidade, segredos, storage) precisa ser
reproduzível a partir do Git, numa ordem que respeite dependências entre CRDs e
operadores, e caber em 3 workers t3.medium.

## Decisão

- O Ansible instala o Argo CD com `helm` (values em `platform/argocd/values.yaml`, versão
  em `platform/versions.yaml`) e aplica `platform/root.yaml`.
- A Application raiz lê `platform/apps/` (uma Application por componente).
- Charts remotos usam *multi-source*: o chart oficial fixado por versão + `$values`
  apontando para `platform/values/<componente>.yaml` neste repositório.
- A ordem é dada por `argocd.argoproj.io/sync-wave`, com health check de `Application`
  habilitado no `argocd-cm` para que cada wave espere a anterior ficar Healthy:

| Wave | Applications |
|-----:|--------------|
| -5 | aws-ebs-csi-driver, metrics-server |
| -4 | kube-prometheus-stack (CRDs do Prometheus Operator) |
| -3 | cert-manager, external-secrets, nginx-ingress, loki |
| -2 | cluster-issuers, monitoring-config, alloy, prometheus-blackbox-exporter |
| -1 | vault |
|  0 | external-secrets-config (ClusterSecretStore) |
|  1 | web (app demo) |

- Argo CD sem Dex, notifications, ApplicationSet e Ingress; todos os seus pods rodam no
  control plane (toleration + nodeSelector) para poupar memória dos workers.
- Pod Security por namespace via `managedNamespaceMetadata`: `restricted` por padrão;
  `baseline` em `nginx-ingress` e `privileged` em `monitoring` (node-exporter), com a
  justificativa no próprio manifesto da Application.

## Consequências

- Atualizar um componente = alterar `targetRevision` na Application e em `versions.yaml`.
- O Vault só fica Ready após o `vault operator init`; até lá a raiz para na wave -1 e só
  o ClusterSecretStore e o app aguardam (o restante da plataforma já está no ar).
