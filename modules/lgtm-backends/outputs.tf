output "observability_namespace" {
  value       = kubernetes_namespace.observability.id
  description = "Namespace hosting the LGTM backends"
}

output "grafana_service" {
  value = "grafana.observability.svc.cluster.local"
}

output "prometheus_service" {
  value = "http://prometheus-server.observability.svc.cluster.local:80"
}

output "prometheus_remote_write_url" {
  value = "http://prometheus-server.observability.svc.cluster.local:80/api/v1/write"
}

output "mimir_service" {
  value = "http://mimir.observability.svc.cluster.local:9009"
}

output "mimir_remote_write_url" {
  value = "http://mimir.observability.svc.cluster.local:9009/api/v1/push"
}

output "loki_service" {
  value = "http://loki.observability.svc.cluster.local:3100"
}

output "tempo_otlp_grpc" {
  value = "tempo-otlp.observability.svc.cluster.local:4317"
}

output "tempo_otlp_http" {
  value = "http://tempo-otlp.observability.svc.cluster.local:4318"
}
