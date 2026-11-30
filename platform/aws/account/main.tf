# Project-wide AWS setup (one AWS "project" = one account), shared by every app here.
# Things here protect the whole account, so they live once, not per app.
#   cd platform/aws/account
#   terraform init -backend-config=../backend.hcl && terraform apply

terraform {
  required_version = ">= 1.10"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
  backend "s3" {
    key          = "platform/account/terraform.tfstate"
    encrypt      = true
    use_lockfile = true
  }
}

variable "region" {
  description = "Your AWS project's selected Region (new AWS experience: everything lives here)."
  type        = string
  default     = "us-east-2"
}

variable "alert_email" {
  description = "Where account-wide budget warnings go."
  type        = string
}

variable "account_budget_usd" {
  description = "Warning if the WHOLE account heads over this per month (all projects)."
  type        = number
  default     = 5
}

provider "aws" {
  region = var.region
  default_tags {
    tags = { Project = "platform", ManagedBy = "terraform" }
  }
}

data "aws_caller_identity" "me" {}

# Note: IAM Access Analyzer "analyzers" aren't available on the Free plan of
# the new AWS experience (only policy validation is). See docs/aws.md.

# Whole-account budget: emails at 50% forecast, 80% forecast and 100% actual.
resource "aws_budgets_budget" "account" {
  name         = "account-monthly"
  budget_type  = "COST"
  limit_amount = tostring(var.account_budget_usd)
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  dynamic "notification" {
    for_each = [
      { t = 50, kind = "FORECASTED" },
      { t = 80, kind = "FORECASTED" },
      { t = 100, kind = "ACTUAL" },
    ]
    content {
      comparison_operator        = "GREATER_THAN"
      threshold                  = notification.value.t
      threshold_type             = "PERCENTAGE"
      notification_type          = notification.value.kind
      subscriber_email_addresses = [var.alert_email]
    }
  }
}

output "trail_bucket" {
  value = aws_s3_bucket.trail.id
}
