#!/usr/bin/env bash
# Espera as Applications do Argo CD ficarem Synced/Healthy e o HTTPS responder.
source "$(dirname "$0")/lib.sh"
ensure_cluster_access
DOMAIN="${DOMAIN:-kubeadm.eulerazevedo.eng.br}"

log "aguardando o Argo CD sincronizar a plataforma"
for i in $(seq 1 90); do
  status=$(kubectl -n argocd get applications -o json \
    | jq -r '.items[] | "\(.metadata.name) \(.status.sync.status // "-") \(.status.health.status // "-")"')
  pending=$(echo "$status" | awk '$2!="Synced" || $3!="Healthy"' | wc -l | tr -d ' ')
  total=$(echo "$status" | wc -l | tr -d ' ')
  echo "  $((total - pending))/$total Applications prontas"
  [ "$pending" = "0" ] && [ "$total" -gt 1 ] && break
  [ "$i" = 90 ] && { echo "$status" | column -t; die "Applications não convergiram"; }
  sleep 20
done
echo "$status" | column -t

log "aguardando certificado e HTTPS"
kubectl -n demo wait certificate --all --for=condition=Ready --timeout=600s
for _ in $(seq 1 30); do
  curl -sf --max-time 5 "https://$DOMAIN/healthz" >/dev/null && { log "https://$DOMAIN no ar"; exit 0; }
  sleep 10
done
die "HTTPS não respondeu"
