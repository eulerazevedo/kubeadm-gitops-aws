# kubeadm-gitops-aws

Entrega de um desafio técnico de DevOps: um serviço web em container rodando num
cluster Kubernetes montado com kubeadm na AWS, com 1 control plane e 3 workers. O
Terraform cria a infraestrutura, o Ansible configura os nós e instala o cluster, e o
Argo CD entrega a plataforma e a aplicação a partir deste repositório.

URL do serviço: https://kubeadm.eulerazevedo.eng.br

> O ambiente fica desligado por padrão para não gerar custo parado, e sobe com `make up`.
> Se a URL não responder, é porque está desligado. É só me avisar que eu ligo.

## Requisitos do desafio

A tabela segue a ordem do enunciado. A última coluna aponta onde olhar no repositório.

| Requisito do desafio | Como foi atendido | Onde está no repo |
|---|---|---|
| Instância Linux, Kubernetes gerenciado ou similar | Cluster kubeadm 1.37 em EC2 com Ubuntu 24.04 | `terraform/modules/cluster/`, `ansible/` |
| Alta disponibilidade, com 1 master e 3 workers | 1 control plane e 3 workers, um por AZ. App com 3 réplicas espalhadas por nó e zona, PDB, NLB cross-zone, ingress em DaemonSet e Vault com 3 réplicas em Raft | `terraform/infra/`, `charts/web/`, `platform/values/` |
| Segurança contra acessos indevidos | Nós sem IP público e sem SSH (acesso só por SSM), security groups que referenciam uns aos outros, NetworkPolicy default-deny, Pod Security `restricted`, Secrets criptografados no etcd, audit log e IMDSv2 | `terraform/modules/cluster/security_groups.tf`, `ansible/roles/base/`, `ansible/roles/control_plane/`, `charts/web/templates/networkpolicies.yaml` |
| Serviço web em container | App em Go que chama um backend `whoami` e mostra qual pod e qual nó atenderam a requisição | `app/`, `charts/web/` |
| SSL com Let's Encrypt | cert-manager com desafio HTTP-01, redirect de HTTP para HTTPS e HSTS | `platform/manifests/cluster-issuers/`, `charts/web/templates/ingress.yaml` |
| Domínio | Subdomínio delegado ao Route 53; o domínio pai continua na Cloudflare | `terraform/bootstrap/main.tf`, `terraform/modules/edge/` |
| Infraestrutura como código | Terraform para rede, EC2, NLB, DNS, IAM, OIDC, KMS e Budget. Ansible para SO, containerd, kubeadm, Cilium e Argo CD | `terraform/`, `ansible/` |
| Pipeline da infraestrutura e do serviço | GitHub Actions com OIDC: lint, varreduras de segurança, `terraform plan` no PR, build e assinatura da imagem, deploy por GitOps e smoke test. Há um workflow manual para `plan`, `apply` e `destroy` do ambiente | `.github/workflows/`, [`docs/pipelines.md`](docs/pipelines.md) |
| Monitoramento e alertas | kube-prometheus-stack (Prometheus, Grafana e Alertmanager com envio para o Telegram), blackbox exporter sondando a URL pública e regras de alerta próprias | `platform/values/kube-prometheus-stack.yaml`, `platform/manifests/monitoring/` |
| Monitoramento entre micro-serviços | Cilium Hubble exporta para o Prometheus os fluxos por workload e, com regras L7 do Cilium, as requisições HTTP e as consultas DNS entre `web` e `whoami`; o app também mede essa chamada | `ansible/roles/cilium/`, `charts/web/templates/cilium-l7-visibilidade.yaml`, `platform/manifests/monitoring/` |
| Bônus: Nginx | F5 NGINX Ingress Controller em DaemonSet nos workers | `platform/values/nginx-ingress.yaml` |
| Bônus: Vault | Vault em HA com auto-unseal por KMS; o segredo chega ao app pelo External Secrets Operator | `platform/values/vault.yaml`, `scripts/vault-init.sh`, `charts/web/templates/externalsecret.yaml` |
| Bônus: agregação de logs | Loki, com coleta pelo Grafana Alloy e consulta no Grafana | `platform/values/loki.yaml`, `platform/values/alloy.yaml` |
| Estratégia de escalabilidade | HPA por CPU, de 3 a 9 réplicas, com teste de carga em k6 | `charts/web/templates/hpa.yaml`, `tests/load.js` |
| Documentação e motivo das decisões | Este README e um ADR por decisão | [`docs/decisoes/`](docs/decisoes/) |
| O que ficou para depois e qual era a intenção | Decisões de escopo e próximos passos para produção | [`docs/pendencias.md`](docs/pendencias.md) |
| Vídeo | Roteiro da gravação | [`docs/roteiro-video.md`](docs/roteiro-video.md) |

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

A VPC tem sub-redes públicas e privadas em 3 AZs. Os nós ficam nas privadas, sem IP
público, e saem para a internet por uma instância NAT
([ADR 0003](docs/decisoes/0003-nat-instance.md)). Um endpoint de gateway do S3, que não
custa nada, tira da NAT o tráfego do bucket que o Ansible usa.

A entrada é um NLB criado pelo Terraform, apontando para os NodePorts do NGINX nos
workers. O IP do cliente é preservado e o TLS termina no NGINX
([ADR 0005](docs/decisoes/0005-nlb-nodeport.md)).

