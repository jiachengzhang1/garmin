# HTTPS front door at https://<app_domain> (e.g. car.example.com), in the
# project's Region. It serves the watch API AND the car key's public half that
# Tesla requires at /.well-known/…, so no CloudFront/S3/us-east-1 pieces are
# needed. The default *.execute-api URL is switched off: the custom domain with
# modern TLS is the only way in.

# A DNS zone just for car.<domain>. The domain itself stays at Cloudflare;
# Cloudflare hands this one name to AWS with 4 NS records (see output
# "cloudflare_ns_records" and docs/SETUP.md step 2).
resource "aws_route53_zone" "app" {
  name    = local.app_domain
  comment = "${local.name}: delegated from Cloudflare"
}

resource "aws_acm_certificate" "api" {
  domain_name       = local.app_domain
  validation_method = "DNS"
  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_route53_record" "api_cert" {
  for_each = { for o in aws_acm_certificate.api.domain_validation_options : o.domain_name => o }
  zone_id  = aws_route53_zone.app.zone_id
  name     = each.value.resource_record_name
  type     = each.value.resource_record_type
  records  = [each.value.resource_record_value]
  ttl      = 300
}

# Waits until the certificate is issued, which only happens once Cloudflare
# points car.<domain> at the zone above. If this step hangs, check the NS
# records in Cloudflare.
resource "aws_acm_certificate_validation" "api" {
  certificate_arn         = aws_acm_certificate.api.arn
  validation_record_fqdns = [for r in aws_route53_record.api_cert : r.fqdn]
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

resource "aws_route53_record" "api" {
  zone_id = aws_route53_zone.app.zone_id
  name    = local.app_domain
  type    = "A"
  alias {
    name                   = aws_apigatewayv2_domain_name.api.domain_name_configuration[0].target_domain_name
    zone_id                = aws_apigatewayv2_domain_name.api.domain_name_configuration[0].hosted_zone_id
    evaluate_target_health = false
  }
}
