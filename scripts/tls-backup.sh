#!/usr/bin/env bash
# Guarda e restaura o certificado TLS do app no SSM Parameter Store.
#
# Por quê: o ambiente é destruído e recriado várias vezes, e o Let's Encrypt
# limita a 5 certificados idênticos por semana. Restaurando o Secret antes do
# cert-manager agir, ele reaproveita o certificado ainda válido.
#   ./scripts/tls-backup.sh save|restore
source "$(dirname "$0")/lib.sh"
NS=demo
SECRET=web-tls
PARAM="$SSM_PREFIX/tls/$SECRET"

case "${1:-}" in
  save)
    ensure_cluster_access
    if ! kubectl -n "$NS" get secret "$SECRET" >/dev/null 2>&1; then
      log "sem Secret $SECRET para salvar"; exit 0
    fi
    kubectl -n "$NS" get secret "$SECRET" -o json \
      | jq '{apiVersion, kind, type, data, metadata: {name: .metadata.name, namespace: .metadata.namespace,
             annotations: (.metadata.annotations // {} | with_entries(select(.key | startswith("cert-manager.io/")))),
             labels: (.metadata.labels // {})}}' \
      | gzip -9 | base64 \
      | aws ssm put-parameter --type SecureString --tier Advanced --overwrite --name "$PARAM" --value file:///dev/stdin >/dev/null
    log "certificado salvo em $PARAM" ;;
  restore)
    ensure_cluster_access
    if ! aws ssm get-parameter --name "$PARAM" >/dev/null 2>&1; then
      log "nenhum backup de certificado; o cert-manager vai emitir um novo"; exit 0
    fi
    kubectl create namespace "$NS" --dry-run=client -o yaml | kubectl apply -f - >/dev/null
    if kubectl -n "$NS" get secret "$SECRET" >/dev/null 2>&1; then
      log "Secret $SECRET já existe; nada a restaurar"; exit 0
    fi
    aws ssm get-parameter --with-decryption --name "$PARAM" --query Parameter.Value --output text \
      | base64 -d | gunzip | kubectl apply -f - >/dev/null
    log "certificado restaurado de $PARAM" ;;
  *) die "uso: $0 save|restore" ;;
esac
