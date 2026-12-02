resource "helm_release" "external_secrets" {
  name       = "external-secrets"
  repository = "https://external-secrets.io"
  chart      = "external-secrets"
  namespace  = kubernetes_namespace.security.id
  wait       = true
  timeout    = 300

  values = [
    yamlencode({
      installCRDs = true
      resources = {
        requests = { memory = "64Mi", cpu = "50m" }
        limits   = { memory = "192Mi", cpu = "300m" }
      }
    })
  ]

  depends_on = [helm_release.vault]
}
