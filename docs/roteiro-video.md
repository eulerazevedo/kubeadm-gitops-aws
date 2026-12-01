# Roteiro do vídeo

O vídeo é uma gravação de tela do terminal e do navegador, com legendas em português no
lugar de narração. Todos os comandos rodam de verdade contra a conta AWS e o cluster. Na
edição, só acelerei as esperas longas (o `make up` e o teste de carga) e juntei as cenas.

Para repetir qualquer trecho, os comandos abaixo funcionam a partir da raiz do repositório,
depois de `make up`, com `export KUBECONFIG=$PWD/.kube/config`.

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
mensagem chega no celular. Ao restaurar as réplicas, chega também a mensagem de resolvido.

## 6. Logs

Mostro os pods do Alloy e do Loki e faço duas consultas LogQL pela API: as últimas linhas
do app, de qualquer pod, e a contagem de requisições por código HTTP a partir do log JSON
do NGINX Ingress.

## 7. CI/CD

Abro os workflows e o `gh run list`. Depois mostro:

- a trust policy do OIDC, que restringe ao repositório, aos PRs e ao environment;
- as actions fixadas por SHA;
- os scanners de segurança usados;
- os commits que o próprio pipeline faz para atualizar a tag da imagem (GitOps).

## 8. Interfaces

Abro um navegador com perfil limpo e passo pelas interfaces:

- o app com o cadeado do certificado;
- o Grafana, com o painel do serviço, o tráfego entre serviços (Hubble), os recursos do
  cluster, o Explore do Loki e a lista de regras de alerta;
- o Argo CD, com as aplicações e a árvore de recursos do app.

Grafana e Argo CD são acessados por `kubectl port-forward` sobre o túnel SSM. Nenhum dos
dois fica exposto na internet.

## Encerramento

```bash
make destroy      # salva o certificado, apaga volumes e destrói a stack infra
make cost-check   # confirma que não sobrou nada cobrando, além da bootstrap
```
