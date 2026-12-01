# Configuração do TFLint usada pela CI (ci.yml), pelo pre-commit e pelo
# scripts/lint.sh. Rode da raiz com: tflint --init && tflint --recursive
config {
  # Módulos locais (terraform/modules/*) são inspecionados junto com as stacks.
  call_module_type = "local"
}

# Regras da linguagem: nomes, tipos de variáveis, versões declaradas etc.
plugin "terraform" {
  enabled = true
  preset  = "recommended"
}

# Regras específicas da AWS: tipos de instância inválidos, AMIs, nomes etc.
plugin "aws" {
  enabled = true
  version = "0.50.0"
  source  = "github.com/terraform-linters/tflint-ruleset-aws"
}
