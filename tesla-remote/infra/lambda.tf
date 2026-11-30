locals {
  common_env = {
    TABLE_NAME      = aws_dynamodb_table.main.name
    KMS_KEY_ID      = aws_kms_key.main.arn
    TESLA_CLIENT_ID = var.tesla_client_id
    TESLA_VIN       = upper(var.tesla_vin)
    FLEET_BASE_URL  = var.fleet_base_url
    FEATURES        = var.features
    ALERT_TOPIC_ARN = aws_sns_topic.alerts.arn
    APP_DOMAIN      = local.app_domain
  }
  table_rw = ["dynamodb:GetItem", "dynamodb:PutItem", "dynamodb:UpdateItem", "dynamodb:DeleteItem"]
}

# KMS use is limited by "purpose" (bound into every sealed blob):
#   API    → device secrets + Tesla tokens (it reads Tesla's cached status)
#   worker → Tesla tokens only (it never needs a device secret)
# Plus the key use AWS services make on our behalf for encryption at rest.
data "aws_iam_policy_document" "kms_api" {
  statement {
    actions   = ["kms:Encrypt", "kms:Decrypt"]
    resources = [aws_kms_key.main.arn]
    condition {
      test     = "StringEquals"
      variable = "kms:EncryptionContext:app"
      values   = ["tesla-remote"]
    }
    condition {
      test     = "StringEquals"
      variable = "kms:EncryptionContext:purpose"
      values   = ["device-secret", "tesla-tokens"]
    }
  }
  statement {
    actions   = ["kms:Decrypt", "kms:GenerateDataKey"]
    resources = [aws_kms_key.main.arn]
    condition {
      test     = "StringEquals"
      variable = "kms:ViaService"
      values   = ["dynamodb.${var.region}.amazonaws.com", "sns.${var.region}.amazonaws.com"]
    }
  }
}

data "aws_iam_policy_document" "kms_worker" {
  statement {
    actions   = ["kms:Encrypt", "kms:Decrypt"]
    resources = [aws_kms_key.main.arn]
    condition {
      test     = "StringEquals"
      variable = "kms:EncryptionContext:app"
      values   = ["tesla-remote"]
    }
    condition {
      test     = "StringEquals"
      variable = "kms:EncryptionContext:purpose"
      values   = ["tesla-tokens"]
    }
  }
  statement {
    actions   = ["kms:Decrypt", "kms:GenerateDataKey"]
    resources = [aws_kms_key.main.arn]
    condition {
      test     = "StringEquals"
      variable = "kms:ViaService"
      values   = ["dynamodb.${var.region}.amazonaws.com", "sns.${var.region}.amazonaws.com", "secretsmanager.${var.region}.amazonaws.com"]
    }
  }
}

# API: reads/writes the table, seals device secrets, starts the worker, sends
# alerts. It can NOT read the car's private key.
data "aws_iam_policy_document" "api" {
  source_policy_documents = [data.aws_iam_policy_document.kms_api.json]
  statement {
    actions   = local.table_rw
    resources = [aws_dynamodb_table.main.arn]
  }
  statement {
    actions   = ["lambda:InvokeFunction"]
    resources = [module.worker.arn]
  }
  statement {
    actions   = ["sns:Publish"]
    resources = [aws_sns_topic.alerts.arn]
  }
}

module "api" {
  source               = "./modules/lambda_function"
  name                 = "${local.name}-api"
  description          = "Watch-facing API: checks signatures, queues commands"
  zip_path             = "${var.lambda_dist_dir}/api.zip"
  environment          = merge(local.common_env, { WORKER_FUNCTION = "${local.name}-worker", PUBLIC_KEY_PEM = local.public_key })
  policy_json          = data.aws_iam_policy_document.api.json
  kms_key_arn          = aws_kms_key.main.arn
  timeout              = 10
  reserved_concurrency = var.reserved_concurrency
  log_retention_days   = var.log_retention_days
}

# Worker: the only code that can read the car key and sign commands.
data "aws_iam_policy_document" "worker" {
  source_policy_documents = [data.aws_iam_policy_document.kms_worker.json]
  # Only jobs, Tesla tokens, leases and cached blobs: never devices or pairing.
  statement {
    actions   = local.table_rw
    resources = [aws_dynamodb_table.main.arn]
    condition {
      test     = "ForAllValues:StringLike"
      variable = "dynamodb:LeadingKeys"
      values   = ["job#*", "tokens", "lease#*", "blob#*"]
    }
  }
  statement {
    actions   = ["secretsmanager:GetSecretValue"]
    resources = [aws_secretsmanager_secret.tesla.arn]
  }
  statement {
    actions   = ["sns:Publish"]
    resources = [aws_sns_topic.alerts.arn]
  }
}

module "worker" {
  source               = "./modules/lambda_function"
  name                 = "${local.name}-worker"
  description          = "Wakes the car and sends signed commands"
  zip_path             = "${var.lambda_dist_dir}/worker.zip"
  environment          = merge(local.common_env, { SECRET_ARN = aws_secretsmanager_secret.tesla.arn })
  policy_json          = data.aws_iam_policy_document.worker.json
  kms_key_arn          = aws_kms_key.main.arn
  timeout              = 120
  reserved_concurrency = var.reserved_concurrency
  log_retention_days   = var.log_retention_days
}

# A failed job is reported to the watch; never re-run a car command automatically.
resource "aws_lambda_function_event_invoke_config" "worker" {
  function_name                = module.worker.name
  maximum_retry_attempts       = 0
  maximum_event_age_in_seconds = 120
}

# Weekly Tesla login refresh, so the 3-month refresh token never expires.
resource "aws_cloudwatch_event_rule" "weekly_refresh" {
  name                = "${local.name}-weekly-token-refresh"
  schedule_expression = "rate(7 days)"
}

resource "aws_cloudwatch_event_target" "weekly_refresh" {
  rule  = aws_cloudwatch_event_rule.weekly_refresh.name
  arn   = module.worker.arn
  input = jsonencode({ task = "refresh_token" })
}

resource "aws_lambda_permission" "weekly_refresh" {
  statement_id  = "AllowWeeklyRefresh"
  action        = "lambda:InvokeFunction"
  function_name = module.worker.name
  principal     = "events.amazonaws.com"
  source_arn    = aws_cloudwatch_event_rule.weekly_refresh.arn
}
