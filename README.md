# kubeadm-gitops-aws

Serviço web em container rodando em um cluster Kubernetes de alta disponibilidade na AWS,
criado do zero com infraestrutura como código, configurado por Ansible e entregue por
GitOps, com HTTPS válido, monitoramento, alertas, logs centralizados e segredos no Vault.

**URL:** https://kubeadm.eulerazevedo.eng.br

> O ambiente é **desligado por padrão** e ligado sob demanda (`make up`), para não gerar
> custo parado. Se a URL não responder, ele está desligado: é só pedir para ligar.

---

## O que este projeto resolve

| Requisito | Como foi atendido |
|---|---|
| Instância Linux / Kubernetes | Cluster **kubeadm** com **1 control plane + 3 workers** (um por AZ) em EC2 |
| Serviço web em container | App em Go (`app/`) que chama um backend `whoami` e mostra qual pod, nó e AZ atenderam |
| Alta disponibilidade | 3 réplicas espalhadas por nó e AZ, PDB, HPA, NLB cross-zone, ingress em DaemonSet, Vault em Raft (3 réplicas) |
| Segurança contra acesso indevido | Nós sem IP público, **sem SSH** (só SSM), security groups referenciando uns aos outros, NetworkPolicy default-deny, Pod Security `restricted`, Secrets criptografados no etcd, audit log, IMDSv2 |
| SSL | **cert-manager + Let's Encrypt** (HTTP-01), redirect HTTP→HTTPS e HSTS |
| Infraestrutura como código | **Terraform** (rede, EC2, NLB, DNS, IAM, OIDC, KMS, Budget) e **Ansible** (SO, containerd, kubeadm, Cilium, Argo CD) |
| Pipeline | **GitHub Actions** com OIDC (sem chaves), lint, scans de segurança, plan, build assinado, SBOM, deploy GitOps e smoke test |
| Monitoramento e alertas | **kube-prometheus-stack** (Prometheus, Grafana, Alertmanager → Telegram), blackbox exporter na URL pública, regras próprias |
| Monitoramento entre micro-serviços | **Cilium Hubble**: métricas de fluxo, DNS e HTTP entre workloads |
| Bônus | **NGINX** (F5 NGINX Ingress Controller), **Vault** (HA, auto-unseal KMS, External Secrets), **agregação de logs** (Loki + Grafana Alloy) |
| Escalabilidade | HPA por CPU (3 → 9 réplicas), validado com teste de carga k6 |

## Arquitetura

```mermaid
flowchart LR
  user([Cliente]) -->|HTTPS| dns[Route 53<br/>kubeadm.eulerazevedo.eng.br]
  dns --> nlb[NLB público<br/>80/443]
  subgraph vpc[VPC 10.20.0.0/16 em 3 AZs]
    subgraph pub[Sub-redes públicas]
      nlb
      nat[NAT instance<br/>t4g.nano]
    end
    subgraph priv[Sub-redes privadas, sem IP público]
      cp[Control plane<br/>kubeadm, etcd, Argo CD]
      subgraph workers[3 workers, um por AZ]
        ngx[F5 NGINX Ingress<br/>DaemonSet NodePort]
        web[web x3<br/>app Go]
        who[whoami x3]
        plat[Prometheus, Grafana, Loki,<br/>Vault x3, cert-manager, ESO]
      end
    end
  end
  nlb -->|NodePort 30080/30443| ngx --> web --> who
  priv -->|saída| nat --> internet((Internet))
  dev([Operador]) -.->|SSM Session Manager<br/>sem SSH, sem portas abertas| cp
  gh[GitHub Actions] -.->|OIDC| aws[(AWS API)]
  argocd[Argo CD] -.->|pull do Git| repo[(Este repositório)]
```

Mais detalhes por camada:

