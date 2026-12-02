terraform {
  required_providers {
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "~> 2.33"
    }
    helm = {
      source  = "hashicorp/helm"
      version = "~> 2.16"
    }
    kubectl = {
      source  = "alekc/kubectl"
      version = "~> 2.1"
    }
    vault = {
      source  = "hashicorp/vault"
      version = "~> 4.5"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
    time = {
      source  = "hashicorp/time"
      version = "~> 0.12"
    }
  }
}

resource "kubernetes_namespace" "observability" {
  metadata {
    name = "observability"
  }
}

resource "helm_release" "prometheus" {
  name       = "prometheus"
  repository = format("%s://%s.github.io/helm-charts", "https", "prometheus-community")
  chart      = "prometheus"
  namespace  = kubernetes_namespace.observability.id
  wait       = true
  timeout    = 600

  values = [
    yamlencode({
      alertmanager = {
        enabled = false
      }
      kube-state-metrics = {
        enabled = false
      }
      prometheus-node-exporter = {
        enabled = false
      }
      prometheus-pushgateway = {
        enabled = false
      }
      server = {
        extraFlags = [
          "web.enable-lifecycle",
          "web.enable-remote-write-receiver",
        ]
        persistentVolume = {
          enabled = false
        }
        retention = "6h"
        resources = {
          requests = { memory = "256Mi", cpu = "100m" }
          limits   = { memory = "768Mi", cpu = "500m" }
        }
        global = {
          scrape_interval     = "30s"
          evaluation_interval = "30s"
        }
        remoteWrite = [
          {
            url = "http://mimir.observability.svc.cluster.local:9009/api/v1/push"
          }
        ]
      }
      serverFiles = {
        "alerting_rules.yml" = {
          groups = [
            {
              name = "demo-red-slo"
              rules = [
                {
                  alert = "DemoServiceHighErrorRate"
                  expr  = "(sum by (service_name) (rate(http_server_request_duration_seconds_count{http_response_status_code=~\"5..\"}[5m]))) / (sum by (service_name) (rate(http_server_request_duration_seconds_count[5m]))) > 0.05"
                  "for" = "5m"
                  labels = {
                    severity = "warning"
                    slo      = "99.5-percent-availability"
                  }
                  annotations = {
                    summary     = "High 5xx error rate on {{ $labels.service_name }}"
                    description = "{{ $labels.service_name }} is serving more than 5% 5xx responses over 5m."
                  }
                },
                {
                  alert = "DemoServiceHighErrorRateCritical"
                  expr  = "(sum by (service_name) (rate(http_server_request_duration_seconds_count{http_response_status_code=~\"5..\"}[5m]))) / (sum by (service_name) (rate(http_server_request_duration_seconds_count[5m]))) > 0.20"
                  "for" = "2m"
                  labels = {
                    severity = "critical"
                    slo      = "99.5-percent-availability"
                  }
                  annotations = {
                    summary     = "Critical 5xx error rate on {{ $labels.service_name }}"
                    description = "{{ $labels.service_name }} is serving more than 20% 5xx responses over 5m - fast error-budget burn."
                  }
                },
                {
                  alert = "DemoServiceSlowRequests"
                  expr  = "(sum by (service_name) (rate(http_server_request_duration_seconds_bucket{le=\"0.5\"}[5m]))) / (sum by (service_name) (rate(http_server_request_duration_seconds_count[5m]))) < 0.95"
                  "for" = "5m"
                  labels = {
                    severity = "warning"
                    slo      = "95-percent-latency"
                  }
                  annotations = {
                    summary     = "Slow requests on {{ $labels.service_name }}"
                    description = "Fewer than 95% of requests to {{ $labels.service_name }} complete under 500ms over 5m."
                  }
                },
              ]
            }
          ]
        }
      }
    })
  ]

  depends_on = [
    time_sleep.wait_for_vault_identity,
    kubernetes_service.mimir,
  ]
}
