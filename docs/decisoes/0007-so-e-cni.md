# 0007: Ubuntu 24.04 LTS, containerd 2 e Cilium

- **Status:** aceita
- **Data:** 2026-11-30

## Decisões

**Ubuntu 24.04 LTS**, pela AMI oficial da Canonical, lida de um parâmetro público do SSM.
A 26.04 já existe, mas a 24.04 é a combinação mais testada com kubeadm, containerd e
Cilium. Trocar é uma linha em `instances.tf`.

**containerd 2.x** do repositório oficial da Docker, porque o pacote do Ubuntu fica para
trás. Usa o cgroup do systemd e tem a versão segurada no apt, assim como kubelet, kubeadm
e kubectl. Upgrade de cluster tem que ser sempre uma ação deliberada.

**Cilium** como CNI, substituindo o kube-proxy com eBPF. Pesou na escolha:

- ele aplica NetworkPolicies, e o namespace do app é default-deny;
- o Hubble dá visibilidade do tráfego entre serviços, com métricas por workload no
  Prometheus. É o que atende ao item de monitoramento entre micro-serviços do enunciado;
- o tráfego entre nós vai por VXLAN, com a porta 8472/udp liberada só entre os security
  groups dos nós.

## Alternativas consideradas

- **Calico.** Maduro e mais leve, mas sem um equivalente direto do Hubble.
- **Flannel.** Não aplica NetworkPolicy.

## Hardening do SO (role `base`)

O SSH é desligado e mascarado. O UFW aceita só o que vem da VPC e da rede de pods. As
atualizações automáticas cobrem apenas o canal de segurança, sem reboot automático e sem
tocar em pacotes do Kubernetes nem do containerd. Os sysctl de rede e de kernel são
endurecidos. O kubelet roda com `protectKernelDefaults`, com a porta somente leitura
desligada e com certificado de serving assinado pela CA do cluster.

## Hardening do API server

Os Secrets são criptografados em repouso no etcd com `secretbox`. A chave é gerada no
próprio nó e nunca sai dele. O audit log registra metadados de acesso a Secrets e o corpo
completo das mudanças de RBAC, e descarta o ruído de health checks.
