output "zone_id" {
  description = "ID da zona Route 53 do subdomínio."
  value       = aws_route53_zone.this.zone_id
}

output "name_servers" {
  description = "Cadastre estes NS na Cloudflare para delegar o subdomínio."
  value       = aws_route53_zone.this.name_servers
}

output "vault_kms_key_arn" {
  description = "Chave KMS do auto-unseal do Vault."
  value       = aws_kms_key.vault.arn
}

output "gha_plan_role_arn" {
  description = "Role assumida pelo workflow de PR (somente leitura)."
  value       = aws_iam_role.plan.arn
}

output "gha_apply_role_arn" {
  description = "Role assumida pelo workflow de deploy (environment production)."
  value       = aws_iam_role.apply.arn
}
