variable "project" {
  description = "Nome do projeto: prefixo dos recursos e tag Project."
  type        = string
  default     = "kubeadm-gitops-aws"
}

variable "region" {
  type    = string
  default = "us-east-1"
}

variable "domain" {
  description = "Subdomínio público do serviço (zona criada na stack bootstrap)."
  type        = string
  default     = "kubeadm.eulerazevedo.eng.br"
}

variable "vpc_cidr" {
  type    = string
  default = "10.20.0.0/16"
}

variable "az_count" {
  type    = number
  default = 3
}

variable "control_plane_instance_type" {
  description = "Tipo da instância do control plane (mínimo do kubeadm: 2 vCPU, 2 GB)."
  type        = string
  default     = "t3.medium"

  validation {
    condition     = can(regex("^[a-z][a-z0-9]*\\.[a-z0-9]+$", var.control_plane_instance_type))
    error_message = "Tipo de instância inválido."
  }
}

variable "worker_instance_type" {
  type    = string
  default = "t3.medium"

  validation {
    condition     = can(regex("^[a-z][a-z0-9]*\\.[a-z0-9]+$", var.worker_instance_type))
    error_message = "Tipo de instância inválido."
  }
}

variable "worker_count" {
  type    = number
  default = 3
}

variable "workers_spot" {
  description = "Workers em spot. Padrão false: a economia (~US$ 0,08/h) não compensa o risco de interrupção num ambiente de demonstração."
  type        = bool
  default     = false
}

variable "nat_instance_type" {
  type    = string
  default = "t4g.nano"
}

variable "root_volume_gb" {
  type    = number
  default = 30
}

variable "http_node_port" {
  type    = number
  default = 30080

  validation {
    condition     = var.http_node_port >= 30000 && var.http_node_port <= 32767
    error_message = "NodePort precisa estar entre 30000 e 32767."
  }
}

variable "https_node_port" {
  type    = number
  default = 30443

  validation {
    condition     = var.https_node_port >= 30000 && var.https_node_port <= 32767
    error_message = "NodePort precisa estar entre 30000 e 32767."
  }
}
