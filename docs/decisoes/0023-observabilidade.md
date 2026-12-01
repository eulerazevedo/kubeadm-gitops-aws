# 0023: Observabilidade: métricas, logs, sondas e alertas

- **Status:** aceita
- **Data:** 2026-11-30

## Decisão

- **kube-prometheus-stack**: Prometheus (retenção 48h, PVC gp3 10Gi), Alertmanager,
  Grafana sem Ingress (senha de admin vinda do Secret `grafana-admin`), kube-state-metrics
  e node-exporter. `kubeProxy` desligado (Cilium substitui o kube-proxy); etcd,
  controller-manager e scheduler ligados, contando com o Ansible expor as métricas
  (`bind-address: 0.0.0.0` e `listen-metrics-urls: http://0.0.0.0:2381`).
- O Prometheus seleciona ServiceMonitors/Probes/Rules de qualquer namespace (sem exigir
  o label `release`).
- **Alertas no Telegram**: o Secret `alertmanager-telegram` (chaves `bot-token` e
  `chat-id`, criado pelo Ansible) é montado no Alertmanager e referenciado por
  `bot_token_file` e `chat_id_file` (suportado desde o Alertmanager 0.31). Nenhum valor
  sensível no Git e nenhuma etapa de template para converter o `chat_id` em inteiro.
  Mensagem em pt-BR via template próprio.
- **Logs**: Loki monolítico (chart OSS hoje mantido em `grafana-community/helm-charts`;
  o `grafana/loki` passou a ser só do Grafana Enterprise Logs), filesystem em PVC gp3
  10Gi, retenção 48h pelo compactor. Coleta pelo **Grafana Alloy** (Promtail está
  aposentado) em DaemonSet, lendo logs pela API do Kubernetes, sem hostPath.
- **Sondas**: blackbox-exporter com `Probe` para `/` e `/api/whoami` do domínio público,
  TLS verificado. Roda no control plane para evitar o *hairpin* do NLB com preservação
  de IP do cliente (um worker não consegue sondar a si mesmo pelo NLB).
- Regras próprias em `platform/manifests/monitoring/` e dashboards como código
  (ConfigMaps com `grafana_dashboard=1`).

## Consequências

- Sem os Secrets `grafana-admin` e `alertmanager-telegram`, Grafana e Alertmanager não
  sobem (CreateContainerConfigError / volume ausente) até o Ansible criá-los.
- Métricas `hubble_http_*` só aparecem para tráfego que passa pelo proxy L7 do Cilium.
