resource "kubernetes_config_map" "demo_grafana_dashboard" {
  metadata {
    name      = "demo-red-dashboard"
    namespace = kubernetes_namespace.observability.id
    labels = {
      grafana_dashboard = "1"
    }
  }

  data = {
    "demo-red-dashboard.json" = jsonencode({
      title         = "Online Boutique — RED, Traces & Logs"
      uid           = "online-boutique-red"
      tags          = ["red", "beyla", "otel", "slo"]
      timezone      = "browser"
      schemaVersion = 39
      refresh       = "10s"
      time = {
        from = "now-15m"
        to   = "now"
      }
      panels = [
        {
          id         = 1
          type       = "stat"
          title      = "Request Rate (all services)"
          gridPos    = { x = 0, y = 0, w = 6, h = 4 }
          datasource = { type = "prometheus", uid = "mimir" }
          targets = [
            {
              expr         = "sum(rate(http_server_request_duration_seconds_count[1m]))"
              legendFormat = "req/s"
            }
          ]
        },
        {
          id         = 2
          type       = "stat"
          title      = "5xx Error Ratio"
          gridPos    = { x = 6, y = 0, w = 6, h = 4 }
          datasource = { type = "prometheus", uid = "mimir" }
          targets = [
            {
              expr         = "sum(rate(http_server_request_duration_seconds_count{http_response_status_code=~\"5..\"}[5m])) / sum(rate(http_server_request_duration_seconds_count[5m]))"
              legendFormat = "error ratio"
            }
          ]
          fieldConfig = {
            defaults = {
              unit = "percentunit"
              thresholds = {
                mode = "absolute"
                steps = [
                  { color = "green", value = null },
                  { color = "orange", value = 0.01 },
                  { color = "red", value = 0.05 }
                ]
              }
            }
          }
        },
        {
          id         = 3
          type       = "timeseries"
          title      = "Latency p95 by Service"
          gridPos    = { x = 12, y = 0, w = 12, h = 8 }
          datasource = { type = "prometheus", uid = "mimir" }
          targets = [
            {
              expr         = "histogram_quantile(0.95, sum by (le, service_name) (rate(http_server_request_duration_seconds_bucket[5m])))"
              legendFormat = "{{service_name}} p95"
            }
          ]
          fieldConfig = {
            defaults = {
              unit = "s"
            }
          }
        },
        {
          id         = 4
          type       = "timeseries"
          title      = "Request Rate by Service"
          gridPos    = { x = 0, y = 4, w = 12, h = 8 }
          datasource = { type = "prometheus", uid = "mimir" }
          targets = [
            {
              expr         = "sum by (service_name) (rate(http_server_request_duration_seconds_count[1m]))"
              legendFormat = "{{service_name}}"
            }
          ]
          fieldConfig = {
            defaults = {
              unit = "ops"
            }
          }
        },
        {
          id         = 5
          type       = "logs"
          title      = "Demo Logs (Loki)"
          gridPos    = { x = 12, y = 8, w = 12, h = 8 }
          datasource = { type = "loki", uid = "loki" }
          targets = [
            {
              expr = "{namespace=\"${var.demo_namespace}\"}"
            }
          ]
        }
      ]
    })
  }

  depends_on = [helm_release.grafana]
}
