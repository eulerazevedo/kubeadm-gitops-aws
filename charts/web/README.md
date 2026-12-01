# Chart `web`

Implanta a aplicação de demonstração no namespace `demo`:

| Componente | Imagem | Service | Exposição |
|---|---|---|---|
| `web` (frontend, código em [`app/`](../../app)) | `ghcr.io/eulerazevedo/kubeadm-gitops-aws:<image.tag>` | `web:80` → pod `:8080` | Ingress F5 NGINX + TLS (cert-manager) |
| `whoami` (backend interno) | `traefik/whoami:v1.12.0` (fixada por digest) | `whoami:80` → pod `:8080` | somente ClusterIP |

Fluxo: cliente → F5 NGINX Ingress → `web` → `whoami`.

## O que o chart cria

- Deployments `web` e `whoami` (3 réplicas cada), com `topologySpreadConstraints` por nó e por zona (`ScheduleAnyway`), probes de startup/liveness/readiness e `securityContext` compatível com Pod Security Standards **restricted**.
- ServiceAccounts próprias, sem token montado (`automountServiceAccountToken: false`).
- HPA (`autoscaling/v2`) do `web`: 3 a 9 réplicas, 60% de CPU, scale-down estabilizado. Opcional para o `whoami`. Requer metrics-server.
- PodDisruptionBudgets com `minAvailable: 2`.
- Ingress `web` (`ingressClassName: nginx`) com TLS no Secret `web-tls`, emitido pelo cert-manager.
- ServiceMonitor `web` (label `release: kube-prometheus-stack`).
- ExternalSecret `web-demo`, que gera o Secret do app a partir do Vault (`externalSecret.enabled`, ligado por padrão).
- NetworkPolicies: default-deny de entrada e saída, mais as liberações mínimas.

## Pré-requisitos no cluster

- **Namespace `demo` criado pela Application do Argo CD**, não por este chart, com `CreateNamespace=true` e `managedNamespaceMetadata` aplicando os labels do Pod Security Admission:

  ```yaml
  syncPolicy:
    syncOptions:
      - CreateNamespace=true
    managedNamespaceMetadata:
      labels:
        pod-security.kubernetes.io/enforce: restricted
        pod-security.kubernetes.io/audit: restricted
        pod-security.kubernetes.io/warn: restricted
  ```

- F5 NGINX Ingress Controller no namespace `nginx-ingress`, com IngressClass `nginx`.
- cert-manager com o ClusterIssuer `letsencrypt-prod` (ou `letsencrypt-staging`) usando solver HTTP-01 com `ingressClassName: nginx`.
- kube-prometheus-stack no namespace `monitoring` (CRD `ServiceMonitor`).
- External Secrets Operator com o ClusterSecretStore `vault` (só quando `externalSecret.enabled=true`).
- CNI com suporte a NetworkPolicy (Calico, Cilium etc.).

## Valores principais

| Chave | Padrão | Descrição |
|---|---|---|
| `image.tag` | `"dev"` | Tag da imagem do `web`. Reescrita pela CI com o SHA do commit. |
| `web.autoscaling.*` | ligado, 3–9, 60% | HPA do frontend. |
| `whoami.image.tag` | `"v1.12.0"` | Versão do backend (também usada no label de versão). |
| `whoami.image.digest` | `"sha256:…"` | Digest que fixa o conteúdo da imagem. |
| `ingress.host` | `kubeadm.eulerazevedo.eng.br` | Host público. |
| `ingress.clusterIssuer` | `letsencrypt-prod` | ClusterIssuer do cert-manager. |
| `ingress.hsts.maxAge` | `31536000` | `max-age` do HSTS (reduza enquanto valida o TLS). |
| `externalSecret.enabled` | `true` | Cria o ExternalSecret que gera o Secret `web-demo`. |
| `serviceMonitor.enabled` | `true` | Cria o ServiceMonitor. |
| `networkPolicy.enabled` | `true` | Cria as NetworkPolicies. |

A lista completa, comentada, está em [`values.yaml`](values.yaml).

## Atualização da tag pela CI

A tag fica numa linha simples, `  tag: "dev"`, logo abaixo de `image:`. Duas formas de reescrevê-la:

```bash
# yq (mais robusto, mas remove as linhas em branco do arquivo)
yq -i '.image.tag = "'"${GITHUB_SHA}"'"' charts/web/values.yaml

# sed (preserva a formatação; a indentação de 2 espaços só casa com image.tag,
# já que whoami.image.tag tem 4)
sed -i -E 's|^(  tag: ).*|\1"'"${GITHUB_SHA}"'"|' charts/web/values.yaml
```

## Notas de operação

- **HTTP-01 com F5 NGINX**: o Ingress usa `acme.cert-manager.io/http01-edit-in-place: "true"`. O cert-manager acrescenta o path do desafio ao próprio Ingress e o controller isenta esse path do redirect HTTPS enquanto o desafio estiver ativo. Sem isso o cert-manager criaria um segundo Ingress para o mesmo host, que o F5 NGINX não atende. A NetworkPolicy `acme-solver-ingress` libera o NGINX até o pod solver (porta 8089).
- **Readiness do `web` depende do `whoami`**: se todo o backend cair, os pods `web` saem do Service (o liveness não depende do backend, então eles não reiniciam).
- **Segredo do Vault**: entra como variável de ambiente (`DEMO_MESSAGE`), lida só na partida do container. Depois de criar ou rotacionar o segredo, rode `kubectl -n demo rollout restart deploy/web`.
- **IMDS**: o default-deny de egress também bloqueia `169.254.169.254`, impedindo que um pod comprometido leia as credenciais do instance profile do nó.

## Validação local

```bash
helm lint charts/web
helm template web charts/web -n demo | kubeconform -strict -summary \
  -schema-location default \
  -schema-location 'https://raw.githubusercontent.com/datreeio/CRDs-catalog/main/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json'
```
