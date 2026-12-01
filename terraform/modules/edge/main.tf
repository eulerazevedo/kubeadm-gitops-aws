# Borda: NLB público (80/443) -> NodePorts do NGINX Ingress nos workers,
# e registro alias no topo da zona delegada.
#
# Por que NLB criado pelo Terraform e não Service type=LoadBalancer? Sem o
# cloud-controller-manager da AWS (que o kubeadm não traz), o cluster não cria
# balanceadores sozinho. Um NLB declarado aqui é previsível e explicável.
# O TLS termina no NGINX (cert-manager), não no NLB: o NLB só repassa TCP.

resource "aws_security_group" "nlb" {
  name        = "${var.name}-nlb"
  description = "NLB publico: unica entrada aberta para a internet"
  vpc_id      = var.vpc_id
  tags        = { Name = "${var.name}-nlb" }
}

resource "aws_vpc_security_group_ingress_rule" "nlb_public" {
  for_each = { http = 80, https = 443 }

  security_group_id = aws_security_group.nlb.id
  description       = "${upper(each.key)} publico"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = each.value
  to_port           = each.value
}

resource "aws_vpc_security_group_egress_rule" "nlb_to_vpc" {
  security_group_id = aws_security_group.nlb.id
  description       = "Encaminha para os NodePorts dentro da VPC"
  cidr_ipv4         = var.vpc_cidr
  ip_protocol       = "tcp"
  from_port         = 30000
  to_port           = 32767
}

resource "aws_lb" "this" {
  name                             = var.name
  load_balancer_type               = "network"
  internal                         = false
  subnets                          = var.public_subnet_ids
  security_groups                  = [aws_security_group.nlb.id]
  enable_cross_zone_load_balancing = true
  # Sem proteção contra exclusão: o ambiente é descartável por definição.
  enable_deletion_protection = false
}

locals {
  listeners = {
    http  = { port = 80, node_port = var.http_node_port }
    https = { port = 443, node_port = var.https_node_port }
  }

  attachments = {
    for pair in setproduct(keys(local.listeners), range(length(var.worker_ids))) :
    "${pair[0]}-${pair[1]}" => { listener = pair[0], worker = var.worker_ids[pair[1]] }
  }
}

resource "aws_lb_target_group" "this" {
  for_each = local.listeners

  name        = "${var.name}-${each.key}"
  port        = each.value.node_port
  protocol    = "TCP"
  target_type = "instance" # preserva o IP do cliente
  vpc_id      = var.vpc_id

  # Saída rápida do alvo durante drain/rolling update.
  deregistration_delay = 15

  health_check {
    protocol            = "TCP"
    port                = "traffic-port"
    interval            = 10
    healthy_threshold   = 2
    unhealthy_threshold = 2
  }
}

resource "aws_lb_target_group_attachment" "this" {
  for_each = local.attachments

  target_group_arn = aws_lb_target_group.this[each.value.listener].arn
  target_id        = each.value.worker
}

resource "aws_lb_listener" "this" {
  for_each = local.listeners

  load_balancer_arn = aws_lb.this.arn
  port              = each.value.port
  protocol          = "TCP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.this[each.key].arn
  }
}

resource "aws_route53_record" "apex" {
  zone_id = var.zone_id
  name    = var.domain
  type    = "A"

  alias {
    name                   = aws_lb.this.dns_name
    zone_id                = aws_lb.this.zone_id
    evaluate_target_health = true
  }
}
