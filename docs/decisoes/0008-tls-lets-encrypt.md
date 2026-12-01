# 0008: TLS com Let's Encrypt de produção e backup do certificado

- **Status:** aceita
- **Data:** 2026-11-30

## Contexto

O certificado precisa ser válido no navegador: o de *staging* do Let's Encrypt não é
confiável. Mas o ambiente é recriado várias vezes, e o Let's Encrypt limita a 5
certificados idênticos (mesmo conjunto de nomes) por semana.

## Decisão

- cert-manager com dois ClusterIssuers (`letsencrypt-staging` e `letsencrypt-prod`),
  desafio HTTP-01 pela classe `nginx`, sem e-mail de contato (repositório público). O app
  usa o de produção.
- `make destroy` salva o Secret `web-tls` no SSM Parameter Store (SecureString). O
  Ansible o restaura **antes** de aplicar a Application raiz, e o cert-manager reaproveita
  o certificado enquanto ele for válido (renova faltando 30 dias).
- Redirect HTTP→HTTPS e HSTS no NGINX. O caminho do desafio ACME fica isento do redirect
  enquanto o desafio está ativo.

## Consequências

- Recriar o ambiente várias vezes no mesmo dia não gasta o limite.
- Um alerta dispara se o certificado tiver menos de 14 dias de validade.
- Para testar mudanças de emissão sem risco, troque a anotação do Ingress para
  `letsencrypt-staging`.
