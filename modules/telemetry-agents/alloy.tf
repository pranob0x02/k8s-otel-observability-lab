terraform {
  required_providers {
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "~> 2.33"
    }
    kubectl = {
      source  = "alekc/kubectl"
      version = "~> 2.1"
    }
  }
}

resource "kubernetes_service_account" "alloy" {
  metadata {
    name      = "alloy"
    namespace = var.observability_namespace
  }
}

resource "kubernetes_cluster_role" "alloy" {
  metadata {
    name = "alloy"
  }

  rule {
    api_groups = [""]
    resources  = ["pods", "namespaces", "nodes", "services", "endpoints"]
    verbs      = ["get", "list", "watch"]
  }

  rule {
    api_groups = ["apps"]
    resources  = ["replicasets", "deployments", "statefulsets", "daemonsets"]
    verbs      = ["get", "list", "watch"]
  }
}

resource "kubernetes_cluster_role_binding" "alloy" {
  metadata {
    name = "alloy"
  }

  role_ref {
    api_group = "rbac.authorization.k8s.io"
    kind      = "ClusterRole"
    name      = kubernetes_cluster_role.alloy.metadata[0].name
  }

  subject {
    kind      = "ServiceAccount"
    name      = kubernetes_service_account.alloy.metadata[0].name
    namespace = var.observability_namespace
  }
}

resource "kubernetes_config_map" "alloy" {
  metadata {
    name      = "alloy-config"
    namespace = var.observability_namespace
  }

  data = {
    "config.alloy" = <<-ALLOY
      logging {
        level = "info"
      }

      discovery.kubernetes "pods" {
        role = "pod"
      }

      discovery.relabel "pods" {
        targets = discovery.kubernetes.pods.targets

        rule {
          source_labels = ["__meta_kubernetes_namespace"]
          target_label  = "namespace"
        }
        rule {
          source_labels = ["__meta_kubernetes_pod_name"]
          target_label  = "pod"
        }
        rule {
          source_labels = ["__meta_kubernetes_pod_container_name"]
          target_label  = "container"
        }
        rule {
          source_labels = ["__meta_kubernetes_pod_label_app", "__meta_kubernetes_pod_label_app_kubernetes_io_name", "__meta_kubernetes_pod_name"]
          separator     = ";"
          regex         = ";*([^;]+)(;.*)?"
          target_label  = "service_name"
          replacement   = "$1"
        }
        rule {
          source_labels = ["__meta_kubernetes_namespace"]
          target_label  = "service_namespace"
        }
        rule {
          source_labels = ["__meta_kubernetes_pod_uid", "__meta_kubernetes_pod_container_name"]
          separator     = "/"
          target_label  = "__path__"
          replacement   = "/var/log/pods/*$1/*.log"
        }
      }

      local.file_match "pods" {
        path_targets = discovery.relabel.pods.output
      }

      loki.source.file "pods" {
        targets    = local.file_match.pods.targets
        forward_to = [loki.process.pods.receiver]
      }

      loki.process "pods" {
        forward_to = [loki.write.default.receiver]
        stage.cri {}
      }

      loki.write "default" {
        endpoint {
          url = "${var.loki_url}/loki/api/v1/push"
        }
      }

      otelcol.receiver.otlp "default" {
        grpc {
          endpoint = "0.0.0.0:4317"
        }
        http {
          endpoint = "0.0.0.0:4318"
        }
        output {
          metrics = [otelcol.processor.batch.metrics.input]
          traces  = [otelcol.processor.batch.traces.input]
        }
      }

      otelcol.processor.batch "metrics" {
        output {
          metrics = [otelcol.exporter.prometheus.default.input]
        }
      }

      otelcol.processor.batch "traces" {
        output {
          traces = [otelcol.exporter.otlp.tempo.input]
        }
      }

      otelcol.exporter.prometheus "default" {
        forward_to                         = [prometheus.remote_write.prom.receiver]
        resource_to_telemetry_conversion = true
      }

      prometheus.remote_write "prom" {
        endpoint {
          url = "${var.prometheus_remote_write_url}"
        }
      }

      otelcol.exporter.otlp "tempo" {
        client {
          endpoint = "${var.tempo_otlp_grpc}"
          tls {
            insecure = true
          }
        }
      }
    ALLOY
  }
}

resource "kubernetes_service" "alloy" {
  metadata {
    name      = "alloy"
    namespace = var.observability_namespace
  }

  spec {
    selector = { app = "alloy" }

    port {
      name        = "otlp-grpc"
      port        = 4317
      target_port = 4317
    }
    port {
      name        = "otlp-http"
      port        = 4318
      target_port = 4318
    }
    port {
      name        = "http"
      port        = 12345
      target_port = 12345
    }
  }
}

resource "kubernetes_service" "alloy_ui" {
  metadata {
    name      = "alloy-ui"
    namespace = var.observability_namespace
  }

  spec {
    type     = "NodePort"
    selector = { app = "alloy" }

    port {
      name        = "http"
      port        = 12345
      target_port = 12345
      node_port   = 31245
    }
  }
}

resource "kubectl_manifest" "alloy_daemonset" {
  yaml_body = <<-YAML
    apiVersion: apps/v1
    kind: DaemonSet
    metadata:
      name: alloy
      namespace: ${var.observability_namespace}
      labels:
        app: alloy
    spec:
      selector:
        matchLabels:
          app: alloy
      template:
        metadata:
          labels:
            app: alloy
          annotations:
            checksum/alloy-config: ${sha256(kubernetes_config_map.alloy.data["config.alloy"])}
        spec:
          serviceAccountName: ${kubernetes_service_account.alloy.metadata[0].name}
          tolerations:
            - operator: Exists
          containers:
            - name: alloy
              image: grafana/alloy:v1.22.0
              args:
                - run
                - --server.http.listen-addr=0.0.0.0:12345
                - --storage.path=/tmp/alloy
                - /etc/alloy/config.alloy
              ports:
                - name: otlp-grpc
                  containerPort: 4317
                - name: otlp-http
                  containerPort: 4318
                - name: http
                  containerPort: 12345
              securityContext:
                runAsUser: 0
              resources:
                requests:
                  memory: 128Mi
                  cpu: 100m
                limits:
                  memory: 512Mi
                  cpu: 500m
              volumeMounts:
                - name: config
                  mountPath: /etc/alloy
                - name: varlogpods
                  mountPath: /var/log/pods
                  readOnly: true
                - name: storage
                  mountPath: /tmp/alloy
          volumes:
            - name: config
              configMap:
                name: ${kubernetes_config_map.alloy.metadata[0].name}
            - name: varlogpods
              hostPath:
                path: /var/log/pods
                type: Directory
            - name: storage
              emptyDir: {}
  YAML

  depends_on = [
    kubernetes_config_map.alloy,
    kubernetes_service_account.alloy,
    kubernetes_cluster_role_binding.alloy,
  ]
}
