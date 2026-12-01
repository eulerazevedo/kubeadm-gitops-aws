variable "name" {
  description = "Prefixo dos recursos."
  type        = string
}

variable "region" {
  description = "Região (usada no nome do endpoint S3)."
  type        = string
}

variable "cidr" {
  description = "CIDR da VPC."
  type        = string

  validation {
    condition     = can(cidrnetmask(var.cidr)) && tonumber(split("/", var.cidr)[1]) <= 20
    error_message = "Informe um CIDR IPv4 válido com prefixo /20 ou maior (ex.: 10.20.0.0/16)."
  }
}

variable "az_count" {
  description = "Quantidade de zonas de disponibilidade."
  type        = number

  validation {
    condition     = var.az_count >= 2 && var.az_count <= 4
    error_message = "Use entre 2 e 4 AZs."
  }
}

variable "nat_instance_type" {
  description = "Tipo da instância NAT (arm64)."
  type        = string
}
