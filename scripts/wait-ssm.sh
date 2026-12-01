#!/usr/bin/env bash
# Espera todas as instâncias do cluster aparecerem Online no SSM (o Ansible
# conecta por ele). Os nós precisam da NAT para alcançar o endpoint do SSM.
set -euo pipefail
cd "$(dirname "$0")/../terraform/infra"

ids=$(terraform output -json worker_ids | jq -r '.[]'; terraform output -raw control_plane_id)
want=$(echo "$ids" | wc -l | tr -d ' ')

for i in $(seq 1 60); do
  online=0
  for id in $ids; do
    st=$(aws ssm describe-instance-information --filters "Key=InstanceIds,Values=$id" \
      --query 'InstanceInformationList[0].PingStatus' --output text 2>/dev/null || true)
    [ "$st" = "Online" ] && online=$((online + 1))
  done
  echo "ssm: $online/$want nós online"
  [ "$online" -eq "$want" ] && exit 0
  sleep 10
done
echo "ssm: tempo esgotado esperando os nós" >&2
exit 1
