# Stack "infra": tudo o que é descartável. `make destroy` remove só esta stack.

terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.74"
    }
    local = {
      source  = "hashicorp/local"
      version = "~> 2.9"
    }
  }

  backend "s3" {
    key          = "infra/terraform.tfstate"
    encrypt      = true
    use_lockfile = true
  }
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project   = var.project
      Stack     = "infra"
      ManagedBy = "terraform"
    }
  }
}

# Recursos da stack bootstrap, lidos por nome (sem acoplar os states).
data "aws_route53_zone" "this" {
  name         = var.domain
  private_zone = false
}

data "aws_kms_alias" "vault" {
  name = "alias/${var.project}-vault-unseal"
}

module "network" {
  source = "../modules/network"

  name              = var.project
  region            = var.region
  cidr              = var.vpc_cidr
  az_count          = var.az_count
  nat_instance_type = var.nat_instance_type
}

module "cluster" {
  source = "../modules/cluster"

  name                        = var.project
  vpc_id                      = module.network.vpc_id
  private_subnet_ids          = module.network.private_subnet_ids
  control_plane_instance_type = var.control_plane_instance_type
  worker_instance_type        = var.worker_instance_type
  worker_count                = var.worker_count
  workers_spot                = var.workers_spot
  root_volume_gb              = var.root_volume_gb
  vault_kms_key_arn           = data.aws_kms_alias.vault.target_key_arn
  nlb_security_group_id       = module.edge.security_group_id
  ingress_node_ports          = [var.http_node_port, var.https_node_port]
}

module "edge" {
  source = "../modules/edge"

  name              = var.project
  vpc_id            = module.network.vpc_id
  vpc_cidr          = module.network.vpc_cidr
  public_subnet_ids = module.network.public_subnet_ids
  worker_ids        = module.cluster.worker_ids
  http_node_port    = var.http_node_port
  https_node_port   = var.https_node_port
  zone_id           = data.aws_route53_zone.this.zone_id
  domain            = var.domain
}

# Inventário do Ansible gerado a partir dos outputs (arquivo fora do Git).
resource "local_file" "ansible_inventory" {
  filename        = "${path.module}/../../ansible/inventory/hosts.yml"
  file_permission = "0644"
  content = templatefile("${path.module}/templates/inventory.yml.tftpl", {
    region        = var.region
    bucket        = module.cluster.ssm_transfer_bucket
    control_plane = module.cluster.control_plane
    workers       = module.cluster.workers
    domain        = var.domain
  })
}
