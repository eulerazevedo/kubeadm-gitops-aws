# 1 control plane (on-demand) + N workers, um por AZ.
# Ubuntu 24.04 LTS (AMI oficial da Canonical, via parâmetro público do SSM).

data "aws_ssm_parameter" "ubuntu" {
  name = "/aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id"
}

locals {
  # Bloco comum de IMDS: v2 obrigatório; hop limit 2 porque pods (EBS CSI,
  # Vault) usam o perfil do nó e o pacote atravessa um salto a mais (veth do
  # pod). O acesso dos demais pods ao IMDS é bloqueado por NetworkPolicy.
  imds_hop_limit = 2

  # Ajustes mínimos no boot; o resto é Ansible.
  user_data = <<-EOT
    #!/bin/bash
    set -euo pipefail
    hostnamectl set-hostname "$(cloud-init query local-hostname)"
  EOT
}

resource "aws_instance" "control_plane" {
  ami                    = data.aws_ssm_parameter.ubuntu.value
  instance_type          = var.control_plane_instance_type
  subnet_id              = var.private_subnet_ids[0]
  vpc_security_group_ids = [aws_security_group.control_plane.id]
  iam_instance_profile   = aws_iam_instance_profile.control_plane.name
  user_data              = local.user_data

  metadata_options {
    http_tokens                 = "required"
    http_put_response_hop_limit = local.imds_hop_limit
    instance_metadata_tags      = "enabled"
  }

  root_block_device {
    volume_type = "gp3"
    volume_size = var.root_volume_gb
    encrypted   = true
  }

  lifecycle {
    ignore_changes = [ami] # nova AMI não deve recriar um nó já em uso
  }

  tags = { Name = "${var.name}-cp-1", Role = "control-plane" }
}

resource "aws_instance" "worker" {
  count = var.worker_count

  ami                    = data.aws_ssm_parameter.ubuntu.value
  instance_type          = var.worker_instance_type
  subnet_id              = var.private_subnet_ids[count.index % length(var.private_subnet_ids)]
  vpc_security_group_ids = [aws_security_group.workers.id]
  iam_instance_profile   = aws_iam_instance_profile.workers.name
  user_data              = local.user_data

  # Spot é opcional (padrão: on-demand). Com spot, a requisição é persistente
  # e a interrupção é "stop": o nó volta ao cluster com o mesmo disco e IP
  # quando a capacidade retorna. Ver docs/decisoes/0004-on-demand-vs-spot.md.
  dynamic "instance_market_options" {
    for_each = var.workers_spot ? [1] : []
    content {
      market_type = "spot"
      spot_options {
        spot_instance_type             = "persistent"
        instance_interruption_behavior = "stop"
      }
    }
  }

  metadata_options {
    http_tokens                 = "required"
    http_put_response_hop_limit = local.imds_hop_limit
    instance_metadata_tags      = "enabled"
  }

  root_block_device {
    volume_type = "gp3"
    volume_size = var.root_volume_gb
    encrypted   = true
  }

  lifecycle {
    ignore_changes = [ami]
  }

  tags = { Name = "${var.name}-worker-${count.index + 1}", Role = "worker" }
}
