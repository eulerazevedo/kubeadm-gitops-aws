# GitHub Actions autentica na AWS por OIDC: nenhuma access key fica em secret.
# Duas roles:
#   - plan:  somente leitura, para pull requests do próprio repositório;
#   - apply: escrita, só para jobs no environment protegido "production"
#            (o environment só aceita deploy a partir da branch main).

# O GitHub emite o claim "sub" no formato imutável, com os IDs numéricos do dono
# e do repositório: repo:dono@ID/nome@ID:... Se o repositório for apagado e outro
# for criado com o mesmo nome, os IDs mudam e a confiança não é herdada.
locals {
  oidc_host  = "token.actions.githubusercontent.com"
  repo_owner = split("/", var.github_repository)[0]
  repo_name  = split("/", var.github_repository)[1]
  sub_prefix = "repo:${local.repo_owner}@${var.github_owner_id}/${local.repo_name}@${var.github_repository_id}"
  sub_pr     = "${local.sub_prefix}:pull_request"
  sub_deploy = "${local.sub_prefix}:environment:${var.github_environment}"
}

resource "aws_iam_openid_connect_provider" "github" {
  url            = "https://${local.oidc_host}"
  client_id_list = ["sts.amazonaws.com"]
}

data "aws_iam_policy_document" "trust_plan" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github.arn]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.oidc_host}:aud"
      values   = ["sts.amazonaws.com"]
    }
    # PRs vindos de fork não recebem token OIDC com permissão id-token, e o
    # workflow exige aprovação manual para forks; mesmo assim a role aceita
    # apenas o sub de pull_request deste repositório.
    condition {
      test     = "StringEquals"
      variable = "${local.oidc_host}:sub"
      values   = [local.sub_pr]
    }
  }
}

data "aws_iam_policy_document" "trust_apply" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github.arn]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.oidc_host}:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.oidc_host}:sub"
      values   = [local.sub_deploy]
    }
  }
}

# --- Role de plan (PR) --------------------------------------------------------
resource "aws_iam_role" "plan" {
  name                 = "${var.project}-gha-plan"
  assume_role_policy   = data.aws_iam_policy_document.trust_plan.json
  max_session_duration = 3600
}

resource "aws_iam_role_policy_attachment" "plan_readonly" {
  role       = aws_iam_role.plan.name
  policy_arn = "arn:aws:iam::aws:policy/ReadOnlyAccess"
}

# ReadOnlyAccess já permite ler o state. O plan roda com -lock=false, então
# a role não precisa de escrita em lugar nenhum.

# --- Role de apply (main + environment protegido) -----------------------------
resource "aws_iam_role" "apply" {
  name                 = "${var.project}-gha-apply"
  assume_role_policy   = data.aws_iam_policy_document.trust_apply.json
  max_session_duration = 3600
}

# Trade-off documentado em docs/decisoes/0006-acesso-e-identidade.md: a stack
# cria VPC, EC2, IAM, NLB e Route 53, então a role de apply é ampla. O que a
# protege é a trust policy (só environment protegido deste repositório). Em
# produção, o próximo passo seria uma permissions boundary.
resource "aws_iam_role_policy_attachment" "apply_admin" {
  role       = aws_iam_role.apply.name
  policy_arn = "arn:aws:iam::aws:policy/AdministratorAccess"
}
