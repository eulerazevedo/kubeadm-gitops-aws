# 0006: Acesso por SSM, OIDC para a CI e IMDSv2 com hop limit 2

- **Status:** aceita
- **Data:** 2026-11-30

## Contexto

Precisamos administrar os nós, deixar a CI agir na AWS e permitir que alguns pods
(EBS CSI, Vault) usem credenciais da AWS, sem abrir portas nem guardar chaves.

## Decisões

### Sem SSH e sem bastion
Todo acesso aos nós é pelo **SSM Session Manager**: o Ansible usa o plugin de conexão
`amazon.aws.aws_ssm`, o `kubectl` usa port-forward do SSM até o API server, e Grafana,
Argo CD e Vault usam `kubectl port-forward` sobre esse túnel. O serviço `ssh` fica
mascarado nos nós e nenhum security group abre a porta 22. Cada sessão fica registrada
no CloudTrail.

### GitHub Actions com OIDC
Nenhuma access key em secret. Duas roles na stack bootstrap:
- **plan** (`ReadOnlyAccess`): só aceita o `sub` `repo:<repo>:pull_request`;
- **apply**: só aceita `repo:<repo>:environment:production`. O environment exige revisão
  manual e só aceita a branch `main`.

A role de apply tem `AdministratorAccess`, porque a stack cria IAM, VPC e EC2. O que a
protege é a trust policy. Em produção, o próximo passo é uma *permissions boundary*.
PRs de fork exigem aprovação para rodar e nunca recebem `id-token`.

### IMDSv2 obrigatório com hop limit 2
O EBS CSI e o Vault (auto-unseal com KMS) usam o *instance profile* do nó. Partindo de um
pod, a requisição ao IMDS atravessa um salto a mais (veth), então o hop limit precisa ser 2.
O trade-off é que qualquer pod poderia, em tese, pegar as credenciais do nó. Mitigações:
- os namespaces de aplicação têm NetworkPolicy *default-deny* de egress, o que bloqueia
  `169.254.169.254`;
- os perfis são separados por papel: o control plane só tem SSM, e só os workers têm EBS e
  KMS (restrito à chave do Vault).

Em produção, IRSA ou EKS Pod Identity eliminariam o hop limit 2.

## Consequências

Zero portas administrativas expostas e zero segredos de longa duração na CI. O preço é a
dependência do SSM, que por sua vez depende da NAT (ADR 0003).
