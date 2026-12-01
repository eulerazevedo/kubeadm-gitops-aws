# Pipelines (GitHub Actions)

São cinco workflows em `.github/workflows/`. Aqui eu descrevo o que cada um faz; o porquê
das escolhas está no [ADR 0040](decisoes/0040-ci-cd.md).

| Workflow | Quando roda | O que faz |
|---|---|---|
| `ci.yml` | todo PR e push na `main` | lint, testes, validação de IaC e Kubernetes, varreduras de segurança, `terraform plan` no PR |
| `app.yml` | push na `main` em `app/**`, `charts/web/**` ou no próprio `app.yml`, ou manual | build, scan, push, SBOM, proveniência, assinatura, GitOps, smoke test, DAST |
| `infra.yml` | só manual | `plan`, `apply` ou `destroy` do ambiente, com aprovação no environment `production` |
| `codeql.yml` | PR/push em `app/**` e semanal | SAST do código Go |
| `scorecard.yml` | push na `main`, semanal e mudança de branch protection | OpenSSF Scorecard (práticas de cadeia de suprimentos) |

## Fluxo completo

```mermaid
flowchart LR
  dev([PR]) --> ci

  subgraph ci [ci.yml]
    direction TB
    mud[Detectar mudanças] --> tf[Terraform<br/>fmt, validate, tflint]
    tf --> plan[terraform plan<br/>OIDC role plan]
    mud --> ans[ansible-lint<br/>perfil production]
    mud --> k8s[helm lint<br/>kubeconform]
    mud --> go[go vet, test -race<br/>govulncheck]
    mud --> img[build + Trivy<br/>sem push]
    sec[gitleaks · Trivy config/fs<br/>dependency review]
  end

  ci -->|merge| main[(main)]
  main --> app

  subgraph app [app.yml]
    direction TB
    b[build local] --> s[Trivy image<br/>falha em CRITICAL]
    s --> p[push GHCR<br/>tag = SHA curto]
    p --> a[SBOM · SLSA provenance<br/>cosign keyless]
    a --> g[commit da tag em<br/>charts/web/values.yaml]
    a -.-> dh[espelho Docker Hub<br/>opcional]
    g --> sm[smoke test<br/>versão, TLS, HSTS]
    sm --> z[OWASP ZAP<br/>baseline]
  end

  g -->|push na main| argo[Argo CD]
  argo -->|sync| cluster[(cluster kubeadm)]
  sm -.->|HTTPS| cluster
```

```mermaid
flowchart LR
  op([workflow_dispatch<br/>action, confirm]) --> v[Validar entrada<br/>branch main, confirmação]
  v --> ap{{aprovação<br/>environment production}}
  ap --> oidc[OIDC role apply]
  oidc -->|plan| pl[terraform plan<br/>artifact redigido]
  oidc -->|apply| up[make infra → cluster<br/>→ platform → test]
  oidc -->|destroy| ds[make destroy]
```

## ci.yml

O primeiro job compara o commit com a base (a do PR ou o push anterior) e liga só as
áreas que mudaram. Alterar o próprio `ci.yml` revalida tudo. Os jobs de segurança rodam
sempre, mude o que mudar.

| Job | Ferramentas | Falha quando |
|---|---|---|
| Terraform | `terraform fmt -check`, `init -backend=false` + `validate` nas duas stacks, `tflint` (plugin AWS, `.tflint.hcl`) | formatação, configuração inválida ou aviso do tflint |
| Terraform plan | OIDC com a role de plan, `plan -lock=false` da stack infra | erro no plan (só PR do próprio repositório) |
| Ansible | `ansible-lint` perfil production (`.ansible-lint`), SARIF no code scanning | qualquer violação |
| Helm e Kubernetes | `helm lint --strict`, `helm template` + `kubeconform -strict` (schemas do Kubernetes 1.37 e de CRDs do catálogo datreeio), YAML de `platform/`, versões de `platform/versions.yaml` iguais às das Applications | manifest inválido ou versões divergentes |
| Go | `go mod verify`, `go vet`, `go test -race` com cobertura, `govulncheck` | erro, teste falho ou vulnerabilidade alcançável |
| Imagem | build sem push + `trivy image` | CVE CRITICAL com correção disponível |
| Segredos | gitleaks em todos os commits do PR/push | segredo encontrado |
| Trivy | `trivy config` (Terraform, Helm, manifests, Dockerfile) e `trivy fs` (dependências), SARIF no code scanning | achado HIGH/CRITICAL fora do `.trivyignore` |
| Revisão de dependências | `dependency-review-action` (só em PR) | vulnerabilidade high+ ou licença GPL/AGPL introduzida |

