resource "helm_release" "loki" {
  name       = "loki"
  repository = format("%s://%s.github.io/helm-charts", "https", "grafana")
  chart      = "loki"
  namespace  = kubernetes_namespace.observability.id
  wait       = true
  timeout    = 900

  values = [
    yamlencode({
      deploymentMode = "SingleBinary"

      loki = {
        auth_enabled = false

        commonConfig = {
          replication_factor = 1
          path_prefix        = "/var/loki"
        }

        storage = {
          type = "filesystem"
        }

        schemaConfig = {
          configs = [
            {
              from         = "2024-04-01"
              store        = "tsdb"
              object_store = "filesystem"
              schema       = "v13"
              index = {
                prefix = "index_"
                period = "24h"
              }
            }
          ]
        }

        limits_config = {
          volume_enabled = true
        }
      }

      singleBinary = {
        replicas = 1
        persistence = {
          enabled = false
        }
        extraVolumes = [
          {
            name     = "loki-data"
            emptyDir = {}
          }
        ]
        extraVolumeMounts = [
          {
            name      = "loki-data"
            mountPath = "/var/loki"
          }
        ]
        resources = {
          requests = { memory = "128Mi", cpu = "100m" }
          limits   = { memory = "1Gi", cpu = "1000m" }
        }
      }

      gateway      = { enabled = false }
      chunksCache  = { enabled = false }
      resultsCache = { enabled = false }
      lokiCanary   = { enabled = false }
      test         = { enabled = false }
      rbac         = { pspEnabled = false, sccEnabled = false }

      write   = { replicas = 0 }
      read    = { replicas = 0 }
      backend = { replicas = 0 }
    })
  ]

  depends_on = [time_sleep.wait_for_vault_identity]
}
