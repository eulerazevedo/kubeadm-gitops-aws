#!/usr/bin/env bash
# Cria (de forma idempotente) o bucket S3 do Terraform state e gera os
# arquivos backend.hcl das duas stacks.
#
# Por que um script e não Terraform? O bucket precisa existir antes do
# `terraform init` de qualquer stack. Gerenciá-lo dentro da própria stack
# exigiria state local e migração manual; um script curto e idempotente é
# mais simples de explicar e de repetir.
set -euo pipefail

PROJECT="${PROJECT:-kubeadm-gitops-aws}"
REGION="${AWS_REGION:-us-east-1}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

ACCOUNT_ID="$(aws sts get-caller-identity --query Account --output text)"
BUCKET="${PROJECT}-tfstate-${ACCOUNT_ID}"

if aws s3api head-bucket --bucket "$BUCKET" 2>/dev/null; then
  echo "state: bucket já existe"
else
  echo "state: criando bucket"
  if [ "$REGION" = "us-east-1" ]; then
    aws s3api create-bucket --bucket "$BUCKET" --region "$REGION" >/dev/null
  else
    aws s3api create-bucket --bucket "$BUCKET" --region "$REGION" \
      --create-bucket-configuration "LocationConstraint=$REGION" >/dev/null
  fi
fi

# Reaplicado sempre: garante a configuração mesmo se alguém mexer no console.
aws s3api put-public-access-block --bucket "$BUCKET" --public-access-block-configuration \
  BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true
aws s3api put-bucket-versioning --bucket "$BUCKET" --versioning-configuration Status=Enabled
aws s3api put-bucket-encryption --bucket "$BUCKET" --server-side-encryption-configuration \
  '{"Rules":[{"ApplyServerSideEncryptionByDefault":{"SSEAlgorithm":"AES256"},"BucketKeyEnabled":true}]}'
aws s3api put-bucket-tagging --bucket "$BUCKET" --tagging \
  "TagSet=[{Key=Project,Value=$PROJECT},{Key=Stack,Value=state},{Key=ManagedBy,Value=script}]"
aws s3api put-bucket-policy --bucket "$BUCKET" --policy "$(cat <<JSON
{"Version":"2012-10-17","Statement":[{"Sid":"DenyInsecureTransport","Effect":"Deny","Principal":"*",
"Action":"s3:*","Resource":["arn:aws:s3:::$BUCKET","arn:aws:s3:::$BUCKET/*"],
"Condition":{"Bool":{"aws:SecureTransport":"false"}}}]}
JSON
)"

for stack in bootstrap infra; do
  printf 'bucket = "%s"\nregion = "%s"\n' "$BUCKET" "$REGION" > "$ROOT/terraform/$stack/backend.hcl"
done
echo "state: backend.hcl gerado para bootstrap e infra"
