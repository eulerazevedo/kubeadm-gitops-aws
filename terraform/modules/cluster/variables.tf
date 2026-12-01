variable "name" {
  description = "Prefixo dos recursos."
  type        = string
}

variable "vpc_id" {
  type = string
}

variable "private_subnet_ids" {
  description = "Sub-redes privadas; os workers são distribuídos nelas em rodízio (um por AZ)."
  type        = list(string)
}

variable "control_plane_instance_type" {
  type = string
}

variable "worker_instance_type" {
  type = string
}

variable "worker_count" {
  type = number

  validation {
    condition     = var.worker_count >= 1 && var.worker_count <= 6
    error_message = "Use entre 1 e 6 workers."
  }
}

variable "workers_spot" {
  description = "true roda os workers em spot (persistente, interrupção stop)."
  type        = bool
}

variable "root_volume_gb" {
  type = number

  validation {
    condition     = var.root_volume_gb >= 20
    error_message = "Use pelo menos 20 GB (imagens de container ocupam espaço)."
  }
}

variable "vault_kms_key_arn" {
  description = "Chave KMS do auto-unseal do Vault (stack bootstrap)."
  type        = string
}

variable "nlb_security_group_id" {
  description = "Security group do NLB, única origem aceita nos NodePorts do ingress."
  type        = string
}

variable "ingress_node_ports" {
  description = "NodePorts HTTP e HTTPS do ingress controller."
  type        = list(number)
}
