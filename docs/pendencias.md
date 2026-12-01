# Decisões de escopo e próximos passos para produção

Tudo o que o enunciado pede está entregue e funcionando. Este documento trata de outra
coisa: os pontos em que escolhi a opção mais simples ou mais barata de propósito, e o que
eu faria no lugar se este ambiente fosse para produção.

Três restrições guiaram essas escolhas. O enunciado pede 1 master e 3 workers. O ambiente
é recriado do zero várias vezes. E o orçamento que defini foi de US$ 20/mês. Onde a
escolha merecia mais explicação, há um ADR em [`decisoes/`](decisoes/).

## Disponibilidade

| Ponto único de falha | Impacto hoje | O que eu faria em produção |
|---|---|---|
| Control plane único (é o que o enunciado pede) | Se o nó cair, o que já está rodando continua servindo tráfego, mas nada novo é agendado e o etcd não tem réplica. | 3 control planes com etcd empilhado atrás de um NLB interno (`controlPlaneEndpoint` no kubeadm), ou um serviço gerenciado como o EKS. Backup periódico do etcd (`etcdctl snapshot`) para o S3. O [ADR 0001](decisoes/0001-kubeadm-em-ec2.md) descreve a mudança. |
| NAT instance ([ADR 0003](decisoes/0003-nat-instance.md)) | Se ela cair, os nós perdem a saída para a internet: pull de imagens, ACME e SSM. O tráfego de entrada pelo NLB não é afetado. | NAT Gateway gerenciado, um por AZ (cerca de US$ 100/mês para 3 AZs), ou uma NAT instance por AZ em ASG com troca de rota. |
| Vault com 3 réplicas no mesmo cluster | Tolera a perda de 1 nó. Perder o cluster inteiro perde os segredos, que hoje são recriáveis pelo `scripts/vault-init.sh`. | Snapshots do Raft agendados para o S3, ou um Vault/OpenBao dedicado fora do cluster de aplicação. |

## Segurança

**Vault sem TLS no listener.** O tráfego do ESO para o Vault e entre as réplicas do Raft
passa em texto claro dentro do cluster. Dá para fechar isso de dois jeitos: certificados
do cert-manager no listener, ou a criptografia transparente do Cilium (WireGuard) para
todo o tráfego entre nós. Detalhes no [ADR 0024](decisoes/0024-segredos-vault-eso.md).

**Root token do Vault guardado.** Ele fica no SSM como SecureString, o que facilita a
demonstração. Em produção eu o revogaria logo depois da configuração inicial e geraria um
novo só quando precisasse (`vault operator generate-root`), usando a recovery key.

**Permissões da role de apply da CI.** É `AdministratorAccess`, limitada pela trust
policy ao environment `production` deste repositório. O passo seguinte é uma política sob
medida e um *permissions boundary* que impeça a role de criar usuários IAM ou de alterar
a si mesma.

**Credenciais AWS nos nós.** Os workers usam o *instance profile*, então um pod que
alcance o IMDS herda as permissões do nó (EBS CSI e a chave KMS do Vault). O hop limit 2
é necessário para o CSI, e o que protege hoje é a NetworkPolicy default-deny do namespace
do app. O certo é identidade por ServiceAccount: IRSA com um emissor OIDC público para o
cluster kubeadm, ou EKS Pod Identity se o cluster fosse EKS.

**Verificação da assinatura no cluster.** A imagem é assinada com cosign e tem
proveniência SLSA, mas nada no cluster recusa uma imagem sem assinatura. Falta um
admission controller (Kyverno ou o policy-controller do sigstore) exigindo a assinatura
emitida pelo workflow deste repositório.

**Token do bot do Telegram.** Fica fora do Git, num arquivo local que o Ansible
transforma em Secret. O melhor lugar para ele é o Vault, sincronizado pelo ESO como o
segredo do app, com rotação periódica no `@BotFather`.

## Observabilidade

**Métricas HTTP do Hubble.** O Hubble já exporta fluxos, TCP e drops por workload. As
métricas `hubble_http_*` também estão habilitadas, mas só aparecem para o tráfego que
passa pelo proxy L7 do Cilium, e hoje não há nenhuma política L7 aplicada. Por enquanto a
latência e os erros da chamada `web` → `whoami` vêm das métricas do próprio app. O
próximo passo é uma `CiliumNetworkPolicy` com regra HTTP no namespace `demo`.

**Retenção.** O Prometheus guarda 48 h e o Loki grava em filesystem num PVC, com 1
réplica. Em produção os dois iriam para o S3 (Thanos ou Mimir para métricas, o backend S3
do Loki para logs), com retenção definida por política.

## Operação

**Upgrades do Kubernetes.** Não automatizei o `kubeadm upgrade`. O caminho é um playbook
que atualiza o control plane e depois drena e atualiza um worker de cada vez, respeitando
os PDBs que já existem.

**Escala de nós.** O HPA escala pods, mas o número de nós é fixo em 3 workers. Um cluster
que precise crescer usaria o Cluster Autoscaler com ASG, ou o Karpenter.

**Staging separado.** Existe um único ambiente. Com um segundo (outro workspace ou outra
conta), o `terraform apply` passaria por staging antes de produção e o Argo CD promoveria
a imagem de um para o outro.
