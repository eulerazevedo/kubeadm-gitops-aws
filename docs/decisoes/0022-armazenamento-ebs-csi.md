# 0022: Armazenamento com AWS EBS CSI Driver

- **Status:** aceita
- **Data:** 2026-11-30

## Decisão

- Chart oficial `aws-ebs-csi-driver` em `kube-system`, credenciais pelo instance profile
  dos nós via IMDSv2 (hop limit 2 no launch template, configurado no Terraform), sem IRSA.
- StorageClass `gp3` padrão: criptografada, `WaitForFirstConsumer`, `reclaimPolicy: Delete`,
  `allowVolumeExpansion: true`.
- Controller com 1 réplica (economia de ~150 MiB). Volumes já anexados seguem funcionando
  se ele cair; só operações novas esperam o reagendamento.
- DaemonSet do nó apenas nos workers (nenhum PVC roda no control plane).

## Consequências

- Qualquer pod no worker pode usar as permissões do instance profile (EBS, KMS do Vault).
  Aceitável neste laboratório; em produção, IRSA/Pod Identity e políticas mínimas.
- Volumes EBS são presos à AZ. Prometheus, Alertmanager, Loki e as 3 réplicas do Vault
  só podem voltar em nós da AZ onde o volume nasceu. Se os workers estiverem em AZs
  diferentes, um drain pode deixar o pod Pending até haver nó naquela AZ.
- `reclaimPolicy: Delete`: apagar o PVC apaga o volume (dados de laboratório).
