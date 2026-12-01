# Security groups dos nós. Nenhuma regra usa 0.0.0.0/0 na entrada: o
# control plane e os workers só conversam entre si, e os workers só aceitam
# o NodePort do ingress vindo do security group do NLB.
# Não há porta 22: o acesso é por SSM Session Manager.

resource "aws_security_group" "control_plane" {
  name        = "${var.name}-control-plane"
  description = "Control plane do Kubernetes"
  vpc_id      = var.vpc_id
  tags        = { Name = "${var.name}-control-plane" }
}

resource "aws_security_group" "workers" {
  name        = "${var.name}-workers"
  description = "Workers do Kubernetes"
  vpc_id      = var.vpc_id
  tags        = { Name = "${var.name}-workers" }
}

locals {
  sg = {
    cp      = aws_security_group.control_plane.id
    workers = aws_security_group.workers.id
  }

  # Portas que TODOS os nós abrem para TODOS os nós (cp <-> workers e entre si).
  #   10250       kubelet (API do nó: logs, exec, métricas)
  #   8472/udp    VXLAN do Cilium (tráfego pod a pod entre nós)
  #   4240        health check do Cilium
  #   4244        Hubble server (o relay consulta cada nó)
  #   9100        node-exporter (Prometheus coleta pela rede do nó)
  #   9962-9965   métricas do Cilium agent/operator/Hubble
  #   30000-32767 NodePorts (com kube-proxy replacement, um nó encaminha para outro)
  node_to_node = {
    kubelet   = { from = 10250, to = 10250, proto = "tcp" }
    vxlan     = { from = 8472, to = 8472, proto = "udp" }
    cil_hc    = { from = 4240, to = 4240, proto = "tcp" }
    hubble    = { from = 4244, to = 4244, proto = "tcp" }
    node_exp  = { from = 9100, to = 9100, proto = "tcp" }
    cil_metr  = { from = 9962, to = 9965, proto = "tcp" }
    nodeports = { from = 30000, to = 32767, proto = "tcp" }
  }

  # Todas as combinações origem -> destino entre os dois grupos.
  node_pairs = {
    for item in setproduct(keys(local.sg), keys(local.sg), keys(local.node_to_node)) :
    "${item[0]}-to-${item[1]}-${item[2]}" => {
      src  = item[0]
      dst  = item[1]
      rule = local.node_to_node[item[2]]
      name = item[2]
    }
  }

  # Portas do control plane que os workers (e o próprio CP) acessam.
  #   6443        API server
  #   2379-2381   etcd (cliente, peer e métricas)
  #   10257/10259 controller-manager e scheduler (métricas para o Prometheus)
  to_control_plane = {
    apiserver = { from = 6443, to = 6443 }
    etcd      = { from = 2379, to = 2381 }
    ctrl_mgr  = { from = 10257, to = 10257 }
    scheduler = { from = 10259, to = 10259 }
  }

  cp_pairs = {
    for item in setproduct(keys(local.sg), keys(local.to_control_plane)) :
    "${item[0]}-to-cp-${item[1]}" => {
      src  = item[0]
      rule = local.to_control_plane[item[1]]
      name = item[1]
    }
  }
}

resource "aws_vpc_security_group_ingress_rule" "node_to_node" {
  for_each = local.node_pairs

  security_group_id            = local.sg[each.value.dst]
  referenced_security_group_id = local.sg[each.value.src]
  description                  = "${each.value.name} de ${each.value.src}"
  ip_protocol                  = each.value.rule.proto
  from_port                    = each.value.rule.from
  to_port                      = each.value.rule.to
}

resource "aws_vpc_security_group_ingress_rule" "icmp" {
  for_each = { for p in setproduct(keys(local.sg), keys(local.sg)) : "${p[0]}-${p[1]}" => p }

  security_group_id            = local.sg[each.value[1]]
  referenced_security_group_id = local.sg[each.value[0]]
  description                  = "ICMP (health do Cilium) de ${each.value[0]}"
  ip_protocol                  = "icmp"
  from_port                    = -1
  to_port                      = -1
}

resource "aws_vpc_security_group_ingress_rule" "to_control_plane" {
  for_each = local.cp_pairs

  security_group_id            = aws_security_group.control_plane.id
  referenced_security_group_id = local.sg[each.value.src]
  description                  = "${each.value.name} de ${each.value.src}"
  ip_protocol                  = "tcp"
  from_port                    = each.value.rule.from
  to_port                      = each.value.rule.to
}

# Entrada pública: só o NLB, e só nos NodePorts do ingress.
resource "aws_vpc_security_group_ingress_rule" "nlb_to_workers" {
  for_each = toset([for p in var.ingress_node_ports : tostring(p)])

  security_group_id            = aws_security_group.workers.id
  referenced_security_group_id = var.nlb_security_group_id
  description                  = "NodePort ${each.value} do ingress via NLB"
  ip_protocol                  = "tcp"
  from_port                    = tonumber(each.value)
  to_port                      = tonumber(each.value)
}

# Saída liberada (pull de imagens, SSM, Let's Encrypt, APIs da AWS), via NAT.
resource "aws_vpc_security_group_egress_rule" "all" {
  for_each = local.sg

  security_group_id = each.value
  description       = "Saida via NAT"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
}
