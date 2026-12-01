variable "project" {
  description = "Nome do projeto: prefixo dos recursos e valor da tag Project."
  type        = string
  default     = "kubeadm-gitops-aws"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{2,30}$", var.project))
    error_message = "Use só letras minúsculas, números e hífen (3 a 31 caracteres)."
  }
}

variable "region" {
  description = "Região da AWS."
  type        = string
  default     = "us-east-1"
}

variable "domain" {
  description = "Subdomínio delegado ao Route 53 (o domínio pai continua na Cloudflare)."
  type        = string
  default     = "kubeadm.eulerazevedo.eng.br"
}

variable "github_repository" {
  description = "Repositório no formato dono/nome, usado na trust policy do OIDC."
  type        = string
  default     = "eulerazevedo/kubeadm-gitops-aws"

  validation {
    condition     = can(regex("^[A-Za-z0-9-]+/[A-Za-z0-9._-]+$", var.github_repository))
    error_message = "Formato esperado: dono/repositorio."
  }
}

variable "github_owner_id" {
  description = "ID numérico do dono do repositório (gh api users/<dono> --jq .id), parte do sub imutável do OIDC."
  type        = number
  default     = 39208892
}

variable "github_repository_id" {
  description = "ID numérico do repositório (gh api repos/<dono>/<nome> --jq .id), parte do sub imutável do OIDC."
  type        = number
  default     = 1478565175
}

variable "github_environment" {
  description = "Environment protegido do GitHub que pode assumir a role de apply."
  type        = string
  default     = "production"
}

variable "budget_limit_usd" {
  description = "Limite mensal do AWS Budget, em dólares."
  type        = number
  default     = 20

  validation {
    condition     = var.budget_limit_usd > 0
    error_message = "O orçamento precisa ser maior que zero."
  }
}

variable "budget_alert_email" {
  description = "E-mail que recebe os alertas de orçamento (fica só no tfvars local, fora do Git). Vazio = sem alerta."
  type        = string
  default     = ""

  validation {
    condition     = var.budget_alert_email == "" || can(regex("^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$", var.budget_alert_email))
    error_message = "Informe um e-mail válido."
  }
}
