# 0002: Duas stacks de Terraform (bootstrap e infra)

- **Status:** aceita
- **Data:** 2026-11-30

## Contexto

O ambiente é descartável: sobe para eu trabalhar ou demonstrar e é destruído em seguida.
Só que algumas coisas não podem ser recriadas a cada ciclo. Os servidores de nomes da
zona delegada são cadastrados à mão na Cloudflare, a CI depende das roles do GitHub
Actions para funcionar, e uma chave KMS só pode ser excluída depois de uma carência de
pelo menos 7 dias.

## Decisão

Separei o Terraform em duas stacks.

- **bootstrap:** zona Route 53 do subdomínio, provider OIDC e roles do GitHub, chave KMS do
  Vault e AWS Budget. É aplicada uma vez e custa cerca de US$ 1,50/mês parada.
- **infra:** VPC, NAT, EC2, NLB e registro DNS. É a única que o `make destroy` atinge.

A infra lê o que precisa da bootstrap pelo nome (`data "aws_route53_zone"` e
`data "aws_kms_alias"`), sem acoplar um state ao outro.

O bucket do state é criado pelo `scripts/state-bucket.sh`. O script é idempotente e
aplica versionamento, criptografia, bloqueio de acesso público e uma política que nega
acesso sem TLS. O lock usa o lockfile nativo do S3 (`use_lockfile`), sem DynamoDB.

## Alternativas consideradas

- **Uma stack só, com `-target` no destroy.** Frágil e fácil de errar.
- **Bucket do state gerenciado pela própria bootstrap.** Exige state local e uma migração
  manual no primeiro uso. O script é mais simples de explicar e de repetir.

## Consequências

- O `make destroy` nunca quebra a delegação DNS nem o acesso da CI.
- O nome do bucket inclui o ID da conta, que é calculado em tempo de execução. Ele não
  aparece em nenhum arquivo do repositório, que é público.
