#!/usr/bin/env bash
# Acesso às ferramentas internas. Nada é exposto à internet: o tráfego vai
# por SSM até o API server e de lá por `kubectl port-forward`.
#   ./scripts/tunnel.sh api|grafana|argocd|vault
source "$(dirname "$0")/lib.sh"
ensure_cluster_access

case "${1:-}" in
  api)
    log "túnel do API server ativo em 127.0.0.1:6443 (KUBECONFIG=$KUBECONFIG)" ;;
  grafana)
    log "Grafana em http://127.0.0.1:3000 (usuário admin; senha no SSM $SSM_PREFIX/grafana/admin-password)"
    exec kubectl -n monitoring port-forward svc/kube-prometheus-stack-grafana 3000:80 ;;
  argocd)
    log "Argo CD em https://127.0.0.1:8080 (usuário admin)"
    kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' 2>/dev/null \
      | base64 -d | sed 's/^/senha: /'; echo
    exec kubectl -n argocd port-forward svc/argocd-server 8080:443 ;;
  vault)
    log "Vault em http://127.0.0.1:8200 (root token no SSM $SSM_PREFIX/vault/root-token)"
    exec kubectl -n vault port-forward svc/vault-ui 8200:8200 ;;
  *) die "uso: $0 api|grafana|argocd|vault" ;;
esac
