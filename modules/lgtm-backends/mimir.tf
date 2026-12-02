resource "kubernetes_config_map" "mimir" {
  metadata {
    name      = "mimir-config"
    namespace = kubernetes_namespace.observability.id
  }

  data = {
    "mimir.yaml" = <<-YAML
      target: all,alertmanager,overrides-exporter

      multitenancy_enabled: false

      usage_stats:
        enabled: false

      activity_tracker:
        filepath: /data/metrics-activity.log

      server:
        http_listen_port: 9009
        grpc_listen_port: 9095
        log_level: warn

      common:
        storage:
          backend: filesystem
          filesystem:
            dir: /data/mimir

      blocks_storage:
        storage_prefix: blocks
        tsdb:
          dir: /data/ingester
        bucket_store:
          sync_dir: /data/tsdb-sync

      compactor:
        data_dir: /data/compactor

      ingester:
        ring:
          replication_factor: 1

      store_gateway:
        sharding_ring:
          replication_factor: 1

      memberlist:
        join_members: []

      ruler:
        rule_path: /data/ruler
        alertmanager_url: http://127.0.0.1:9009/alertmanager
        ring:
          heartbeat_period: 2s
          heartbeat_timeout: 10s

      alertmanager:
        data_dir: /data/alertmanager
        fallback_config_file: /etc/mimir/alertmanager-fallback-config.yaml
        external_url: http://localhost:9009/alertmanager
    YAML

    "alertmanager-fallback-config.yaml" = <<-YAML
      route:
        receiver: "null"
      receivers:
        - name: "null"
    YAML
  }
}

resource "kubernetes_deployment" "mimir" {
  metadata {
    name      = "mimir"
    namespace = kubernetes_namespace.observability.id
    labels    = { app = "mimir" }
  }

  spec {
    replicas = 1
    selector {
      match_labels = { app = "mimir" }
    }

    template {
      metadata {
        labels = { app = "mimir" }
        annotations = {
          "checksum/mimir-config" = sha256(kubernetes_config_map.mimir.data["mimir.yaml"])
        }
      }

      spec {
        security_context {
          run_as_user     = 10001
          run_as_group    = 10001
          fs_group        = 10001
          run_as_non_root = true
        }

        container {
          name  = "mimir"
          image = "grafana/mimir:3.2.7"
          args  = ["-config.file=/etc/mimir/mimir.yaml"]

          port {
            name           = "http"
            container_port = 9009
          }
          port {
            name           = "grpc"
            container_port = 9095
          }
          port {
            name           = "memberlist"
            container_port = 7946
          }

          resources {
            requests = { memory = "256Mi", cpu = "100m" }
            limits   = { memory = "1Gi", cpu = "1000m" }
          }

          readiness_probe {
            http_get {
              path = "/ready"
              port = 9009
            }
            initial_delay_seconds = 20
            period_seconds        = 10
            failure_threshold     = 6
          }

          volume_mount {
            name       = "config"
            mount_path = "/etc/mimir"
          }
          volume_mount {
            name       = "data"
            mount_path = "/data"
          }
        }

        volume {
          name = "config"
          config_map {
            name = kubernetes_config_map.mimir.metadata[0].name
          }
        }

        volume {
          name = "data"
          empty_dir {}
        }
      }
    }
  }
}

resource "kubernetes_service" "mimir" {
  metadata {
    name      = "mimir"
    namespace = kubernetes_namespace.observability.id
  }

  spec {
    selector = { app = "mimir" }

    port {
      name        = "http"
      port        = 9009
      target_port = 9009
    }
    port {
      name        = "grpc"
      port        = 9095
      target_port = 9095
    }
  }
}
