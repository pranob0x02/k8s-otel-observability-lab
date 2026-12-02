resource "helm_release" "tempo" {
  name       = "tempo"
  repository = format("%s://%s.github.io/helm-charts", "https", "grafana")
  chart      = "tempo"
  namespace  = kubernetes_namespace.observability.id
  wait       = true
  timeout    = 600

  values = [
    yamlencode({
      tempo = {
        memBallastSizeMbs = 64
        reportingEnabled  = false
        resources = {
          requests = { memory = "256Mi", cpu = "200m" }
          limits   = { memory = "1Gi", cpu = "1000m" }
        }
        storage = {
          trace = {
            backend = "local"
            local   = { path = "/var/tempo/traces" }
            wal     = { path = "/var/tempo/wal" }
          }
        }
        receivers = {
          otlp = {
            protocols = {
              grpc = { endpoint = "0.0.0.0:4317" }
              http = { endpoint = "0.0.0.0:4318" }
            }
          }
        }
        metricsGenerator = {
          enabled        = true
          remoteWriteUrl = "http://mimir.observability.svc.cluster.local:9009/api/v1/push"
          processor = {
            service_graphs = {}
            span_metrics   = {}
            local_blocks = {
              flush_to_storage    = true
              filter_server_spans = false
            }
          }
        }
        overrides = {
          defaults = {
            metrics_generator = {
              processors = ["service-graphs", "span-metrics", "local-blocks"]
            }
          }
        }
      }
      persistence = {
        enabled = false
      }
    })
  ]

  depends_on = [time_sleep.wait_for_vault_identity]
}

resource "kubernetes_service" "tempo_otlp" {
  metadata {
    name      = "tempo-otlp"
    namespace = kubernetes_namespace.observability.id
  }

  spec {
    selector = {
      "app.kubernetes.io/name"     = "tempo"
      "app.kubernetes.io/instance" = "tempo"
    }

    port {
      name        = "otlp-grpc"
      port        = 4317
      target_port = 4317
      protocol    = "TCP"
    }

    port {
      name        = "otlp-http"
      port        = 4318
      target_port = 4318
      protocol    = "TCP"
    }
  }

  depends_on = [helm_release.tempo]
}
