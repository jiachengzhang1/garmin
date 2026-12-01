# Make logs easy to reach: one dashboard and ready-made searches.
# Find them in the AWS console → CloudWatch → Dashboards / Logs Insights → Saved queries,
# or from the terminal with `make logs`, `make audit` (see tesla-remote/Makefile).

locals {
  log_groups = [module.api.log_group, module.worker.log_group]
  saved_queries = {
    "1-every-command"              = <<-EOT
      fields @timestamp, cmd, device, job, event, code
      | filter event in ["command_accepted", "command_done", "command_failed", "command_refused"]
      | sort @timestamp desc
      | limit 100
    EOT
    "2-unlocks-and-alerts"         = <<-EOT
      fields @timestamp, subject, message, cmd, device
      | filter event = "alert" or cmd = "unlock" or event = "ble_action"
      | sort @timestamp desc
      | limit 100
    EOT
    "3-rejected-requests"          = <<-EOT
      fields @timestamp, reason, device, path, ip
      | filter event in ["auth_rejected", "auth_probe", "rate_limited"]
      | sort @timestamp desc
      | limit 200
    EOT
    "4-errors"                     = <<-EOT
      fields @timestamp, @log, msg, err
      | filter level = "ERROR" or @message like /(?i)panic|task timed out/
      | sort @timestamp desc
      | limit 100
    EOT
    "6-watch-debug-log"            = <<-EOT
      fields @timestamp, device, lines.0, lines.1, lines.2
      | filter event = "watch_debug"
      | sort @timestamp desc
      | limit 50
    EOT
    "5-paired-and-revoked-watches" = <<-EOT
      fields @timestamp, event, device, name
      | filter event = "device_paired"
      | sort @timestamp desc
    EOT
  }
}

resource "aws_cloudwatch_query_definition" "saved" {
  for_each        = local.saved_queries
  name            = "${local.name}/${each.key}"
  log_group_names = local.log_groups
  query_string    = each.value
}

resource "aws_cloudwatch_dashboard" "main" {
  dashboard_name = local.name
  dashboard_body = jsonencode({
    widgets = [
      {
        type       = "text", x = 0, y = 0, width = 24, height = 2
        properties = { markdown = "## Tesla Remote\nRecent commands, security events and errors. Alarms email ${var.alert_email}. Terminal: `make logs`, `make audit` in tesla-remote/." }
      },
      {
        type = "log", x = 0, y = 2, width = 12, height = 8
        properties = {
          title = "Commands (last 24 h)", region = var.region, view = "table"
          query = "SOURCE '${module.api.log_group}' | SOURCE '${module.worker.log_group}' | ${replace(local.saved_queries["1-every-command"], "\n", " ")}"
        }
      },
      {
        type = "log", x = 12, y = 2, width = 12, height = 8
        properties = {
          title = "Rejected requests (possible attacks)", region = var.region, view = "table"
          query = "SOURCE '${module.api.log_group}' | ${replace(local.saved_queries["3-rejected-requests"], "\n", " ")}"
        }
      },
      {
        type = "metric", x = 0, y = 10, width = 12, height = 6
        properties = {
          title = "Security events", region = var.region, stat = "Sum", period = 300, view = "timeSeries"
          metrics = [
            [local.name, "AuthRejected"], [local.name, "AuthProbe"], [local.name, "CommandRefused"], [local.name, "RateLimited"],
          ]
        }
      },
      {
        type = "metric", x = 12, y = 10, width = 12, height = 6
        properties = {
          title = "Lambda calls, errors, duration", region = var.region, period = 3600, view = "timeSeries"
          metrics = [
            ["AWS/Lambda", "Invocations", "FunctionName", module.api.name, { stat = "Sum" }],
            ["AWS/Lambda", "Invocations", "FunctionName", module.worker.name, { stat = "Sum" }],
            ["AWS/Lambda", "Errors", "FunctionName", module.api.name, { stat = "Sum" }],
            ["AWS/Lambda", "Errors", "FunctionName", module.worker.name, { stat = "Sum" }],
            ["AWS/Lambda", "Duration", "FunctionName", module.worker.name, { stat = "p90", yAxis = "right" }],
          ]
        }
      },
      {
        type = "log", x = 0, y = 16, width = 24, height = 6
        properties = {
          title = "Errors", region = var.region, view = "table"
          query = "SOURCE '${module.api.log_group}' | SOURCE '${module.worker.log_group}' | ${replace(local.saved_queries["4-errors"], "\n", " ")}"
        }
      },
    ]
  })
}

output "dashboard_url" {
  description = "Open in a browser (signed in to AWS)."
  value       = "https://${var.region}.console.aws.amazon.com/cloudwatch/home?region=${var.region}#dashboards/dashboard/${local.name}"
}

output "log_groups" {
  value = { api = module.api.log_group, worker = module.worker.log_group, access = aws_cloudwatch_log_group.api_access.name }
}
