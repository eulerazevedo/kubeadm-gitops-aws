# Instance profiles separados: o control plane só precisa de SSM; os workers
# precisam também do EBS CSI (criar/anexar volumes) e da chave KMS do Vault
# (auto-unseal), porque esses pods rodam nos workers e usam o perfil do nó.

data "aws_iam_policy_document" "ec2_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

# --- Bucket de transferência do Ansible via SSM ------------------------------
# O plugin de conexão aws_ssm copia arquivos por um bucket S3.
resource "aws_s3_bucket" "ssm_transfer" {
  bucket_prefix = "${var.name}-ssm-"
  force_destroy = true
}

resource "aws_s3_bucket_public_access_block" "ssm_transfer" {
  bucket                  = aws_s3_bucket.ssm_transfer.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "ssm_transfer" {
  bucket = aws_s3_bucket.ssm_transfer.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "ssm_transfer" {
  bucket = aws_s3_bucket.ssm_transfer.id
  rule {
    id     = "expire"
    status = "Enabled"
    filter {}
    expiration {
      days = 1
    }
  }
}

data "aws_iam_policy_document" "ssm_transfer" {
  statement {
    actions   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
    resources = ["${aws_s3_bucket.ssm_transfer.arn}/*"]
  }
  statement {
    actions   = ["s3:ListBucket", "s3:GetBucketLocation"]
    resources = [aws_s3_bucket.ssm_transfer.arn]
  }
}

data "aws_iam_policy_document" "vault_kms" {
  statement {
    actions   = ["kms:Encrypt", "kms:Decrypt", "kms:DescribeKey"]
    resources = [var.vault_kms_key_arn]
  }
}

# --- Control plane -------------------------------------------------------------
resource "aws_iam_role" "control_plane" {
  name               = "${var.name}-control-plane"
  assume_role_policy = data.aws_iam_policy_document.ec2_assume.json
}

resource "aws_iam_role_policy_attachment" "cp_ssm" {
  role       = aws_iam_role.control_plane.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_role_policy" "cp_ssm_transfer" {
  name   = "ssm-transfer"
  role   = aws_iam_role.control_plane.id
  policy = data.aws_iam_policy_document.ssm_transfer.json
}

resource "aws_iam_instance_profile" "control_plane" {
  name = "${var.name}-control-plane"
  role = aws_iam_role.control_plane.name
}

# --- Workers -------------------------------------------------------------------
resource "aws_iam_role" "workers" {
  name               = "${var.name}-workers"
  assume_role_policy = data.aws_iam_policy_document.ec2_assume.json
}

resource "aws_iam_role_policy_attachment" "workers_ssm" {
  role       = aws_iam_role.workers.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_role_policy_attachment" "workers_ebs_csi" {
  role       = aws_iam_role.workers.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonEBSCSIDriverPolicy"
}

resource "aws_iam_role_policy" "workers_ssm_transfer" {
  name   = "ssm-transfer"
  role   = aws_iam_role.workers.id
  policy = data.aws_iam_policy_document.ssm_transfer.json
}

resource "aws_iam_role_policy" "workers_vault_kms" {
  name   = "vault-kms-unseal"
  role   = aws_iam_role.workers.id
  policy = data.aws_iam_policy_document.vault_kms.json
}

resource "aws_iam_instance_profile" "workers" {
  name = "${var.name}-workers"
  role = aws_iam_role.workers.name
}
