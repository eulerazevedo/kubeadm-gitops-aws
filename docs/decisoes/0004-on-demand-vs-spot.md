# 0004: Workers on-demand por padrão, spot opcional

- **Status:** aceita
- **Data:** 2026-11-30

## Contexto

Spot custa cerca de 70% menos, mas pode ser interrompido. O ambiente fica ligado poucas
horas, sobretudo para demonstrações.

## Decisão

Workers on-demand por padrão. A variável `workers_spot = true` troca para spot com
requisição **persistente** e interrupção do tipo **stop**: o nó para, mantém disco e IP, e
volta sozinho ao cluster quando a capacidade retorna.

## Por que não spot por padrão

- Economia real: cerca de US$ 0,08/h para 3 workers. Em 30 horas de uso, uns US$ 2.
- Risco: uma interrupção no meio de uma demonstração ao vivo.
- Requisições persistentes sobrevivem ao `terminate` se não forem canceladas, e a AWS
  relança a instância. Por isso `scripts/pre-destroy.sh` cancela as requisições e o
  `cost-check` falha se encontrar alguma aberta.

## Consequências

Para ambientes que ficam ligados por mais tempo (dev compartilhado, por exemplo), basta
ligar a variável. O cluster tolera a perda de 1 worker (ver ADR 0020: a soma dos requests
cabe em 2 workers).