- **Rede:** VPC com sub-redes públicas e privadas em 3 AZs. Os nós não têm IP público e a
  saída passa por uma instância NAT ([ADR 0003](docs/decisoes/0003-nat-instance.md)). Um
  endpoint S3 gratuito completa a rede.
- **Entrada:** NLB → NodePort do NGINX nos workers, preservando o IP do cliente
  ([ADR 0005](docs/decisoes/0005-nlb-nodeport.md)).
- **Cluster:** kubeadm 1.37, containerd 2 e Cilium no lugar do kube-proxy, com Hubble
  ([ADR 0001](docs/decisoes/0001-kubeadm-em-ec2.md), [ADR 0007](docs/decisoes/0007-so-e-cni.md)).
- **Plataforma:** Argo CD app-of-apps com sync-waves; cada componente fica num chart Helm
  com versão fixada ([ADR 0020](docs/decisoes/0020-gitops-argocd-app-of-apps.md)).
- **Acesso:** SSM para os nós, OIDC para a CI, IMDSv2
  ([ADR 0006](docs/decisoes/0006-acesso-e-identidade.md)).

## Estrutura do repositório

```
terraform/
  bootstrap/      stack persistente: zona DNS, OIDC do GitHub, KMS do Vault, Budget
  infra/          stack descartável: rede, NAT, EC2, NLB, DNS (gera o inventário do Ansible)
  modules/        network, cluster, edge
ansible/          roles: base (hardening), containerd, kubernetes, control_plane, worker,
                  cilium, cluster_post, argocd
platform/         GitOps: root.yaml (app-of-apps), apps/, values/, manifests/, versions.yaml
charts/web/       chart Helm do app (web + whoami)
app/              app Go (Dockerfile multi-stage, distroless, não-root)
scripts/          ciclo de vida: state, túnel SSM, Vault, TLS, destroy, cost-check, smoke test
.github/          workflows de CI/CD e segurança
docs/decisoes/    ADRs (uma decisão por arquivo)
```

## Pré-requisitos

- Conta AWS com permissão de administrador, AWS CLI v2 autenticado (`aws login` ou SSO)
  e o [Session Manager plugin](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-working-with-install-plugin.html).
- Terraform ≥ 1.10, Ansible ≥ 2.20 (com `boto3` e `botocore[crt]`), kubectl, Helm, jq.
- Um domínio cujo DNS você controle. Aqui, o pai `eulerazevedo.eng.br` fica na Cloudflare e
  só o subdomínio é delegado ao Route 53.

No macOS:

```bash
brew install hashicorp/tap/terraform terraform-linters/tap/tflint ansible helm kubectl jq
$(brew --prefix ansible)/libexec/bin/python -m pip install "botocore[crt]"
ansible-galaxy collection install -r ansible/requirements.yml
```

## Do zero ao HTTPS

```bash
cp terraform/bootstrap/terraform.tfvars.example terraform/bootstrap/terraform.tfvars  # e-mail do Budget
make bootstrap
```

**Passo manual único:** a saída mostra quatro `name_servers`. Cadastre-os como registros
`NS` do subdomínio no provedor DNS do domínio pai e confirme a delegação:

```bash
dig +short SOA kubeadm.eulerazevedo.eng.br @1.1.1.1   # deve responder awsdns
```

Depois disso, tudo é automático:

```bash
make up        # bootstrap + infra + cluster + platform
make test      # smoke test: DNS, redirect, TLS válido, HSTS, API, balanceamento
```

