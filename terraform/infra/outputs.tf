output "url" {
  value = "https://${var.domain}"
}

output "nlb_dns_name" {
  value = module.edge.nlb_dns_name
}

output "control_plane_id" {
  value = module.cluster.control_plane.id
}

output "control_plane_ip" {
  value = module.cluster.control_plane.private_ip
}

output "worker_ids" {
  value = module.cluster.worker_ids
}

output "nat_instance_id" {
  value = module.network.nat_instance_id
}

output "ssm_transfer_bucket" {
  value = module.cluster.ssm_transfer_bucket
}
