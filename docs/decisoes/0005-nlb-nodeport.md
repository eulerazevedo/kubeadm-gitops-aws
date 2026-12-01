# 0005: NLB criado pelo Terraform apontando para NodePorts

- **Status:** aceita
- **Data:** 2026-11-30

## Contexto

Com kubeadm não há cloud-controller-manager da AWS, então um Service
`type: LoadBalancer` fica em `Pending` para sempre.

## Decisão

- O Terraform cria um NLB público (80/443, cross-zone) com alvos do tipo `instance` nos
  três workers, nas portas 30080 e 30443.
- O F5 NGINX Ingress roda como DaemonSet nos workers, com Service NodePort fixo e
  `externalTrafficPolicy: Local`: o IP real do cliente chega ao NGINX e cada worker só
  recebe tráfego se tiver um NGINX saudável (health check do NLB).
- O TLS termina no NGINX (certificado do cert-manager). O NLB só repassa TCP.
- O NLB tem security group próprio. Os workers aceitam os NodePorts **só** vindos desse
  security group: `0.0.0.0/0` aparece apenas na entrada do NLB.
- Registro alias `A` no topo da zona delegada apontando para o NLB.

## Alternativas consideradas

- **AWS Load Balancer Controller + cloud-provider-aws:** mais "nativo", porém mais peças,
  IRSA ou permissões amplas nos nós e mais memória.
- **TLS no NLB com ACM:** tira do cluster a demonstração do cert-manager/Let's Encrypt.
- **ingress-nginx da comunidade:** aposentado em março de 2026. Usamos o NGINX Ingress
  Controller mantido pela F5 (`nginx/kubernetes-ingress`).

## Consequências

- Escalar workers exige `terraform apply` (o alvo do NLB é declarado). Em troca, tudo é
  explícito e fácil de explicar.
- Drain de um worker: o health check tira o nó do NLB em cerca de 20 s e o
  `deregistration_delay` de 15 s drena as conexões.