O `make up` mede e imprime quanto tempo levou (veja [Custos e tempo](#custos-e-tempo)).

### Alertas no Telegram (opcional)

Crie um bot com o `@BotFather`, envie uma mensagem para ele e grave
`~/.config/kubeadm-gitops-aws/telegram.env` (fora do repositório):

```
TELEGRAM_BOT_TOKEN=...
TELEGRAM_CHAT_ID=...
```

O Ansible cria o Secret do Alertmanager a partir desse arquivo.

## Como testar

| O quê | Comando |
|---|---|
| Smoke test completo | `make test` |
| Ver o balanceamento entre pods | `while true; do curl -s https://kubeadm.eulerazevedo.eng.br/api/whoami \| jq -c '{web:.app.pod, node:.app.node, backend:.backend.pod}'; sleep 0.5; done` |
| kubectl local | `make kubeconfig && export KUBECONFIG=$PWD/.kube/config` |
| Grafana | `make grafana` → http://127.0.0.1:3000 |
| Argo CD | `make argocd` → https://127.0.0.1:8080 |
| Vault | `make vault` → http://127.0.0.1:8200 |
| Shell no control plane | `make shell` |
| Alta disponibilidade | com o loop de curl rodando: `kubectl -n demo delete pod -l app.kubernetes.io/name=web --wait=false` e `kubectl drain <worker> --ignore-daemonsets --delete-emptydir-data` |
| Escalabilidade | `k6 run tests/load.js` e `kubectl -n demo get hpa -w` |
| Alerta | `kubectl -n demo scale deploy web --replicas=0` → mensagem no Telegram em ~1-2 min |
| Logs | Grafana → Explore → Loki → `{namespace="demo"}` |

Grafana, Argo CD e Vault **não ficam expostos na internet**. O acesso passa por um túnel
SSM até o API server, seguido de `kubectl port-forward`.

## Destruir

```bash
make destroy      # salva o TLS, apaga volumes do CSI, cancela spot e destrói a stack infra
make cost-check   # lista o que ainda gera cobrança; falha se sobrar algo da infra
```

A stack `bootstrap` continua existindo (cerca de US$ 1,50/mês), assim o próximo `make up`
não precisa repetir a delegação DNS.

## Custos e tempo

| Recurso | US$/hora |
|---|---|
| 4× t3.medium (on-demand) | 0,166 |
| NLB | 0,023 + LCU |
| NAT t4g.nano | 0,004 |
| EBS gp3 (4×30 GB + PVCs) | ~0,015 |
| IPv4 públicos (NLB + NAT) | ~0,020 |
| **Total ligado** | **~0,23** (≈ US$ 165/mês se ficasse ligado) |
| Desligado (só bootstrap) | ~US$ 1,50/mês |

Há um AWS Budget de US$ 20/mês, com alerta por e-mail em 50% do gasto real e em 100% do
previsto.

**Tempo do `make up` do zero:** _medido na gravação; preenchido abaixo._

## Segurança: resumo

- **Rede:** nenhum nó com IP público; `0.0.0.0/0` só na entrada do NLB (80/443).
- **Acesso:** sem SSH em lugar nenhum (serviço mascarado nos nós), SSM com registro no
  CloudTrail.
- **CI:** OIDC com trust policy restrita ao repositório, ao evento de PR e ao environment
  protegido; workflows de fork exigem aprovação; actions fixadas por SHA.
- **Supply chain:** imagem distroless não-root, scan com Trivy (falha em CRITICAL), SBOM,
  proveniência SLSA e assinatura keyless com cosign; gitleaks, CodeQL, dependency review,
  OpenSSF Scorecard e Dependabot.
- **Cluster:**
  - Secrets criptografados no etcd e audit log do API server;
  - Pod Security `restricted` onde é possível e NetworkPolicy default-deny;
  - RBAC mínimo: o app não monta token de ServiceAccount;
  - kubelet com TLS verificado.
- **Segredos:** Vault com auto-unseal por KMS e External Secrets. Recovery key, root token
  e senha do Grafana ficam no SSM Parameter Store (SecureString), nunca no Git.

## Decisões e pendências

- Todas as decisões, com alternativas e consequências: [`docs/decisoes/`](docs/decisoes/).
- O que ficou de fora e qual era a intenção: [`docs/pendencias.md`](docs/pendencias.md).
- Roteiro do vídeo: [`docs/roteiro-video.md`](docs/roteiro-video.md).
