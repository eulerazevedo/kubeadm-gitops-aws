# 0006: Acesso por SSM, OIDC para a CI e IMDSv2 com hop limit 2

- **Status:** aceita
- **Data:** 2026-11-30

## Contexto

São três necessidades de acesso: eu preciso administrar os nós, a CI precisa agir na AWS
e alguns pods (EBS CSI e Vault) precisam de credenciais da AWS. Queria resolver as três
sem abrir portas e sem guardar chaves.

## Decisões

### Sem SSH e sem bastion

Todo acesso aos nós passa pelo SSM Session Manager. O Ansible usa o plugin de conexão
`amazon.aws.aws_ssm`, o `kubectl` usa um port-forward do SSM até o API server, e Grafana,
Argo CD e Vault são acessados com `kubectl port-forward` por cima desse túnel. O serviço
`ssh` fica mascarado nos nós e nenhum security group abre a porta 22. Cada sessão fica
registrada no CloudTrail.

### GitHub Actions com OIDC

Não há access key em secret. A stack bootstrap cria duas roles:

- **plan** (`ReadOnlyAccess`), que só aceita o `sub` de pull request do repositório;
- **apply**, que só aceita o `sub` do environment `production`. O environment exige
  revisão manual e só aceita a branch `main`.

O GitHub emite o `sub` no formato imutável, com os IDs numéricos do dono e do repositório
(`repo:dono@ID/nome@ID:pull_request`). A trust policy confere esse formato. Se alguém
apagar o repositório e criar outro com o mesmo nome, os IDs mudam e a confiança não passa
para o repositório novo. Descobri isso quando o primeiro plan em PR foi recusado pela AWS:
a trust policy ainda esperava o formato antigo, só com o nome.

A role de apply tem `AdministratorAccess`, porque a stack cria IAM, VPC e EC2. Quem a
protege é a trust policy. Em produção o passo seguinte seria uma *permissions boundary*.
PRs de fork precisam de aprovação para rodar e nunca recebem `id-token`.

### IMDSv2 obrigatório com hop limit 2

O EBS CSI e o Vault (auto-unseal com KMS) usam o *instance profile* do nó. Quando a
requisição ao IMDS parte de um pod ela atravessa um salto a mais, o veth, então o hop
limit precisa ser 2. O efeito colateral é que qualquer pod poderia, em tese, pegar as
credenciais do nó. Duas coisas reduzem esse risco:

- o namespace do app tem NetworkPolicy *default-deny* de egress, o que bloqueia
  `169.254.169.254`;
- os perfis são separados por papel. O control plane só tem SSM e o bucket de
  transferência do Ansible; só os workers têm EBS e KMS, e o KMS é restrito à chave do
  Vault.

Em produção, IRSA ou EKS Pod Identity eliminariam a necessidade do hop limit 2.

## Consequências

Nenhuma porta administrativa fica exposta e a CI não guarda segredo de longa duração. O
preço é depender do SSM, que por sua vez depende da NAT (ADR 0003).
