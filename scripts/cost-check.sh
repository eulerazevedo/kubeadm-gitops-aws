#!/usr/bin/env bash
# Lista tudo do projeto que ainda gera cobrança e FALHA se sobrou algo da
# stack infra. O que é da bootstrap (zona, KMS, bucket do state) é esperado.
source "$(dirname "$0")/lib.sh"
fail=0

# Sem credencial válida, toda consulta "volta vazia" e o check passaria em
# falso. Por isso a sessão é conferida antes, e cada consulta que falha
# conta como falha, nunca como "nada".
aws sts get-caller-identity >/dev/null 2>&1 \
  || die "sem sessão válida na AWS (rode 'aws login'); nada foi conferido"

check() { # rótulo, comando que imprime ids (vazio = ok)
  local label="$1"; shift
  local raw out
  if ! raw=$("$@" 2>&1); then
    printf '  \033[31m✗ %-28s\033[0m consulta falhou: %s\n' "$label" "$(echo "$raw" | tail -1)"; fail=1
    return
  fi
  out=$(echo "$raw" | tr '\t' '\n' | sed '/^None$/d;/^$/d')
  if [ -n "$out" ]; then
    printf '  \033[31m✗ %-28s\033[0m %s\n' "$label" "$(echo "$out" | xargs)"; fail=1
  else
    printf '  \033[32m✓ %-28s\033[0m nada\n' "$label"
  fi
}

tag="Name=tag:Project,Values=$PROJECT"
log "recursos da infra (devem estar vazios com o ambiente desligado)"
check "instâncias EC2" aws ec2 describe-instances --filters "$tag" \
  "Name=instance-state-name,Values=pending,running,stopping,stopped" \
  --query 'Reservations[].Instances[].InstanceId' --output text
check "volumes EBS" aws ec2 describe-volumes --filters "$tag" --query 'Volumes[].VolumeId' --output text
check "requisições spot abertas" aws ec2 describe-spot-instance-requests \
  --filters "Name=state,Values=open,active,disabled" \
  --query "SpotInstanceRequests[?Tags[?Key=='Project' && Value=='$PROJECT']].SpotInstanceRequestId" --output text
check "load balancers" aws elbv2 describe-load-balancers \
  --query "LoadBalancers[?starts_with(LoadBalancerName, '$PROJECT')].LoadBalancerName" --output text
check "IPs elásticos/públicos" aws ec2 describe-addresses --filters "$tag" --query 'Addresses[].PublicIp' --output text
check "NAT gateways" aws ec2 describe-nat-gateways --filter "$tag" "Name=state,Values=pending,available" \
  --query 'NatGateways[].NatGatewayId' --output text
check "VPCs" aws ec2 describe-vpcs --filters "$tag" --query 'Vpcs[].VpcId' --output text
check "snapshots" aws ec2 describe-snapshots --owner-ids self --filters "$tag" --query 'Snapshots[].SnapshotId' --output text

log "recursos persistentes da bootstrap (esperados, custo ~US\$ 1,50/mês)"
aws route53 list-hosted-zones --query "HostedZones[?Name=='kubeadm.eulerazevedo.eng.br.'].[Id,Name]" --output text | sed 's/^/  · zona /'
aws kms list-aliases --query "Aliases[?AliasName=='alias/$PROJECT-vault-unseal'].AliasName" --output text | sed 's/^/  · kms /'
aws s3api list-buckets --query "Buckets[?starts_with(Name, '$PROJECT-tfstate')].Name" --output text | sed -E 's/[0-9]{12}/<conta>/; s/^/  · bucket /'

if [ "$fail" -ne 0 ]; then
  echo; die "ainda há recursos da infra gerando cobrança, ou alguma consulta falhou"
fi
log "nenhuma sobra da infra"
