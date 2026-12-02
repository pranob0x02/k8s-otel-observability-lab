locals {
  service_secret_keys = flatten([
    for svc, cfg in var.services : [
      for key in cfg.secret_keys : {
        id          = "${svc}/${key}"
        service     = svc
        secret_path = cfg.secret_path
        key         = key
      }
    ]
  ])
}

resource "random_password" "service_secret" {
  for_each = { for k in local.service_secret_keys : k.id => k }
  length   = 24
  special  = false
}

resource "vault_kv_secret_v2" "service" {
  for_each   = var.services
  mount      = "secret"
  name       = each.value.secret_path
  depends_on = [time_sleep.wait_for_vault, helm_release.external_secrets]

  data_json = jsonencode({
    for key in each.value.secret_keys :
    key => random_password.service_secret["${each.key}/${key}"].result
  })
}

resource "vault_policy" "service_read" {
  for_each   = var.services
  name       = "${each.key}-read-policy"
  depends_on = [time_sleep.wait_for_vault, helm_release.external_secrets]

  policy = <<-HCL
    path "secret/data/${each.value.secret_path}" {
      capabilities = ["read"]
    }
    path "secret/data/${each.value.secret_path}/*" {
      capabilities = ["read"]
    }
  HCL
}

resource "vault_kubernetes_auth_backend_role" "service" {
  for_each                         = var.services
  backend                          = vault_auth_backend.kubernetes.path
  role_name                        = each.key
  bound_service_account_names      = [each.key]
  bound_service_account_namespaces = [var.demo_namespace]
  token_ttl                        = 3600
  token_policies                   = [vault_policy.service_read[each.key].name]
}

resource "kubernetes_service_account" "service" {
  for_each = var.services

  metadata {
    name      = each.key
    namespace = kubernetes_namespace.demo.id
  }
}

resource "kubectl_manifest" "service_secret_store" {
  for_each = var.services

  yaml_body = yamlencode({
    apiVersion = "external-secrets.io/v1"
    kind       = "SecretStore"
    metadata = {
      name      = "${each.key}-store"
      namespace = kubernetes_namespace.demo.id
    }
    spec = {
      provider = {
        vault = {
          server  = join("", ["http://", "vault", ".", "security", ".svc.cluster.local:", "8200"])
          path    = "secret"
          version = "v2"
          auth = {
            kubernetes = {
              mountPath = "kubernetes"
              role      = each.key
              serviceAccountRef = {
                name = each.key
              }
            }
          }
        }
      }
    }
  })

  depends_on = [
    helm_release.external_secrets,
    vault_kubernetes_auth_backend_role.service,
    kubernetes_service_account.service,
  ]
}

resource "kubectl_manifest" "service_external_secret" {
  for_each = var.services

  yaml_body = yamlencode({
    apiVersion = "external-secrets.io/v1"
    kind       = "ExternalSecret"
    metadata = {
      name      = "${each.key}-credentials"
      namespace = kubernetes_namespace.demo.id
    }
    spec = {
      refreshInterval = "1h"
      secretStoreRef = {
        name = "${each.key}-store"
        kind = "SecretStore"
      }
      target = {
        name           = "${each.key}-credentials"
        creationPolicy = "Owner"
      }
      data = [
        for key in each.value.secret_keys : {
          secretKey = key
          remoteRef = {
            key      = each.value.secret_path
            property = key
          }
        }
      ]
    }
  })

  depends_on = [kubectl_manifest.service_secret_store]
}
