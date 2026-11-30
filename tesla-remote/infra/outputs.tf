output "api_url" {
  description = "Put this in the watch app settings (Garmin Connect → app settings → Server URL)."
  value       = "https://${local.app_domain}"
}

output "app_domain" {
  description = "The watch API: Server URL in the watch app's settings is https://<this>."
  value       = local.app_domain
}

output "key_domain" {
  description = "Allowed Origin on developer.tesla.com is https://<this>; key approval link is tesla.com/_ak/<this>."
  value       = local.key_domain
}

output "cloudflare_cert_record" {
  description = "Record 1 for Cloudflare (needed before `make deploy` can finish)."
  value = join("\n", [for o in aws_acm_certificate.api.domain_validation_options :
    "Cloudflare → ${var.domain} → DNS → Add record:\n  Type: ${o.resource_record_type}\n  Name: ${trimsuffix(o.resource_record_name, ".${var.domain}.")}\n  Target: ${trimsuffix(o.resource_record_value, ".")}\n  Proxy status: DNS only (grey cloud)"
  ])
}

output "cloudflare_car_record" {
  description = "Record 2 for Cloudflare (after `make deploy`)."
  value       = "Cloudflare → ${var.domain} → DNS → Add record:\n  Type: CNAME\n  Name: ${var.app_subdomain}\n  Target: ${aws_apigatewayv2_domain_name.api.domain_name_configuration[0].target_domain_name}\n  Proxy status: DNS only (grey cloud)"
}

output "public_key_url" {
  value = "https://${local.app_domain}/.well-known/appspecific/com.tesla.3p.public-key.pem"
}

output "admin_env" {
  description = "eval \"$(terraform output -raw admin_env)\" before running the admin tool."
  value       = <<-EOT
    export AWS_REGION=${var.region}
    export API_URL=https://${local.app_domain}
    export TABLE_NAME=${aws_dynamodb_table.main.name}
    export KMS_KEY_ID=${aws_kms_key.main.arn}
    export SECRET_ARN=${aws_secretsmanager_secret.tesla.arn}
    export ALERT_TOPIC_ARN=${aws_sns_topic.alerts.arn}
    export TESLA_CLIENT_ID=${var.tesla_client_id}
    export TESLA_VIN=${upper(var.tesla_vin)}
    export FLEET_BASE_URL=${var.fleet_base_url}
    export FEATURES=${var.features}
    export APP_DOMAIN=${local.app_domain}
    export TESLA_KEY_DOMAIN=${local.key_domain}
  EOT
}
