variable "name" {
  type = string
}

variable "vpc_id" {
  type = string
}

variable "vpc_cidr" {
  type = string
}

variable "public_subnet_ids" {
  type = list(string)
}

variable "worker_ids" {
  description = "Instâncias registradas como alvo do NLB."
  type        = list(string)
}

variable "http_node_port" {
  type = number
}

variable "https_node_port" {
  type = number
}

variable "zone_id" {
  type = string
}

variable "domain" {
  type = string
}
