#!/usr/bin/env bash
# Baixa o kubeconfig e abre o túnel do API server.
#   export KUBECONFIG=$PWD/.kube/config && kubectl get nodes
source "$(dirname "$0")/lib.sh"
rm -f "$KUBECONFIG"
ensure_cluster_access
log "pronto: export KUBECONFIG=$KUBECONFIG"
kubectl get nodes -o wide
