variable "observability_namespace" {
  type        = string
  description = "Namespace hosting Alloy and Beyla"
  default     = "observability"
}

variable "demo_namespace" {
  type        = string
  description = "Namespace whose applications Beyla should instrument"
  default     = "demo"
}

variable "loki_url" {
  type    = string
  default = "http://loki.observability.svc.cluster.local:3100"
}

variable "prometheus_remote_write_url" {
  type    = string
  default = "http://prometheus-server.observability.svc.cluster.local:80/api/v1/write"
}

variable "tempo_otlp_grpc" {
  type    = string
  default = "tempo-otlp.observability.svc.cluster.local:4317"
}
