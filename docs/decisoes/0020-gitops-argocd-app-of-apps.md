# 0020: GitOps com Argo CD no padrão app-of-apps

- **Status:** aceita
- **Data:** 2026-11-30

## Contexto

A plataforma (ingress, certificados, observabilidade, segredos, storage) precisa ser
reproduzível a partir do Git e subir numa ordem que respeite as dependências entre CRDs e
operadores. E tudo tem que caber em 3 workers t3.medium.

## Decisão

O Ansible instala o Argo CD com `helm`, usando os values de `platform/argocd/values.yaml`
e a versão de `platform/versions.yaml`, e em seguida aplica `platform/root.yaml`. Dali em
diante o Argo CD cuida do resto.

A Application raiz lê `platform/apps/`, onde há uma Application por componente. Os charts
remotos usam *multi-source*: o chart oficial fixado por versão, mais um `$values` que
aponta para `platform/values/<componente>.yaml` neste repositório.

A ordem vem da anotação `argocd.argoproj.io/sync-wave`. Para cada wave esperar a anterior
ficar Healthy, habilitei o health check de `Application` no `argocd-cm`, que o Argo CD
não avalia por padrão.

| Wave | Applications |
|-----:|--------------|
| -5 | aws-ebs-csi-driver, metrics-server |
| -4 | kube-prometheus-stack (CRDs do Prometheus Operator) |
| -3 | cert-manager, external-secrets, nginx-ingress, loki |
| -2 | cluster-issuers, monitoring-config, alloy, prometheus-blackbox-exporter |
| -1 | vault |
|  0 | external-secrets-config (ClusterSecretStore) |
|  1 | web (app demo) |

O Argo CD roda sem Dex, notifications, ApplicationSet e Ingress. Todos os pods dele ficam
no control plane, por toleration e nodeSelector, para poupar a memória dos workers.

O Pod Security é definido por namespace via `managedNamespaceMetadata`. O padrão é
`restricted`. As exceções são `baseline` em `nginx-ingress` e `privileged` em
`monitoring`, por causa do node-exporter, e a justificativa de cada uma está no próprio
manifesto da Application.

## Consequências

- Atualizar um componente significa alterar o `targetRevision` na Application e a versão
  em `versions.yaml`. A CI falha se os dois divergirem.
- O Vault só fica Ready depois do `vault operator init`. Até lá a raiz para na wave -1, e
  só o ClusterSecretStore e o app ficam esperando. O restante da plataforma já está no ar.
