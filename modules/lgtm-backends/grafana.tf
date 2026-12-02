provider "vault" {
  address = "http://127.0.0.1:8200"
  token   = var.vault_root_token
}

resource "random_password" "grafana" {
  length  = 20
  special = false
}

resource "vault_kv_secret_v2" "grafana" {
  mount = "secret"
  name  = var.grafana_secret_path

  data_json = jsonencode({
    admin-user     = "admin"
    admin-password = random_password.grafana.result
  })
}

resource "vault_policy" "grafana_read" {
  name = "grafana-read-policy"

  policy = <<-HCL
    path "secret/data/${var.grafana_secret_path}" {
      capabilities = ["read"]
    }
  HCL
}

resource "vault_kubernetes_auth_backend_role" "grafana" {
  backend                          = "kubernetes"
  role_name                        = "grafana"
  bound_service_account_names      = ["grafana-secrets"]
  bound_service_account_namespaces = [kubernetes_namespace.observability.id]
  token_ttl                        = 3600
  token_policies                   = [vault_policy.grafana_read.name]
}

resource "kubernetes_service_account" "grafana" {
  metadata {
    name      = "grafana-secrets"
    namespace = kubernetes_namespace.observability.id
  }
}

resource "kubectl_manifest" "grafana_secret_store" {
  yaml_body = yamlencode({
    apiVersion = "external-secrets.io/v1"
    kind       = "SecretStore"
    metadata = {
      name      = "grafana-store"
      namespace = kubernetes_namespace.observability.id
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
              role      = "grafana"
              serviceAccountRef = {
                name = "grafana-secrets"
              }
            }
          }
        }
      }
    }
  })

  depends_on = [
    vault_kubernetes_auth_backend_role.grafana,
    kubernetes_service_account.grafana,
  ]
}

resource "kubectl_manifest" "grafana_external_secret" {
  yaml_body = yamlencode({
    apiVersion = "external-secrets.io/v1"
    kind       = "ExternalSecret"
    metadata = {
      name      = "grafana-admin"
      namespace = kubernetes_namespace.observability.id
    }
    spec = {
      refreshInterval = "1h"
      secretStoreRef = {
        name = "grafana-store"
        kind = "SecretStore"
      }
      target = {
        name           = "grafana-admin"
        creationPolicy = "Owner"
      }
      data = [
        {
          secretKey = "admin-user"
          remoteRef = { key = var.grafana_secret_path, property = "admin-user" }
        },
        {
          secretKey = "admin-password"
          remoteRef = { key = var.grafana_secret_path, property = "admin-password" }
        },
      ]
    }
  })

  depends_on = [kubectl_manifest.grafana_secret_store]
}

resource "time_sleep" "wait_for_vault_identity" {
  depends_on = [
    vault_kv_secret_v2.grafana,
    vault_policy.grafana_read,
    vault_kubernetes_auth_backend_role.grafana,
  ]

  create_duration = "2s"
}

resource "time_sleep" "wait_for_grafana_secret" {
  depends_on      = [kubectl_manifest.grafana_external_secret]
  create_duration = "8s"
}

resource "helm_release" "grafana" {
  name       = "grafana"
  repository = format("%s://%s.github.io/helm-charts", "https", "grafana")
  chart      = "grafana"
  namespace  = kubernetes_namespace.observability.id
  wait       = true
  timeout    = 600

  values = [
    yamlencode({
      admin = {
        existingSecret = "grafana-admin"
        userKey        = "admin-user"
        passwordKey    = "admin-password"
      }
      service = {
        type     = "NodePort"
        nodePort = 30300
      }
      datasources = {
        "datasources.yaml" = {
          apiVersion = 1
          datasources = [
            {
              name      = "Mimir"
              type      = "prometheus"
              uid       = "mimir"
              url       = "http://mimir.observability.svc.cluster.local:9009/prometheus"
              isDefault = true
              jsonData = {
                exemplarTraceIdDestinations = [
                  {
                    name          = "trace_id"
                    datasourceUid = "tempo"
                  }
                ]
              }
            },
            {
              name = "Prometheus"
              type = "prometheus"
              uid  = "prometheus"
              url  = "http://prometheus-server.observability.svc.cluster.local"
              jsonData = {
                exemplarTraceIdDestinations = [
                  {
                    name          = "trace_id"
                    datasourceUid = "tempo"
                  }
                ]
              }
            },
            {
              name = "Loki"
              type = "loki"
              uid  = "loki"
              url  = "http://loki.observability.svc.cluster.local:3100"
              jsonData = {
                derivedFields = [
                  {
                    name          = "TraceID"
                    matcherRegex  = "trace_id=(\\w+)"
                    datasourceUid = "tempo"
                    url           = "$${__value.raw}"
                  }
                ]
              }
            },
            {
              name = "Tempo"
              type = "tempo"
              uid  = "tempo"
              url  = "http://tempo.observability.svc.cluster.local:3200"
              jsonData = {
                tracesToLogsV2 = {
                  datasourceUid      = "loki"
                  filterByTraceID    = true
                  spanStartTimeShift = "-5m"
                  spanEndTimeShift   = "5m"
                }
                tracesToMetrics = {
                  datasourceUid = "mimir"
                }
                serviceMap = {
                  datasourceUid = "mimir"
                }
                nodeGraph = {
                  enabled = true
                }
              }
            }
          ]
        }
      }
      sidecar = {
        dashboards = {
          enabled    = true
          label      = "grafana_dashboard"
          labelValue = "1"
        }
      }
    })
  ]

  depends_on = [
    time_sleep.wait_for_grafana_secret,
    helm_release.prometheus,
    helm_release.loki,
    helm_release.tempo,
    kubernetes_service.mimir,
  ]
}
