# Stack "bootstrap": tudo o que precisa sobreviver ao `make destroy`.
# Custo parado: ~US$ 0,50 (zona Route 53) + US$ 1 (chave KMS) por mês.

data "aws_caller_identity" "current" {}

# --- DNS ---------------------------------------------------------------------
# A zona fica aqui (e não na stack infra) porque os quatro NS dela são
# cadastrados uma única vez na Cloudflare. Se ela fosse recriada a cada
# `make up`, os NS mudariam e a delegação quebraria.
resource "aws_route53_zone" "this" {
  name          = var.domain
  comment       = "Subdominio delegado pela Cloudflare para ${var.project}"
  force_destroy = false
}

# --- Chave KMS do auto-unseal do Vault --------------------------------------
# Persistente: os dados do Vault são descartados a cada destroy, mas a chave
# não precisa ser, e chaves KMS têm carência mínima de 7 dias para exclusão.
resource "aws_kms_key" "vault" {
  description             = "${var.project}: auto-unseal do Vault"
  enable_key_rotation     = true
  deletion_window_in_days = 7
}

resource "aws_kms_alias" "vault" {
  name          = "alias/${var.project}-vault-unseal"
  target_key_id = aws_kms_key.vault.key_id
}

# --- Orçamento ---------------------------------------------------------------
resource "aws_budgets_budget" "monthly" {
  name         = "${var.project}-monthly"
  budget_type  = "COST"
  limit_amount = tostring(var.budget_limit_usd)
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  # Alertas por e-mail em 50% do gasto real e 100% do previsto.
  dynamic "notification" {
    for_each = var.budget_alert_email == "" ? {} : {
      ACTUAL     = 50
      FORECASTED = 100
    }
    content {
      comparison_operator        = "GREATER_THAN"
      threshold                  = notification.value
      threshold_type             = "PERCENTAGE"
      notification_type          = notification.key
      subscriber_email_addresses = [var.budget_alert_email]
    }
  }
}
