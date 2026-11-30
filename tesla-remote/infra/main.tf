data "aws_caller_identity" "me" {}
data "aws_partition" "p" {}

locals {
  name       = "tesla-remote"
  account_id = data.aws_caller_identity.me.account_id
  app_domain = "${var.app_subdomain}.${var.domain}"
  key_domain = var.key_domain != "" ? var.key_domain : "${var.key_subdomain}.${var.domain}" # Tesla's "Allowed origin" and partner domain
  public_key = fileexists(var.public_key_path) ? file(var.public_key_path) : ""
}

# ---------------------------------------------------------------------------
# One KMS key encrypts everything sensitive: the table (device secrets, Tesla
# tokens), the Secrets Manager secret, logs and the alert topic. Yearly rotation.
# ---------------------------------------------------------------------------
data "aws_iam_policy_document" "kms" {
  statement {
    sid       = "AccountAdmin"
    actions   = ["kms:*"]
    resources = ["*"]
    principals {
      type        = "AWS"
      identifiers = ["arn:${data.aws_partition.p.partition}:iam::${local.account_id}:root"]
    }
  }
  statement {
    sid       = "CloudWatchLogs"
    actions   = ["kms:Encrypt*", "kms:Decrypt*", "kms:ReEncrypt*", "kms:GenerateDataKey*", "kms:Describe*"]
    resources = ["*"]
    principals {
      type        = "Service"
      identifiers = ["logs.${var.region}.amazonaws.com"]
    }
    condition {
      test     = "ArnLike"
      variable = "kms:EncryptionContext:aws:logs:arn"
      values   = ["arn:${data.aws_partition.p.partition}:logs:${var.region}:${local.account_id}:log-group:*"]
    }
  }
  statement {
    sid       = "AlarmsToEncryptedTopic"
    actions   = ["kms:Decrypt", "kms:GenerateDataKey*"]
    resources = ["*"]
    principals {
      type        = "Service"
      identifiers = ["cloudwatch.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account_id]
    }
  }
}

resource "aws_kms_key" "main" {
  description             = "${local.name}: device secrets, Tesla tokens, car key, logs"
  enable_key_rotation     = true
  deletion_window_in_days = 30
  policy                  = data.aws_iam_policy_document.kms.json
}

# Guard: the public key must exist, and must never be a private key.
# (Checked at plan/apply; lint/validate in CI run without the file.)
resource "terraform_data" "public_key_guard" {
  input = sha256(local.public_key)
  lifecycle {
    precondition {
      condition     = strcontains(local.public_key, "BEGIN PUBLIC KEY") && !strcontains(local.public_key, "PRIVATE")
      error_message = "public_key_path must point at public-key.pem from `admin keygen` (a PUBLIC key). Never publish the private key."
    }
  }
}

resource "aws_kms_alias" "main" {
  name          = "alias/${local.name}"
  target_key_id = aws_kms_key.main.key_id
}

# ---------------------------------------------------------------------------
# Data: one small table. Expired items (nonces, jobs, counters) auto-delete.
# ---------------------------------------------------------------------------
resource "aws_dynamodb_table" "main" {
  name                        = local.name
  billing_mode                = "PAY_PER_REQUEST"
  hash_key                    = "pk"
  deletion_protection_enabled = true

  attribute {
    name = "pk"
    type = "S"
  }
  ttl {
    attribute_name = "ttl"
    enabled        = true
  }
  point_in_time_recovery {
    enabled = true
  }
  server_side_encryption {
    enabled     = true
    kms_key_arn = aws_kms_key.main.arn
  }
}

# The Tesla client secret and the car's private key. Terraform creates the
# empty "box" only; `admin put-secrets` fills it, so the values never appear in
# code, Git or Terraform state.
resource "aws_secretsmanager_secret" "tesla" {
  name                    = "${local.name}/tesla"
  description             = "Tesla client secret + car private key (filled by admin put-secrets)"
  kms_key_id              = aws_kms_key.main.arn
  recovery_window_in_days = 7
}
