# 0021: metrics-server com verificação TLS do kubelet

- **Status:** aceita
- **Data:** 2026-11-30

## Contexto

No kubeadm o certificado de serving do kubelet é autoassinado por padrão, e o caminho
comum é rodar o metrics-server com `--kubelet-insecure-tls`, o que desliga a verificação
de identidade dos kubelets.

## Decisão

Não usar `--kubelet-insecure-tls`. O Ansible:

1. configura `serverTLSBootstrap: true` na `KubeletConfiguration` de todos os nós;
2. aprova os CSRs `kubernetes.io/kubelet-serving` gerados pelos kubelets
   (`kubectl certificate approve`), conferindo que o solicitante é `system:node:<nó>`
   e que os SANs são o hostname/IP do próprio nó.

O metrics-server usa `--kubelet-preferred-address-types=InternalIP` (o IP interno está
nos SANs do certificado emitido pela CA do cluster).

## Consequências

- O mesmo vale para o scrape do kubelet pelo Prometheus.
- Renovações do certificado de serving geram novos CSRs que também precisam de
  aprovação (rodar a etapa do Ansible novamente ou instalar um aprovador automático,
  por exemplo o kubelet-csr-approver, se o cluster viver mais que a validade do
  certificado).
