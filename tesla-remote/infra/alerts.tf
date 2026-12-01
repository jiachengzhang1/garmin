# Alerts reach you by email: every unlock (sent by the app itself), plus
# alarms below for anything that looks like someone poking at the server.

resource "aws_sns_topic" "alerts" {
  name              = "${local.name}-alerts"
  kms_master_key_id = aws_kms_key.main.arn
}

resource "aws_sns_topic_subscription" "email" {
  topic_arn = aws_sns_topic.alerts.arn
  protocol  = "email"
  endpoint  = var.alert_email # AWS emails you a link to confirm once
}

# Count events the app logs in a fixed format.
locals {
  metric_events = {
    AuthRejected       = { log = module.api.log_group, pattern = "{ $.event = \"auth_rejected\" }" }
    AuthProbe          = { log = module.api.log_group, pattern = "{ $.event = \"auth_probe\" }" } # counted, not emailed
    CommandRefused     = { log = module.api.log_group, pattern = "{ $.event = \"command_refused\" }" }
    RateLimited        = { log = module.api.log_group, pattern = "{ $.event = \"rate_limited\" }" }
    TokenRefreshFailed = { log = module.worker.log_group, pattern = "{ $.event = \"token_refresh_failed\" }" }
  }
}

resource "aws_cloudwatch_log_metric_filter" "events" {
  for_each       = local.metric_events
  name           = "${local.name}-${each.key}"
  log_group_name = each.value.log
  pattern        = each.value.pattern
  metric_transformation {
    name          = each.key
    namespace     = local.name
    value         = "1"
    default_value = "0"
  }
}

locals {
  alarms = {
    # Only failures that involve a REAL device id or pairing code are emailed.
    # Anonymous internet noise is counted as AuthProbe (dashboard only).
    AuthRejected       = { threshold = 2, period = 300, text = "BLOCKED, nothing ran: requests used a real watch id with a wrong signature, replayed an old request, or tried wrong pairing codes. Expected if you just ran `make security`. Otherwise someone may know your watch id." }
    CommandRefused     = { threshold = 1, period = 300, text = "BLOCKED, nothing ran: a correctly signed request asked for a disabled or unknown command. Expected if you just ran `make security`. Otherwise your watch secret may be in someone else's hands: run `admin revoke-all`." }
    RateLimited        = { threshold = 1, period = 300, text = "BLOCKED: the hourly command limit was reached, so extra commands were refused and did not run." }
    TokenRefreshFailed = { threshold = 1, period = 3600, text = "Tesla login refresh failed. Run `admin login`." }
  }
}

resource "aws_cloudwatch_metric_alarm" "events" {
  for_each            = local.alarms
  alarm_name          = "${local.name}-${each.key}"
  alarm_description   = each.value.text
  namespace           = local.name
  metric_name         = each.key
  statistic           = "Sum"
  period              = each.value.period
  evaluation_periods  = 1
  threshold           = each.value.threshold
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.alerts.arn]

  depends_on = [aws_cloudwatch_log_metric_filter.events]
}

resource "aws_cloudwatch_metric_alarm" "lambda_errors" {
  for_each            = { api = module.api.name, worker = module.worker.name }
  alarm_name          = "${local.name}-${each.key}-errors"
  alarm_description   = "The ${each.key} function crashed."
  namespace           = "AWS/Lambda"
  metric_name         = "Errors"
  dimensions          = { FunctionName = each.value }
  statistic           = "Sum"
  period              = 300
  evaluation_periods  = 1
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.alerts.arn]
}