O cluster é kubeadm 1.37 com containerd 2 e Cilium no lugar do kube-proxy, com Hubble
ligado ([ADR 0001](docs/decisoes/0001-kubeadm-em-ec2.md),
[ADR 0007](docs/decisoes/0007-so-e-cni.md)). A plataforma sobe pelo Argo CD no padrão
app-of-apps, com sync-waves para respeitar a ordem das dependências. Cada componente é
um chart Helm com versão fixada
([ADR 0020](docs/decisoes/0020-gitops-argocd-app-of-apps.md)).

Não existe SSH nem bastion. Eu acesso os nós por SSM, a CI assume roles na AWS por OIDC
e as instâncias exigem IMDSv2 ([ADR 0006](docs/decisoes/0006-acesso-e-identidade.md)).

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
tests/            teste de carga em k6
.github/          workflows de CI/CD e segurança
docs/decisoes/    ADRs (uma decisão por arquivo)
```

## Pré-requisitos

- Conta AWS com permissão de administrador, AWS CLI v2 autenticado (`aws login` ou SSO)
  e o [Session Manager plugin](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-working-with-install-plugin.html).
- Terraform ≥ 1.10, Ansible ≥ 2.20 (com `boto3` e `botocore[crt]`), kubectl, Helm, jq.
- Um domínio cujo DNS você controle. No meu caso o pai `eulerazevedo.eng.br` fica na
  Cloudflare e só o subdomínio é delegado ao Route 53.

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

Aqui entra o único passo manual do projeto. A saída do `make bootstrap` mostra quatro
`name_servers`. Cadastre os quatro como registros `NS` do subdomínio no provedor DNS do
domínio pai e confira a delegação:

```bash
dig +short SOA kubeadm.eulerazevedo.eng.br @1.1.1.1   # deve responder awsdns
```

Isso se faz uma vez só, porque a zona fica na stack `bootstrap` e sobrevive ao
`make destroy`. O resto é automático:

```bash
make up        # bootstrap + infra + cluster + platform
make test      # smoke test: DNS, redirect, TLS válido, HSTS, API, balanceamento
```

O `make up` mede e imprime quanto tempo levou (veja [Custos e tempo](#custos-e-tempo)).
`make help` lista os outros alvos.

### Alertas no Telegram (opcional)

Crie um bot com o `@BotFather`, mande uma mensagem para ele e grave o arquivo
`~/.config/kubeadm-gitops-aws/telegram.env`, que fica fora do repositório:

```
TELEGRAM_BOT_TOKEN=...
TELEGRAM_CHAT_ID=...
```

O Ansible cria o Secret do Alertmanager a partir desse arquivo. Sem ele o Alertmanager
sobe do mesmo jeito, só não entrega as mensagens.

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

Grafana, Argo CD e Vault não ficam expostos na internet. O acesso passa por um túnel
SSM até o API server e, de lá, por `kubectl port-forward`.

## Destruir

```bash
make destroy      # salva o TLS, apaga volumes do CSI, cancela spot e destrói a stack infra
make cost-check   # lista o que ainda gera cobrança; falha se sobrar algo da infra
```

A stack `bootstrap` continua existindo e custa cerca de US$ 1,50/mês. Mantê-la evita
repetir a delegação DNS no próximo `make up`.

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

**Tempo do `make up` do zero:** 26 min 14 s na execução gravada no vídeo. A maior parte
vai em três esperas: as instâncias ficarem acessíveis pelo SSM, o Ansible preparar os quatro
nós e o Argo CD convergir a plataforma até o certificado ficar pronto.

O ambiente fica desligado quando não está em uso. Para avaliar, basta `make up`; o
certificado salvo no último `make destroy` é restaurado, então o HTTPS volta válido sem
gastar a cota do Let's Encrypt.

## Segurança

O que existe hoje, por camada:

- **Rede.** Nenhum nó tem IP público, e `0.0.0.0/0` só aparece na entrada do NLB, nas
  portas 80 e 443. Os workers aceitam os NodePorts do ingress apenas quando a origem é o
  security group do NLB.
- **Acesso.** Não há SSH em lugar nenhum: o serviço fica mascarado nos nós e nenhum
  security group abre a porta 22. Tudo passa pelo SSM, com as sessões registradas no
  CloudTrail.
- **CI.** OIDC com trust policy restrita ao repositório, ao evento de PR (role de plan) e
  ao environment protegido (role de apply). Workflows de fork exigem aprovação e as
  actions são fixadas por SHA.
- **Cadeia de suprimentos.** Imagem distroless e não-root, com as imagens base fixadas
  por tag e digest (o Dependabot atualiza as duas). Scan com Trivy que falha em CRITICAL,
  SBOM, proveniência SLSA e assinatura keyless com cosign. No repositório rodam gitleaks,
  CodeQL, dependency review, OpenSSF Scorecard e Dependabot.
- **Cluster.** Secrets criptografados no etcd e audit log no API server. Pod Security
  `restricted` onde é possível e NetworkPolicy default-deny no namespace do app. O app
  não monta token de ServiceAccount. O kubelet serve com certificado assinado pela CA do
  cluster, então o metrics-server valida o TLS.
- **Segredos.** Vault com auto-unseal por KMS e External Secrets. Recovery key, root
  token e senha do Grafana ficam no SSM Parameter Store como SecureString, nunca no Git.

## Decisões e próximos passos

- Cada decisão tem um ADR em [`docs/decisoes/`](docs/decisoes/), com as alternativas que
  considerei e o que cada escolha custa.
- As decisões de escopo e o que eu mudaria para produção estão em
  [`docs/pendencias.md`](docs/pendencias.md).
- Os workflows estão descritos em [`docs/pipelines.md`](docs/pipelines.md).
- Roteiro do vídeo: [`docs/roteiro-video.md`](docs/roteiro-video.md).
