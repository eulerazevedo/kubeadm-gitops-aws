# 0001: Kubernetes com kubeadm em EC2, e não EKS

- **Status:** aceita
- **Data:** 2026-11-30

## Contexto

O serviço precisa rodar em alta disponibilidade e com o máximo possível de infraestrutura
como código. O enunciado aponta como diferencial um cluster com um master e pelo menos
três workers. Eu também queria mostrar que sei montar o Kubernetes por dentro, e não só
consumir um serviço pronto.

## Decisão

Cluster próprio com `kubeadm` em instâncias EC2: 1 control plane e 3 workers `t3.medium`,
um worker por zona de disponibilidade. O Terraform cria as máquinas e o Ansible configura.

## Alternativas consideradas

- **EKS.** O control plane é gerenciado e já vem em HA, mas custa US$ 0,10/h só por ele e
  esconde justamente o que eu queria demonstrar: bootstrap, certificados, etcd e CNI.
- **k3s ou Minikube.** São mais leves, mas o enunciado os cita como saída para quem não
  tem acesso a nuvem, e eles fogem do diferencial pedido.

## Consequências

- Tudo o que o EKS faria passa a ser responsabilidade minha: upgrades, backup do etcd,
  certificados e integração com a AWS. Não há cloud-controller-manager, e é por isso que
  o NLB é criado pelo Terraform (ADR 0005).
- Com um único control plane, ele é ponto único de falha. Se cair, os pods que já estão
  rodando continuam atendendo, porque o NLB fala direto com os workers. Mas nada novo é
  agendado e o cluster não se recupera sozinho de outras falhas.
- Com três control planes ficaria assim: um por AZ, etcd empilhado (quórum de 2 em 3) e um
  NLB interno na porta 6443 como `controlPlaneEndpoint`. Os nós extras entrariam com
  `kubeadm join --control-plane --certificate-key`, que o `--upload-certs` do init já
  deixa preparado. No código a mudança é pequena: um `count` no recurso do control plane,
  o NLB interno e um laço no role `control_plane`. Deixei de fora pelo custo, que seria
  de +US$ 0,08/h.
