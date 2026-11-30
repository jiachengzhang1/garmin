variable "region" {
  description = "Your AWS project's selected Region. Everything is created here (new AWS experience rule)."
  type        = string
  default     = "us-east-2"
}

variable "domain" {
  description = "Your domain, registered at Cloudflare, e.g. example.com. AWS only manages <app_subdomain>.<domain>; the rest stays at Cloudflare."
  type        = string
  validation {
    condition     = can(regex("^[a-z0-9-]+(\\.[a-z0-9-]+)+$", var.domain))
    error_message = "Use the bare domain, lowercase, e.g. example.com (no https://, no subdomain)."
  }
}

variable "app_subdomain" {
  description = "Subdomain for this app, e.g. car → https://car.example.com serves both the watch API and the car key's public half."
  type        = string
  default     = "car"
}

variable "tesla_client_id" {
  description = "Client ID of your app on developer.tesla.com (not secret)."
  type        = string
}

variable "tesla_vin" {
  description = "Your car's VIN."
  type        = string
  validation {
    condition     = can(regex("^[A-HJ-NPR-Z0-9]{17}$", upper(var.tesla_vin)))
    error_message = "VIN must be 17 characters."
  }
}

variable "fleet_base_url" {
  description = "Tesla Fleet API region. North America/Asia-Pacific: na. Europe/Middle East/Africa: eu."
  type        = string
  default     = "https://fleet-api.prd.na.vn.cloud.tesla.com"
}

variable "features" {
  description = "Enabled features (comma-separated): lock, unlock, climate, charging, sentry. Unlock stays OFF until the security review passes."
  type        = string
  default     = "lock,climate,charging,sentry"
}

variable "alert_email" {
  description = "Where unlock alerts and security alarms go. (Budget warnings: platform/aws/account.)"
  type        = string
}

variable "reserved_concurrency" {
  description = "Max copies of each Lambda running at once (caps surprise bills). New AWS accounts with a 10-concurrency quota must use -1 (no cap) until AWS raises the quota."
  type        = number
  default     = 2
}

variable "public_key_path" {
  description = "Path to public-key.pem from `admin keygen`. Served at /.well-known/appspecific/com.tesla.3p.public-key.pem."
  type        = string
  default     = "public-key.pem"
}

variable "lambda_dist_dir" {
  description = "Folder with api.zip and worker.zip from `make build` in ../server."
  type        = string
  default     = "../server/dist"
}

variable "log_retention_days" {
  description = "How long to keep logs (audit trail)."
  type        = number
  default     = 365
}

