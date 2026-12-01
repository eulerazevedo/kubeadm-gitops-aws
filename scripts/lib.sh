#!/usr/bin/env bash
# Funções comuns dos scripts. Uso: source "$(dirname "$0")/lib.sh"
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROJECT="${PROJECT:-kubeadm-gitops-aws}"
export AWS_REGION="${AWS_REGION:-us-east-1}"
export KUBECONFIG="$ROOT/.kube/config"
SSM_PREFIX="/$PROJECT"

log() { printf '\033[36m==>\033[0m %s\n' "$*"; }
die() { printf '\033[31merro:\033[0m %s\n' "$*" >&2; exit 1; }

tf_out() { (cd "$ROOT/terraform/infra" && terraform output -raw "$1"); }

# Encerra o túnel local para o API server. Mata também o session-manager-plugin,
# que sobrevive ao processo do AWS CLI e continuaria escutando a 6443 presa a uma
# instância que já não existe.
stop_tunnel() {
  [ -f "$ROOT/.kube/tunnel.pid" ] && kill "$(cat "$ROOT/.kube/tunnel.pid")" 2>/dev/null || true
  pkill -f '"localPortNumber":\["6443"\]' 2>/dev/null || true
  lsof -tiTCP:6443 -sTCP:LISTEN 2>/dev/null | xargs -r kill 2>/dev/null || true
  rm -f "$ROOT/.kube/tunnel.pid" "$ROOT/.kube/tunnel.target"
}

# Sobe (se ainda não estiver de pé) um port-forward SSM para o API server do
# control plane em 127.0.0.1:6443. Nenhuma porta do cluster fica pública.
# O túnel guarda o ID da instância que atende; se o control plane mudou (o
# ambiente foi recriado), o túnel antigo é descartado e um novo é aberto.
ensure_tunnel() {
  local cp; cp="$(tf_out control_plane_id)"
  if nc -z 127.0.0.1 6443 2>/dev/null; then
    [ "$(cat "$ROOT/.kube/tunnel.target" 2>/dev/null)" = "$cp" ] && return 0
    log "túnel existente aponta para outra instância; reabrindo"
    stop_tunnel
    for _ in $(seq 1 10); do nc -z 127.0.0.1 6443 2>/dev/null || break; sleep 1; done
  fi
  log "abrindo túnel SSM para o API server ($cp -> 127.0.0.1:6443)"
  mkdir -p "$ROOT/.kube"
  nohup aws ssm start-session --target "$cp" \
    --document-name AWS-StartPortForwardingSession \
    --parameters '{"portNumber":["6443"],"localPortNumber":["6443"]}' \
    >"$ROOT/.kube/tunnel.log" 2>&1 &
  echo $! >"$ROOT/.kube/tunnel.pid"
  echo "$cp" >"$ROOT/.kube/tunnel.target"
  for _ in $(seq 1 30); do nc -z 127.0.0.1 6443 2>/dev/null && return 0; sleep 1; done
  die "túnel não abriu (veja .kube/tunnel.log)"
}

# Baixa o admin.conf pelo bucket de transferência do SSM (o conteúdo é maior
# que o limite de saída do send-command) e aponta para o túnel local.
ensure_kubeconfig() {
  [ -s "$KUBECONFIG" ] && return 0
  local cp bucket prefix cmd
  cp="$(tf_out control_plane_id)"; bucket="$(tf_out ssm_transfer_bucket)"
  prefix="kubeconfig-$(date +%s)"
  log "copiando kubeconfig do control plane"
  # O agente do SSM grava a saída completa do comando no bucket (o nó não
  # precisa do AWS CLI, e a saída inline do SSM é limitada a 2500 caracteres).
  cmd=$(aws ssm send-command --instance-ids "$cp" --document-name AWS-RunShellScript \
    --parameters 'commands=["cat /etc/kubernetes/admin.conf"]' \
    --output-s3-bucket-name "$bucket" --output-s3-key-prefix "$prefix" \
    --query Command.CommandId --output text)
  aws ssm wait command-executed --command-id "$cmd" --instance-id "$cp"
  mkdir -p "$ROOT/.kube"; umask 077
  aws s3 cp "s3://$bucket/$prefix/$cmd/$cp/awsrunShellScript/0.awsrunShellScript/stdout" \
    "$KUBECONFIG" --only-show-errors
  aws s3 rm "s3://$bucket/$prefix" --recursive --only-show-errors
  # O certificado do API server inclui 127.0.0.1 (certSANs no kubeadm).
  sed -i.bak -E 's#server: https://[^ ]+#server: https://127.0.0.1:6443#' "$KUBECONFIG" && rm -f "$KUBECONFIG.bak"
}

ensure_cluster_access() { ensure_kubeconfig; ensure_tunnel; kubectl version >/dev/null; }
