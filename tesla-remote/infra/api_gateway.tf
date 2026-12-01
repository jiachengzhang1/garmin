# HTTPS front door at https://<app_domain> (e.g. car.example.com), in the
# project's Region. It serves the watch API AND the car key's public half that
# Tesla requires at /.well-known/…, so no CloudFront/S3/us-east-1 pieces are
# needed. The default *.execute-api URL is switched off: the custom domain with
# modern TLS is the only way in.

# DNS lives at Cloudflare (no Route 53). You add 2 records there by hand;
# Terraform prints them (output "cloudflare_records", docs/SETUP.md step 2):
#   1. a CNAME that proves to AWS you own the domain (for the HTTPS certificate)
#   2. car → this API's AWS address
resource "aws_acm_certificate" "api" {
  domain_name       = local.app_domain
  validation_method = "DNS"
  lifecycle {
    create_before_destroy = true
  }
}

# Waits until AWS sees record 1 in Cloudflare and issues the certificate.
# If `make deploy` seems stuck here, check that record (DNS only, not proxied).
resource "aws_acm_certificate_validation" "api" {
  certificate_arn = aws_acm_certificate.api.arn
  timeouts {
    create = "30m"
  }
}

resource "aws_apigatewayv2_api" "main" {
  name                         = local.name
  protocol_type                = "HTTP"
  disable_execute_api_endpoint = true
}

resource "aws_apigatewayv2_integration" "api" {
  api_id                 = aws_apigatewayv2_api.main.id
  integration_type       = "AWS_PROXY"
  integration_uri        = module.api.invoke_arn
  payload_format_version = "2.0"
  timeout_milliseconds   = 10000
}

# Only these routes exist; everything else is a 404 at the edge.
locals {
  routes = {
    pair      = "POST /v1/pair"
    status    = "GET /v1/status"
    commands  = "POST /v1/commands"
    jobs      = "GET /v1/jobs/{id}"
    events    = "POST /v1/events"
    debug     = "POST /v1/debug" # watch's Bluetooth debug log (log only)
    publickey = "GET /.well-known/appspecific/com.tesla.3p.public-key.pem"
  }
}

resource "aws_apigatewayv2_route" "r" {
  for_each  = local.routes
  api_id    = aws_apigatewayv2_api.main.id
  route_key = each.value
  target    = "integrations/${aws_apigatewayv2_integration.api.id}"
}

resource "aws_cloudwatch_log_group" "api_access" {
  name              = "/aws/apigateway/${local.name}"
  retention_in_days = var.log_retention_days
  kms_key_id        = aws_kms_key.main.arn
}

resource "aws_apigatewayv2_stage" "main" {
  api_id      = aws_apigatewayv2_api.main.id
  name        = "$default"
  auto_deploy = true

  # Built-in rate limiting at the door (requests per second). The watch needs
  # at most ~0.5/s (job polling every 2 s); this caps any flood's cost.
  default_route_settings {
    throttling_rate_limit  = 2
    throttling_burst_limit = 5
  }
  # Pairing is the only unsigned route: make guessing painfully slow.
  route_settings {
    route_key              = local.routes.pair
    throttling_rate_limit  = 0.2
    throttling_burst_limit = 1
  }

  access_log_settings {
    destination_arn = aws_cloudwatch_log_group.api_access.arn
    format = jsonencode({
      requestId = "$context.requestId", ip = "$context.identity.sourceIp", route = "$context.routeKey",
      status    = "$context.status", latencyMs = "$context.responseLatency", time = "$context.requestTime"
    })
  }

  depends_on = [aws_apigatewayv2_route.r]
}

resource "aws_lambda_permission" "apigw" {
  statement_id  = "AllowApiGateway"
  action        = "lambda:InvokeFunction"
  function_name = module.api.name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_apigatewayv2_api.main.execution_arn}/*/*"
}

resource "aws_apigatewayv2_domain_name" "api" {
  domain_name = local.app_domain
  domain_name_configuration {
    certificate_arn = aws_acm_certificate_validation.api.certificate_arn
    endpoint_type   = "REGIONAL"
    security_policy = "TLS_1_2"
  }
}

resource "aws_apigatewayv2_api_mapping" "api" {
  api_id      = aws_apigatewayv2_api.main.id
  domain_name = aws_apigatewayv2_domain_name.api.id
  stage       = aws_apigatewayv2_stage.main.id
}

