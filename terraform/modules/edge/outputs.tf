output "security_group_id" {
  value = aws_security_group.nlb.id
}

output "nlb_dns_name" {
  value = aws_lb.this.dns_name
}

output "fqdn" {
  value = aws_route53_record.apex.fqdn
}
