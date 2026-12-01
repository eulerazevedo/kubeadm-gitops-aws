# 0007: Ubuntu 24.04 LTS, containerd 2 e Cilium

- **Status:** aceita
- **Data:** 2026-11-30

## Decisões

- **Ubuntu 24.04 LTS** (AMI oficial da Canonical via parâmetro público do SSM). A 26.04 já
  existe, mas a 24.04 é a combinação mais testada com kubeadm, containerd e Cilium. A
  troca é uma linha (`instances.tf`).
- **containerd 2.x** do repositório oficial da Docker (o pacote do Ubuntu fica para trás),
  com cgroup do systemd e versão segurada no apt, assim como kubelet, kubeadm e kubectl.
  Upgrade de cluster é sempre deliberado.
- **Cilium** como CNI, **substituindo o kube-proxy** (eBPF):
  - aplica NetworkPolicies (default-deny por namespace);
  - **Hubble** dá visibilidade do tráfego entre serviços, com métricas por workload
    (fluxos, DNS, drops, HTTP) no Prometheus, o que atende ao monitoramento entre
    micro-serviços;
  - VXLAN entre os nós (porta 8472/udp liberada só entre os security groups dos nós).

## Alternativas consideradas

- **Calico:** maduro e mais leve, mas sem o equivalente direto do Hubble.
- **Flannel:** não aplica NetworkPolicy.

## Hardening do SO (role `base`)

SSH desligado; UFW aceitando só a VPC e a rede de pods; atualizações automáticas só do
canal de segurança (sem reboot automático e sem tocar em pacotes do Kubernetes); sysctl
de rede e kernel endurecidos; kubelet com `protectKernelDefaults`, porta somente leitura
desligada e certificado de serving assinado pela CA do cluster.

## Hardening do API server

Secrets criptografados em repouso no etcd (`secretbox`, chave gerada no próprio nó e que
nunca sai dele) e audit log (metadados de acesso a Secrets, corpo completo em mudanças de
RBAC, sem o ruído de health checks).
