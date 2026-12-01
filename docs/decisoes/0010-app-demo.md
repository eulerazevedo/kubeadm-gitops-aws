# 0010: App de demonstração e chart `web`

- **Status:** aceita
- **Data:** 2026-11-30

## Contexto

O projeto precisa de uma aplicação que torne visível, no navegador e num loop de `curl`, o caminho cliente → F5 NGINX Ingress → app → backend interno, o balanceamento entre pods e nós, o TLS do cert-manager, as métricas no Prometheus e um segredo vindo do Vault. O enunciado sugere `jwilder/whoami` como backend.

## Decisões

1. **App próprio em Go (`app/`)**, só com stdlib + `prometheus/client_golang` v1.25.0. Um binário estático, imagem final distroless de poucos MB, sem shell. Logs JSON com `log/slog` (consumidos pelo Loki), desligamento gracioso no SIGTERM (marca não pronto, espera 5 s, drena por até 20 s) para não perder requisições em drain de nó ou rollout.

2. **Backend `traefik/whoami:v1.12.0` em vez de `jwilder/whoami`.** A imagem `jwilder/whoami` não é atualizada desde abril de 2018 (Docker Hub, tag `latest`), sem tags versionadas nem builds multi-arch. `traefik/whoami` é mantida (v1.12.0, julho de 2026), multi-arch, imagem `scratch`, com endpoint `/health` para probes e flag `--port`, o que permite rodar sem root numa porta alta (8080) com o Service expondo a 80.

3. **Runtime `gcr.io/distroless/static-debian13:nonroot`.** O README do distroless indica Debian 13 como base atual; a variante `-debian12` deixa de ser a recomendada. Build com `golang:1.27.4-trixie`, `CGO_ENABLED=0`, `-trimpath`, cross-compile via `--platform=$BUILDPLATFORM` (buildx multi-arch sem emulação).

4. **Tag da imagem em `values.yaml` (`image.tag`), valor inicial `"dev"`.** A CI reescreve a linha com o SHA do commit e faz commit; o Argo CD sincroniza. `latest` foi evitado por ser mutável. O `appVersion` do Chart não é usado como fonte da tag.

5. **Anotações do F5 NGINX Ingress Controller (`nginx.org/*`)**: `ssl-redirect` e `hsts`. As `nginx.ingress.kubernetes.io/*` pertencem ao ingress-nginx da comunidade, que foi aposentado, e seriam ignoradas.

6. **HTTP-01 com `acme.cert-manager.io/http01-edit-in-place: "true"`.** Segundo a documentação do F5 NGINX, sem edit-in-place o cert-manager cria um Ingress separado para o mesmo host e o controller não serve o desafio. Com edit-in-place, o path `/.well-known/acme-challenge/` é acrescentado ao próprio Ingress e fica isento do redirect HTTPS enquanto o desafio está ativo. Como o pod solver nasce no namespace `demo`, há uma NetworkPolicy liberando o NGINX até ele (porta 8089).

7. **NetworkPolicies default-deny (entrada e saída)** com liberações mínimas: DNS, NGINX e monitoring → web:8080, web → whoami:8080. Efeito colateral intencional: pods não alcançam o IMDS (169.254.169.254).

8. **ExternalSecret em `external-secrets.io/v1`**, atrás de `externalSecret.enabled` (falso até a fase do Vault). O Deployment referencia o Secret `web-demo` com `optional: true`, então funciona antes e depois.

9. **Disponibilidade:** 3 réplicas, `topologySpreadConstraints` por nó e zona com `ScheduleAnyway` (preferência, para não travar drains num cluster pequeno), PDB `minAvailable: 2`, HPA 3–9 a 60% de CPU, sem `replicas` no Deployment quando o HPA está ligado (evita conflito com o Argo CD). Sem limite de CPU, para evitar throttling; limite só de memória.

## Consequências

- O segredo entra por variável de ambiente: rotacioná-lo exige `rollout restart` do `web`. Aceitável para a demo; em produção, montar como arquivo ou usar um reloader.
- A readiness do `web` depende do `whoami`: se o backend cair inteiro, o Ingress responde 502/503 em vez de páginas com erro parcial. Intencional, para a demo mostrar o efeito.
- O cliente HTTP do `web` desliga keep-alive para o `whoami`, para que cada requisição seja balanceada pelo kube-proxy e a alternância de pods apareça na demo. Custa uma conexão TCP por requisição, irrelevante nesse volume.
