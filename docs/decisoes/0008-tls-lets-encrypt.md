# 0008: TLS com Let's Encrypt de produção e backup do certificado

- **Status:** aceita
- **Data:** 2026-11-30

## Contexto

O certificado precisa ser aceito pelo navegador, e o de *staging* do Let's Encrypt não é.
Ao mesmo tempo, o ambiente é recriado várias vezes e o Let's Encrypt limita a 5
certificados idênticos (mesmo conjunto de nomes) por semana. Sem cuidado, dois dias de
testes esgotariam o limite.

## Decisão

O cert-manager tem dois ClusterIssuers, `letsencrypt-staging` e `letsencrypt-prod`, com
desafio HTTP-01 pela classe `nginx`. Não há e-mail de contato, porque o repositório é
público. O app usa o de produção.

O `make destroy` salva o Secret `web-tls` no SSM Parameter Store como SecureString. Na
subida seguinte o Ansible restaura esse Secret antes de aplicar a Application raiz, e o
cert-manager reaproveita o certificado. Se o backup estiver a menos de 30 dias de vencer,
o script não restaura e deixa o cert-manager emitir um novo.

O NGINX faz o redirect de HTTP para HTTPS e envia HSTS. O caminho do desafio ACME fica
isento do redirect enquanto o desafio está ativo.

## Consequências

- Recriar o ambiente várias vezes no mesmo dia não gasta o limite.
- Um alerta dispara quando o certificado tem menos de 14 dias de validade.
- Para testar mudanças na emissão sem risco, é só trocar a anotação do Ingress para
  `letsencrypt-staging`.
