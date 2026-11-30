output "api_url" {
  description = "Put this in the watch app settings (Garmin Connect → app settings → Server URL)."
  value       = "https://${local.app_domain}"
}

output "app_domain" {
  description = "Allowed Origin on developer.tesla.com is https://<this>; pairing link is tesla.com/_ak/<this>."
  value       = local.app_domain
}

output "cloudflare_ns_records" {
  description = "Add these in Cloudflare → your domain → DNS → Records: type NS, name as shown, one record per nameserver."
  value = join("\n", concat(
    ["In Cloudflare, add 4 records (Type NS, Name ${var.app_subdomain}, TTL Auto):"],
    [for ns in aws_route53_zone.app.name_servers : "  NS  ${var.app_subdomain}  ->  ${ns}"]
  ))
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
  EOT
}
