# 0023: Observabilidade: métricas, logs, sondas e alertas

- **Status:** aceita
- **Data:** 2026-11-30

## Decisão

**Métricas.** O kube-prometheus-stack traz Prometheus (retenção de 48h, PVC gp3 de 10Gi),
Alertmanager, Grafana sem Ingress (a senha de admin vem do Secret `grafana-admin`),
kube-state-metrics e node-exporter. O `kubeProxy` fica desligado, já que o Cilium
substitui o kube-proxy. etcd, controller-manager e scheduler ficam ligados, e para isso o
Ansible expõe as métricas deles (`bind-address: 0.0.0.0` e
`listen-metrics-urls: http://0.0.0.0:2381`). O Prometheus seleciona ServiceMonitors,
Probes e Rules de qualquer namespace, sem exigir o label `release`.

**Alertas no Telegram.** O Secret `alertmanager-telegram`, com as chaves `bot-token` e
`chat-id`, é criado pelo Ansible e montado no Alertmanager. A configuração o referencia
por `bot_token_file` e `chat_id_file`, suportados desde o Alertmanager 0.31. Assim nenhum
valor sensível vai para o Git, e não preciso de uma etapa de template só para converter o
`chat_id` em inteiro. A mensagem sai em pt-BR, por um template próprio.

**Logs.** Loki em modo monolítico, gravando em filesystem num PVC gp3 de 10Gi, com
retenção de 48h feita pelo compactor. O chart OSS hoje é mantido em
`grafana-community/helm-charts`; o `grafana/loki` passou a ser só do Grafana Enterprise
Logs. A coleta é do Grafana Alloy em DaemonSet (o Promtail foi aposentado), lendo os logs
pela API do Kubernetes, sem hostPath.

**Sondas.** O blackbox-exporter tem um `Probe` para `/` e outro para `/api/whoami` do
domínio público, com TLS verificado. Ele roda no control plane para fugir do *hairpin* do
NLB: com preservação do IP do cliente, um worker não consegue sondar a si mesmo passando
pelo NLB.

**Regras e dashboards.** As regras de alerta próprias ficam em
`platform/manifests/monitoring/`, junto com os dashboards como código (ConfigMaps com
`grafana_dashboard=1`).

## Consequências

- Grafana e Alertmanager dependem dos Secrets `grafana-admin` e `alertmanager-telegram`,
  que o Ansible cria antes de o Argo CD sincronizar. Sem o arquivo local do Telegram, o
  Secret recebe valores provisórios: o Alertmanager sobe, mas não entrega mensagens.
- As métricas `hubble_http_*` e `hubble_dns_*` só existem para o tráfego que passa pelo
  proxy L7 do Cilium. Por isso o chart do app tem duas `CiliumNetworkPolicy`
  (`charts/web/templates/cilium-l7-visibilidade.yaml`): uma para o HTTP de `web` para
  `whoami` e outra para o DNS do namespace `demo`. Elas liberam só o que as NetworkPolicies
  já liberam, então não abrem nada novo. O custo é um salto pelo Envoy do Cilium nessa
  chamada, que no teste de carga não apareceu no p95.
