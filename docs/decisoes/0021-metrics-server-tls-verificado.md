# 0021: metrics-server com verificação TLS do kubelet

- **Status:** aceita
- **Data:** 2026-11-30

## Contexto

No kubeadm o certificado de serving do kubelet é autoassinado por padrão. O atalho comum
é rodar o metrics-server com `--kubelet-insecure-tls`, que desliga a verificação de
identidade dos kubelets. Não quis seguir por aí.

## Decisão

Não usar `--kubelet-insecure-tls`. Em vez disso, o Ansible:

1. configura `serverTLSBootstrap: true` na `KubeletConfiguration`, que vale para todos os
   nós;
2. aprova os CSRs pendentes do signer `kubernetes.io/kubelet-serving`
   (`kubectl certificate approve`), filtrando os que foram pedidos por um usuário
   `system:node:*`.

O metrics-server usa `--kubelet-preferred-address-types=InternalIP`, e o IP interno está
nos SANs do certificado emitido pela CA do cluster.

## Consequências

- O scrape do kubelet pelo Prometheus se beneficia do mesmo certificado.
- A aprovação confere o signer e o solicitante, mas não compara os SANs do CSR com o
  hostname e o IP do nó. Um aprovador automático como o kubelet-csr-approver faz essa
  checagem e seria o passo seguinte.
- A renovação do certificado de serving gera novos CSRs, que também precisam ser
  aprovados. Se o cluster viver mais do que a validade do certificado, é preciso rodar a
  etapa do Ansible de novo ou instalar o aprovador automático.
