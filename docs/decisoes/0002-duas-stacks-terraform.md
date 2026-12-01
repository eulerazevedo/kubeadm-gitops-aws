# 0002: Duas stacks de Terraform (bootstrap e infra)

- **Status:** aceita
- **Data:** 2026-11-30

## Contexto

O ambiente é descartável: sobe para trabalhar ou demonstrar e é destruído logo depois.
Mas algumas coisas não podem ser recriadas a cada ciclo: os servidores DNS da zona
delegada (cadastrados à mão na Cloudflare), as roles do GitHub Actions e a chave KMS.

## Decisão

- **bootstrap:** zona Route 53 do subdomínio, provider OIDC e roles do GitHub, chave KMS do
  Vault e AWS Budget. Aplicada uma vez. Custo parado: cerca de US$ 1,50/mês.
- **infra:** VPC, NAT, EC2, NLB e registro DNS. É a única que o `make destroy` atinge.
- A infra lê o que precisa da bootstrap por nome (`data "aws_route53_zone"`,
  `data "aws_kms_alias"`), sem acoplar os states.
- O bucket do state é criado por `scripts/state-bucket.sh` (idempotente, com
  versionamento, criptografia, bloqueio público e política que nega acesso sem TLS).
  O lock usa o lockfile nativo do S3 (`use_lockfile`), sem DynamoDB.

## Alternativas consideradas

- **Uma stack só com `-target` no destroy:** frágil e fácil de errar.
- **Bucket do state gerenciado pela própria bootstrap:** exige state local e migração
  manual no primeiro uso. O script é mais simples de explicar e repetir.

## Consequências

- `make destroy` nunca quebra a delegação DNS nem o acesso da CI.
- O nome do bucket inclui o ID da conta, que é calculado em tempo de execução e nunca
  aparece no repositório público.
