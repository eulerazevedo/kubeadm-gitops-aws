# 0004: Workers on-demand por padrão, spot opcional

- **Status:** aceita
- **Data:** 2026-11-30

## Contexto

Spot custa cerca de 70% menos, mas pode ser interrompido. O ambiente fica ligado poucas
horas por vez, quase sempre para uma demonstração.

## Decisão

Workers on-demand por padrão. A variável `workers_spot = true` troca para spot com
requisição persistente e interrupção do tipo stop. Nesse modo o nó para, mantém disco e
IP, e volta sozinho ao cluster quando a capacidade retorna.

## Por que não spot por padrão

A conta não fecha para este uso. A economia real é de uns US$ 0,08/h para 3 workers, o
que dá perto de US$ 2 em 30 horas. Do outro lado está o risco de uma interrupção no meio
de uma demonstração ao vivo.

Tem ainda uma pegadinha operacional. Requisições persistentes sobrevivem ao `terminate`
se não forem canceladas, e a AWS relança a instância. Por isso o `scripts/pre-destroy.sh`
cancela as requisições e o `cost-check` falha se encontrar alguma aberta.

## Consequências

Para um ambiente que fique ligado por mais tempo, como um dev compartilhado, basta ligar
a variável. A perda de 1 worker é tolerada: as réplicas do app ficam espalhadas por nó e
zona, e o Vault mantém quórum com 2 de 3.
