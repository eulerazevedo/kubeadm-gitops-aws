# 0022: Armazenamento com AWS EBS CSI Driver

- **Status:** aceita
- **Data:** 2026-11-30

## Decisão

Uso o chart oficial `aws-ebs-csi-driver` em `kube-system`. As credenciais vêm do instance
profile dos nós via IMDSv2, sem IRSA, e é por isso que o Terraform configura hop limit 2
nas instâncias.

A StorageClass padrão é a `gp3`: criptografada, `WaitForFirstConsumer`,
`reclaimPolicy: Delete` e `allowVolumeExpansion: true`.

O controller roda com 1 réplica, o que economiza uns 150 MiB. Se ele cair, os volumes já
anexados seguem funcionando e só as operações novas esperam o reagendamento. O DaemonSet
do nó roda apenas nos workers, porque nenhum PVC é usado no control plane.

## Consequências

- Qualquer pod num worker pode, em tese, usar as permissões do instance profile (EBS e a
  chave KMS do Vault). Aceito isso neste ambiente. Em produção seria IRSA ou Pod Identity,
  com políticas mínimas.
- Volumes EBS são presos à AZ. Prometheus, Alertmanager, Loki e as 3 réplicas do Vault só
  voltam em nós da AZ onde o volume nasceu. Como há um worker por AZ, o drain de um worker
  deixa esses pods em Pending até o nó voltar.
- Com `reclaimPolicy: Delete`, apagar o PVC apaga o volume. O `make destroy` conta com
  isso para não deixar volume cobrando.