### Por que o plan não vira comentário no PR

O repositório é público e o plan traz ARNs com o ID da conta. Por isso o job summary
mostra só as contagens (criar, alterar, destruir, recriar). O texto completo vai para um
artifact que dura 1 dia, com o ID da conta trocado por `<conta>`. O arquivo binário do
plan nunca sai do runner.

## app.yml

1. **Build e scan.** A imagem é construída localmente, com `SOURCE_DATE_EPOCH` igual à
   data do commit para o build ser reprodutível, e passa pelo Trivy antes de qualquer
   push. O SARIF vai para o code scanning.
2. **Push.** Vai para o GHCR com o `GITHUB_TOKEN`, em duas tags:
   `ghcr.io/eulerazevedo/kubeadm-gitops-aws:<sha7>` e `:sha-<sha>`.
3. **Assinatura.** SBOM CycloneDX (como attestation), proveniência SLSA e assinatura
   keyless com cosign, tudo sobre o digest. O próprio job confere a assinatura em seguida.
4. **Espelho (opcional).** Se existirem a variable `DOCKERHUB_USERNAME` e o secret
   `DOCKERHUB_TOKEN`, o mesmo digest é copiado para o Docker Hub.
5. **GitOps.** Um `sed` ancorado em `^  tag:` troca a tag do `web` em
   `charts/web/values.yaml`. O `github-actions[bot]` faz o commit
   `chore(web): imagem <sha7> [skip ci]` e o push na main. Commits feitos com o
   `GITHUB_TOKEN` não disparam outros workflows.
6. **Smoke test.** Com o domínio no ar, o job espera até 6 min o Argo CD sincronizar
   (`/api/whoami` precisa devolver `app.version` igual à tag) e confere TLS, redirect e
   HSTS. Com o ambiente desligado, pula e deixa um aviso.
7. **DAST.** OWASP ZAP baseline, que é passivo, contra a URL pública. O relatório fica no
   artifact `zap-baseline` e avisos não derrubam o pipeline.

Para verificar uma imagem publicada:

```bash
DIGEST=sha256:...   # do job summary
cosign verify ghcr.io/eulerazevedo/kubeadm-gitops-aws@$DIGEST \
  --certificate-identity https://github.com/eulerazevedo/kubeadm-gitops-aws/.github/workflows/app.yml@refs/heads/main \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
gh attestation verify oci://ghcr.io/eulerazevedo/kubeadm-gitops-aws@$DIGEST \
  --repo eulerazevedo/kubeadm-gitops-aws
```

## infra.yml

Tem duas entradas: `action` (`plan`, `apply` ou `destroy`) e `confirm`, que só vale para
o `destroy` e exige digitar `kubeadm-gitops-aws`. A validação roda antes de pedir a
aprovação. Depois de aprovado no environment `production`, o job assume a role de apply
por OIDC, instala o Terraform, o session-manager-plugin (pacote oficial da AWS, com
checksum conferido) e, no `apply`, o Ansible com hashes. A partir daí ele só chama os
alvos do `Makefile`:

- `apply`: `make infra`, `make cluster`, `make platform`, `make test`;
- `destroy`: `make destroy`;
- `plan`: `terraform plan` da stack infra, com o mesmo cuidado de log do PR.

Se os secrets `TELEGRAM_BOT_TOKEN` e `TELEGRAM_CHAT_ID` existirem, o job gera
`~/.config/kubeadm-gitops-aws/telegram.env` com permissão 600, para o Ansible criar o
Secret do Alertmanager. O arquivo é apagado no fim da execução.

A stack `bootstrap` não passa por aqui. Ela é aplicada só localmente, porque é ela que
cria as roles que a CI usa.

## Local

```bash
pre-commit install          # verificações antes de cada commit
pre-commit run --all-files
make lint                   # lint e testes da CI rodando na máquina
```

O `.pre-commit-config.yaml` fixa cada repositório de hooks pelo SHA: gitleaks, Terraform
(fmt, validate, tflint), ansible-lint, actionlint, zizmor e verificações básicas de YAML e
de arquivos.
