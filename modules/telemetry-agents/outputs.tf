output "alloy_service" {
  value = "alloy.${var.observability_namespace}.svc.cluster.local"
}

output "alloy_ui_nodes" {
  value = "http://localhost:12345"
}

output "beyla_instrumented_namespace" {
  value = var.demo_namespace
}
