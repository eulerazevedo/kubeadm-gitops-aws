# 0010: App de demonstração e chart `web`

- **Status:** aceita
- **Data:** 2026-11-30

## Contexto

Eu precisava de uma aplicação que deixasse visível, no navegador e num loop de `curl`, o
caminho inteiro da requisição: cliente → F5 NGINX Ingress → app → backend interno. Ela
também tinha que mostrar o balanceamento entre pods e nós, o TLS do cert-manager, as
métricas no Prometheus e um segredo vindo do Vault. O enunciado sugere o `jwilder/whoami`
como serviço.

## Decisões

1. **App próprio em Go (`app/`).** Usa só a stdlib e o `prometheus/client_golang`
   v1.25.0. O resultado é um binário estático numa imagem distroless de poucos MB, sem
   shell. Os logs saem em JSON pelo `log/slog` e são coletados pelo Loki. No SIGTERM o
   app se marca como não pronto, espera 5 s e drena por até 20 s, para não perder
   requisições num drain de nó ou num rollout. O `whoami` não faz isso sozinho (a
   imagem é `FROM scratch` e sai na hora), então ganhou um `preStop` com a ação nativa
   `sleep` do kubelet. No primeiro teste de HA, sem ele, 1 requisição em 94 voltou 502
   durante o drain; com ele, nenhuma.

2. **Backend `traefik/whoami:v1.12.0` em vez de `jwilder/whoami`.** A `jwilder/whoami`
   não é atualizada desde abril de 2018 (tag `latest` no Docker Hub), não tem tags
   versionadas nem build multi-arch. A `traefik/whoami` é mantida (v1.12.0, de julho de
   2026), é multi-arch, parte de `scratch`, tem endpoint `/health` para as probes e
   aceita a flag `--port`. Isso permite rodar sem root numa porta alta (8080), com o
   Service expondo a 80. No chart ela está fixada por tag e digest.

3. **Runtime `gcr.io/distroless/static-debian13:nonroot`.** O README do distroless
   indica o Debian 13 como base atual, e a variante `-debian12` deixou de ser a
   recomendada. O build usa `golang:1.27.4-trixie`, `CGO_ENABLED=0`, `-trimpath` e
   cross-compile via `--platform=$BUILDPLATFORM`, o que dá buildx multi-arch sem
   emulação. As duas imagens base estão fixadas por tag e digest no Dockerfile, e o
   Dependabot atualiza as duas coisas.

4. **Tag da imagem em `values.yaml` (`image.tag`).** O valor inicial era `"dev"`. A CI
   reescreve a linha com o SHA curto do commit e faz o commit; o Argo CD sincroniza.
   Evitei `latest` por ser mutável. O `appVersion` do Chart não é usado como fonte da tag.

5. **Anotações do F5 NGINX Ingress Controller (`nginx.org/*`)** para `ssl-redirect` e
   `hsts`. As `nginx.ingress.kubernetes.io/*` são do ingress-nginx da comunidade, que foi
   aposentado, e aqui seriam ignoradas.

6. **HTTP-01 com `acme.cert-manager.io/http01-edit-in-place: "true"`.** Pela
   documentação do F5 NGINX, sem o edit-in-place o cert-manager cria um Ingress separado
   para o mesmo host e o controller não serve o desafio. Com ele, o path
   `/.well-known/acme-challenge/` é acrescentado ao próprio Ingress e fica isento do
   redirect HTTPS enquanto o desafio está ativo. O pod solver nasce no namespace `demo`,
   então existe uma NetworkPolicy liberando o NGINX até ele na porta 8089.

7. **NetworkPolicies default-deny, de entrada e de saída,** com as liberações mínimas:
   DNS, NGINX e monitoring → web:8080, e web → whoami:8080. Um efeito colateral que eu
   queria: os pods não alcançam o IMDS (169.254.169.254).

8. **ExternalSecret em `external-secrets.io/v1`,** controlado por
   `externalSecret.enabled`, que está ligado. O Deployment referencia o Secret `web-demo`
   com `optional: true`, então o pod sobe mesmo antes de o segredo existir.

9. **Disponibilidade.** São 3 réplicas com `topologySpreadConstraints` por nó e por
   zona, em `ScheduleAnyway`. É uma preferência e não uma trava, para não prender drains
   num cluster pequeno. O PDB é `minAvailable: 2` e o HPA vai de 3 a 9 réplicas a 60% de
   CPU. Com o HPA ligado o Deployment não declara `replicas`, o que evita briga com o
   Argo CD. Não há limite de CPU, para não ter throttling; só de memória.

## Consequências

- O segredo entra por variável de ambiente, então rotacioná-lo exige um
  `rollout restart` do `web`. Para a demo serve. Em produção eu montaria como arquivo ou
  usaria um reloader.
- A readiness do `web` depende do `whoami`. Se o backend cair inteiro, o Ingress responde
  502/503 em vez de páginas com erro parcial. É intencional, para a demo mostrar o efeito.
- O cliente HTTP do `web` desliga o keep-alive nas chamadas ao `whoami`. Assim cada
  requisição abre uma conexão nova, o Cilium balanceia uma a uma e a alternância de pods
  aparece na demo. Custa uma conexão TCP por requisição, o que é irrelevante nesse volume.
