output "demo_namespace" {
  value       = kubernetes_namespace.demo.id
  description = "Namespace holding per-service ServiceAccounts and synced Secrets"
}

output "security_namespace" {
  value = kubernetes_namespace.security.id
}

output "service_names" {
  value       = keys(var.services)
  description = "Names of demo microservices granted least-privilege secret identities"
}
