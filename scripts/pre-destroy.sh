#!/usr/bin/env bash
# Remove o que o cluster criou fora do Terraform antes do `terraform destroy`:
# volumes EBS do CSI driver. Sem isso eles sobrariam cobrando.
# Também cancela requisições spot persistentes (se os workers estiverem em
# spot), para a AWS não relançar instâncias depois do destroy.
source "$(dirname "$0")/lib.sh"

if ensure_cluster_access 2>/dev/null; then
  log "parando o Argo CD (para ele não recriar o que vamos apagar)"
  kubectl -n argocd scale statefulset,deployment --all --replicas=0 >/dev/null 2>&1 || true
  log "apagando PVCs (o CSI driver apaga os volumes EBS)"
  kubectl delete pvc --all -A --wait=false >/dev/null 2>&1 || true
  for _ in $(seq 1 30); do
    n=$(kubectl get pv --no-headers 2>/dev/null | wc -l | tr -d ' ')
    [ "$n" = "0" ] && break
    echo "  aguardando $n volume(s)"; sleep 5
  done
else
  log "cluster inacessível; seguindo com a limpeza direta na AWS"
fi

# Rede de segurança: volumes do CSI que ainda restarem (desanexados).
for vol in $(aws ec2 describe-volumes \
    --filters "Name=tag:Project,Values=$PROJECT" "Name=tag:ManagedBy,Values=ebs-csi" \
    --query 'Volumes[].VolumeId' --output text); do
  state=$(aws ec2 describe-volumes --volume-ids "$vol" --query 'Volumes[0].State' --output text)
  if [ "$state" = "in-use" ]; then
    log "desanexando $vol"; aws ec2 detach-volume --volume-id "$vol" --force >/dev/null
    aws ec2 wait volume-available --volume-ids "$vol"
  fi
  log "apagando volume $vol"; aws ec2 delete-volume --volume-id "$vol"
done

# Requisições spot persistentes das instâncias do projeto.
reqs=$(aws ec2 describe-spot-instance-requests \
  --filters "Name=state,Values=open,active,disabled" \
  --query "SpotInstanceRequests[?Tags[?Key=='Project' && Value=='$PROJECT']].SpotInstanceRequestId" \
  --output text 2>/dev/null || true)
ids=$(cd "$ROOT/terraform/infra" && terraform output -json worker_ids 2>/dev/null | jq -r '.[]' || true)
if [ -n "$ids" ]; then
  more=$(aws ec2 describe-instances --instance-ids $ids \
    --query 'Reservations[].Instances[].SpotInstanceRequestId' --output text 2>/dev/null | tr '\t' ' ' | sed 's/None//g')
  reqs="$reqs $more"
fi
reqs=$(echo "$reqs" | xargs -n1 2>/dev/null | sort -u | xargs)
if [ -n "$reqs" ]; then
  log "cancelando requisições spot: $reqs"
  aws ec2 cancel-spot-instance-requests --spot-instance-request-ids $reqs >/dev/null
fi

# Encerra o túnel local, se houver.
[ -f "$ROOT/.kube/tunnel.pid" ] && kill "$(cat "$ROOT/.kube/tunnel.pid")" 2>/dev/null || true
rm -f "$ROOT/.kube/config" "$ROOT/.kube/tunnel.pid"
log "pré-destroy concluído"
