#!/usr/bin/env bash
# Guarda e restaura o certificado TLS do app no SSM Parameter Store.
#
# Por quê: o ambiente é destruído e recriado várias vezes, e o Let's Encrypt
# limita a 5 certificados idênticos por semana. Restaurando o Secret antes do
# cert-manager agir, ele reaproveita o certificado ainda válido.
#
# A cadeia completa não cabe num parâmetro só (limite de 8 KB), então são três
# SecureStrings: certificado, chave e metadados (anotações do cert-manager,
# necessárias para ele reconhecer o Secret como seu).
#   ./scripts/tls-backup.sh save|restore
source "$(dirname "$0")/lib.sh"
NS=demo
SECRET=web-tls
PARAM="$SSM_PREFIX/tls/$SECRET"

put() { aws ssm put-parameter --type SecureString --tier Advanced --overwrite --name "$1" --value "file://$2" >/dev/null; }
get() { aws ssm get-parameter --with-decryption --name "$1" --query Parameter.Value --output text; }

case "${1:-}" in
  save)
    ensure_cluster_access
    if ! kubectl -n "$NS" get secret "$SECRET" >/dev/null 2>&1; then
      log "sem Secret $SECRET para salvar"; exit 0
    fi
    tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT; chmod 700 "$tmp"
    kubectl -n "$NS" get secret "$SECRET" -o json > "$tmp/s.json"
    jq -r '.data["tls.crt"] | @base64d' "$tmp/s.json" > "$tmp/crt"
    jq -r '.data["tls.key"] | @base64d' "$tmp/s.json" > "$tmp/key"
    jq -c '{annotations: (.metadata.annotations // {} | with_entries(select(.key | startswith("cert-manager.io/")))),
            labels: (.metadata.labels // {})}' "$tmp/s.json" > "$tmp/meta"
    put "$PARAM/crt" "$tmp/crt"; put "$PARAM/key" "$tmp/key"; put "$PARAM/meta" "$tmp/meta"
    log "certificado salvo em $PARAM/{crt,key,meta}" ;;
  restore)
    if ! aws ssm get-parameter --name "$PARAM/crt" >/dev/null 2>&1; then
      log "nenhum backup de certificado; o cert-manager vai emitir um novo"; exit 0
    fi
    ensure_cluster_access
    kubectl create namespace "$NS" --dry-run=client -o yaml | kubectl apply -f - >/dev/null
    if kubectl -n "$NS" get secret "$SECRET" >/dev/null 2>&1; then
      log "Secret $SECRET já existe; nada a restaurar"; exit 0
    fi
    tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT; chmod 700 "$tmp"
    get "$PARAM/crt" > "$tmp/crt"; get "$PARAM/key" > "$tmp/key"; get "$PARAM/meta" > "$tmp/meta"
    if ! openssl x509 -in "$tmp/crt" -noout -checkend $((30*24*3600)) >/dev/null; then
      log "backup vence em menos de 30 dias; deixando o cert-manager emitir um novo"; exit 0
    fi
    kubectl -n "$NS" create secret tls "$SECRET" --cert="$tmp/crt" --key="$tmp/key" \
      --dry-run=client -o json \
      | jq --slurpfile m "$tmp/meta" '.metadata.annotations = $m[0].annotations | .metadata.labels = $m[0].labels' \
      | kubectl apply -f - >/dev/null
    log "certificado restaurado de $PARAM (válido até $(openssl x509 -in "$tmp/crt" -noout -enddate | cut -d= -f2))" ;;
  *) die "uso: $0 save|restore" ;;
esac
