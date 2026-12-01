# Instância NAT (t4g.nano, ~US$ 3/mês) no lugar do NAT Gateway (~US$ 33/mês
# + tráfego). Trade-off documentado em docs/decisoes/0003-nat-instance.md:
# ela é ponto único de falha para o tráfego de SAÍDA (pull de imagens,
# SSM, atualizações). O tráfego de ENTRADA (NLB -> workers) não depende dela.

data "aws_ssm_parameter" "al2023_arm64" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-arm64"
}

resource "aws_security_group" "nat" {
  name        = "${var.name}-nat"
  description = "NAT: aceita trafego da VPC e sai para a internet"
  vpc_id      = aws_vpc.this.id
  tags        = { Name = "${var.name}-nat" }
}

resource "aws_vpc_security_group_ingress_rule" "nat_from_vpc" {
  security_group_id = aws_security_group.nat.id
  description       = "Trafego das sub-redes privadas"
  cidr_ipv4         = var.cidr
  ip_protocol       = "-1"
}

resource "aws_vpc_security_group_egress_rule" "nat_out" {
  security_group_id = aws_security_group.nat.id
  description       = "Saida para a internet"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
}

resource "aws_iam_role" "nat" {
  name = "${var.name}-nat"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "nat_ssm" {
  role       = aws_iam_role.nat.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "nat" {
  name = "${var.name}-nat"
  role = aws_iam_role.nat.name
}

resource "aws_instance" "nat" {
  ami                         = data.aws_ssm_parameter.al2023_arm64.value
  instance_type               = var.nat_instance_type
  subnet_id                   = aws_subnet.public[0].id
  vpc_security_group_ids      = [aws_security_group.nat.id]
  iam_instance_profile        = aws_iam_instance_profile.nat.name
  associate_public_ip_address = true
  source_dest_check           = false # obrigatório para encaminhar pacotes de outras máquinas

  metadata_options {
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  root_block_device {
    volume_type = "gp3"
    volume_size = 8
    encrypted   = true
  }

  # Encaminhamento de IP + masquerade com nftables (nativo do AL2023).
  user_data = <<-EOT
    #!/bin/bash
    set -euo pipefail
    # 512 MB de RAM não bastam para o dnf resolver dependências: swap
    # temporário só durante a instalação.
    fallocate -l 1G /swapfile && chmod 600 /swapfile && mkswap /swapfile && swapon /swapfile
    dnf install -y --setopt=install_weak_deps=False nftables
    swapoff /swapfile && rm -f /swapfile
    mkdir -p /etc/nftables
    echo 'net.ipv4.ip_forward = 1' > /etc/sysctl.d/90-nat.conf
    sysctl --system
    IFACE=$(ip route show default | awk '{print $5; exit}')
    cat > /etc/nftables/nat.nft <<NFT
    table ip nat {
      chain postrouting {
        type nat hook postrouting priority srcnat; policy accept;
        ip saddr ${var.cidr} oifname "$IFACE" masquerade
      }
    }
    NFT
    echo 'include "/etc/nftables/nat.nft"' >> /etc/sysconfig/nftables.conf
    systemctl enable --now nftables
  EOT

  user_data_replace_on_change = true

  tags = { Name = "${var.name}-nat", Role = "nat" }
}
