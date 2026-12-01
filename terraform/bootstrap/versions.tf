terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.74"
    }
  }

  # Configuração parcial: bucket e região vêm de backend.hcl, gerado por
  # scripts/state-bucket.sh (o bucket do state não pode ser criado por esta
  # mesma stack, porque ele precisa existir antes do `terraform init`).
  backend "s3" {
    key          = "bootstrap/terraform.tfstate"
    encrypt      = true
    use_lockfile = true
  }
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project   = var.project
      Stack     = "bootstrap"
      ManagedBy = "terraform"
    }
  }
}
