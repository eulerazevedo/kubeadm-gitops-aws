# Roteiro do vídeo

O vídeo é uma gravação de tela do terminal e do navegador, com legendas em português no
lugar de narração. Todos os comandos rodam de verdade contra a conta AWS e o cluster. Na
edição, só acelerei as esperas longas (o `make up` e o teste de carga) e juntei as cenas.

Para repetir qualquer trecho, os comandos abaixo funcionam a partir da raiz do repositório,
depois de `make up`, com `export KUBECONFIG=$PWD/.kube/config`.

## Abertura e arquitetura

Depois da vinheta, a arquitetura aparece em seis telas curtas:

1. rede e máquinas;
2. o que roda dentro do cluster;
3. os serviços externos;
4. os fluxos de requisição, entrega, observabilidade e segredos;
5. as quatro etapas do `make up`;
6. a tabela de requisitos do desafio.

## 1. Do zero ao HTTPS

Começo mostrando o repositório e o `make help`, e confirmo que não existe nenhuma instância
do projeto rodando e que o domínio nem resolve. Depois disso, um comando:

```bash
make up
```

As legendas acompanham as etapas conforme elas aparecem no log:

1. **bootstrap**, que já existe, então o Terraform não muda nada;
2. **infra**: VPC, NAT, EC2 e NLB;
3. **Ansible via SSM**: hardening, `kubeadm init`, `join` dos workers, Cilium e Argo CD;
4. **Vault** inicializado;
5. **Argo CD** convergindo a plataforma, até o certificado e o HTTPS responderem.

O Makefile imprime o tempo total no fim. A cena fecha com `make test`.

## 2. Validação e segurança

- Certificado: `openssl s_client` mostra o emissor Let's Encrypt e as datas, e o HTTP
  responde com redirecionamento para HTTPS.
- Balanceamento: dez chamadas a `/api/whoami`, cada uma mostrando o pod do frontend, o nó
  e o pod do backend que atenderam.
- Cluster: `kubectl get nodes`, as Applications do Argo CD e o app (Deployments, HPA, PDB,
  pods espalhados nos workers).
- Rede: as instâncias aparecem só com IP privado.
- Políticas: o namespace `demo` tem Pod Security `restricted` e NetworkPolicy, e o
  `securityContext` do container é somente leitura, sem root e sem capabilities.
- Imagem: `cosign verify` confirma que ela foi assinada pelo workflow deste repositório.
- Vault: em HA com seal `awskms`, e o ExternalSecret do app sincronizado.

## 3. Alta disponibilidade

Um loop em segundo plano faz cerca de 5 requisições por segundo e guarda o código HTTP de
cada uma. Com ele rodando:

1. apago 2 dos 3 pods do frontend de uma vez;
2. faço `kubectl drain` de um worker inteiro, que respeita o PodDisruptionBudget;
3. devolvo o worker com `uncordon`.

No fim, `sort | uniq -c` conta os códigos de todas as requisições feitas durante as falhas.

## 4. Escalabilidade

O `tests/load.js` do k6 sobe a carga até 300 req/s por 5 minutos. A cada 15 segundos olho o
HPA, que sai de 3 réplicas e cresce conforme a CPU passa de 60% do request. Depois mostro
onde os pods novos foram parar e o resumo do k6 (taxa de erro e p95 contra os thresholds).

## 5. Alerta no Telegram

Primeiro mostro o `probe_success` do blackbox exporter e os contadores de notificação do
Alertmanager. Em seguida zero o Deployment do frontend e espero a regra `WebForaDoAr`
disparar, depois de 1 minuto de sonda falhando. O contador de envios ao Telegram sobe e a
mensagem chega ao Telegram. Ao restaurar as réplicas, chega também a mensagem de resolvido.

Um recorte do Telegram mostra as duas mensagens que chegaram: a de disparo e a de
resolvido, com severidade, resumo e horários de início e fim.

## 6. Logs

Mostro os pods do Alloy e do Loki e faço duas consultas LogQL pela API: as últimas linhas
do app, de qualquer pod, e a contagem de requisições por código HTTP a partir do log JSON
do NGINX Ingress.

## 7. CI/CD

No terminal, mostro os workflows e a trust policy do OIDC, presa aos IDs numéricos do dono
e do repositório. Em seguida passo por um pull request de segurança real, com três
mudanças:

- o `sub` imutável do OIDC na trust policy;
- a audience `vault` obrigatória no login do External Secrets;
- uma correção no próprio workflow de plan.

Todos os checks ficam verdes, inclusive o `terraform plan` com a role de leitura, e o merge
só acontece depois disso. O Argo CD aplica a parte do cluster sozinho. No navegador,
mostro o PR, o run do CI, o pipeline do app (build, Trivy, SBOM, SLSA, cosign, bump da
tag, smoke pós-deploy e OWASP ZAP) e o workflow `infra` parado até alguém aprovar no
environment `production`.

## 8. No navegador

Primeiro o site numa janela comum, com cadeado, atualizando para mostrar o balanceamento.
Depois as interfaces, todas por `kubectl port-forward` sobre o túnel SSM e nenhuma exposta
na internet:

- Prometheus: todos os jobs de coleta com `up = 1`, as regras de alerta e uma consulta
  PromQL;
- Alertmanager;
- Grafana: painel do serviço, tráfego entre serviços pelo Hubble (com HTTP L7), recursos
  do cluster e logs no Explore;
- Argo CD: aplicações e árvore de recursos do app.

## 9. Na nuvem

No console da AWS:

- as instâncias, a VPC, o NLB e o target group com os 3 workers saudáveis;
- a zona no Route 53 e os nós gerenciados pelo SSM;
- o Parameter Store, a chave KMS, o provedor OIDC e as roles do IAM;
- o Budget.

No Cloudflare, os quatro registros NS que delegam `kubeadm` ao Route 53. O ID da conta
aparece desfocado.

## Encerramento

```bash
make destroy      # salva o certificado, apaga volumes e destrói a stack infra
make cost-check   # confirma que não sobrou nada cobrando, além da bootstrap
```
