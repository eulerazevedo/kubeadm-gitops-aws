# 0001: Kubernetes com kubeadm em EC2, e não EKS

- **Status:** aceita
- **Data:** 2026-11-30

## Contexto

O serviço precisa rodar em alta disponibilidade, com o máximo de infraestrutura como
código. Um cluster com um control plane e pelo menos três workers é apontado como
diferencial, e o objetivo também é mostrar domínio do Kubernetes por dentro.

## Decisão

Cluster próprio com `kubeadm` em instâncias EC2: 1 control plane e 3 workers `t3.medium`,
um worker por zona de disponibilidade. Terraform cria as máquinas e o Ansible configura.

## Alternativas consideradas

- **EKS:** control plane gerenciado e em HA, mas custa US$ 0,10/h só pelo control plane e
  esconde exatamente a parte que queremos demonstrar (bootstrap, certificados, etcd, CNI).
- **k3s / Minikube:** mais leves, mas fogem do Kubernetes "de verdade" e do diferencial
  pedido.

## Consequências

- Tudo o que o EKS faria passa a ser responsabilidade nossa: upgrades, backup do etcd,
  certificados e integração com a AWS (sem cloud-controller-manager, ver ADR 0005).
- **Limitação conhecida:** com um único control plane, ele é ponto único de falha. Se cair,
  os pods já em execução continuam atendendo (o NLB fala direto com os workers), mas nada
  novo é agendado e o cluster não se recupera sozinho de falhas.
- **Como ficaria com 3:** três control planes, um por AZ, com etcd empilhado (quórum 2/3),
  atrás de um NLB interno na porta 6443 como `controlPlaneEndpoint`. O join extra usa
  `kubeadm join --control-plane --certificate-key`, que o `--upload-certs` do init já
  prepara. A mudança no código é pequena: `count` no recurso do control plane, um NLB
  interno e um laço no role `control_plane`. Fica de fora por custo (+US$ 0,08/h).
