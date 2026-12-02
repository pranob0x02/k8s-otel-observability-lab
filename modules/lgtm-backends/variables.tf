variable "vault_root_token" {
  type        = string
  description = "Root token for local Vault dev server"
  default     = "root"
}

variable "grafana_secret_path" {
  type        = string
  description = "Vault KV path holding the Grafana admin credentials"
  default     = "observability/grafana"
}

variable "demo_namespace" {
  type        = string
  description = "Namespace where the demo microservices run (used by SLO rules and the dashboard)"
  default     = "demo"
}
