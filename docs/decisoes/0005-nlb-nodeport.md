# 0005: NLB criado pelo Terraform apontando para NodePorts

- **Status:** aceita
- **Data:** 2026-11-30

## Contexto

Com kubeadm não há cloud-controller-manager da AWS. Sem ele, um Service
`type: LoadBalancer` fica em `Pending` para sempre.

## Decisão

O Terraform cria um NLB público (80/443, cross-zone) com alvos do tipo `instance` nos
três workers, nas portas 30080 e 30443. Um registro alias `A` no topo da zona delegada
aponta para ele.

O F5 NGINX Ingress roda como DaemonSet nos workers, com Service NodePort fixo e
`externalTrafficPolicy: Local`. Com isso o IP real do cliente chega ao NGINX, e um worker
só recebe tráfego se tiver um NGINX saudável, porque é isso que o health check do NLB
testa.

O TLS termina no NGINX, com o certificado do cert-manager. O NLB só repassa TCP.

O NLB tem security group próprio, e os workers aceitam os NodePorts do ingress só quando
a origem é esse security group. O `0.0.0.0/0` aparece apenas na entrada do NLB.

## Alternativas consideradas

- **AWS Load Balancer Controller + cloud-provider-aws.** É o caminho mais "nativo", mas
  traz mais peças, pede IRSA ou permissões amplas nos nós e consome mais memória.
- **TLS no NLB com ACM.** Tiraria do cluster a demonstração do cert-manager com Let's
  Encrypt, que o enunciado sugere.
- **ingress-nginx da comunidade.** Foi aposentado em março de 2026. Usei o NGINX Ingress
  Controller mantido pela F5 (`nginx/kubernetes-ingress`).

## Consequências

- Escalar workers exige um `terraform apply`, porque os alvos do NLB são declarados. Em
  troca, tudo fica explícito e fácil de explicar.
- No drain de um worker, o health check tira o nó do NLB em cerca de 20 s e o
  `deregistration_delay` de 15 s drena as conexões.
