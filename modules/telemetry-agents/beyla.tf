resource "kubernetes_service_account" "beyla" {
  metadata {
    name      = "beyla"
    namespace = var.observability_namespace
  }
}

resource "kubernetes_cluster_role" "beyla" {
  metadata {
    name = "beyla"
  }

  rule {
    api_groups = ["apps"]
    resources  = ["replicasets"]
    verbs      = ["list", "watch"]
  }

  rule {
    api_groups = [""]
    resources  = ["pods", "services", "nodes"]
    verbs      = ["list", "watch"]
  }
}

resource "kubernetes_cluster_role_binding" "beyla" {
  metadata {
    name = "beyla"
  }

  role_ref {
    api_group = "rbac.authorization.k8s.io"
    kind      = "ClusterRole"
    name      = kubernetes_cluster_role.beyla.metadata[0].name
  }

  subject {
    kind      = "ServiceAccount"
    name      = kubernetes_service_account.beyla.metadata[0].name
    namespace = var.observability_namespace
  }
}

resource "kubernetes_config_map" "beyla" {
  metadata {
    name      = "beyla-config"
    namespace = var.observability_namespace
  }

  data = {
    "beyla-config.yml" = <<-YAML
      discovery:
        instrument:
          - k8s_namespace: ${var.demo_namespace}
    YAML

    "obi-config.yml" = <<-YAML
      ebpf:
        log_enricher:
          services:
            - service:
                - k8s_namespace: ${var.demo_namespace}
          field_names:
            trace_id: trace_id
            span_id: span_id
          plain_text:
            enabled: true
            placement: suffix
            multiline: each_line
    YAML
  }
}

resource "kubectl_manifest" "beyla_daemonset" {
  yaml_body = <<-YAML
    apiVersion: apps/v1
    kind: DaemonSet
    metadata:
      name: beyla
      namespace: ${var.observability_namespace}
      labels:
        app: beyla
    spec:
      selector:
        matchLabels:
          app: beyla
      template:
        metadata:
          labels:
            app: beyla
          annotations:
            checksum/beyla-config: ${sha256(kubernetes_config_map.beyla.data["beyla-config.yml"])}
        spec:
          serviceAccountName: ${kubernetes_service_account.beyla.metadata[0].name}
          hostPID: true
          tolerations:
            - operator: Exists
          containers:
            - name: beyla
              image: grafana/beyla:3.45.0
              securityContext:
                privileged: true
              env:
                - name: BEYLA_CONFIG_PATH
                  value: /config/beyla-config.yml:/config/obi-config.yml
                - name: OTEL_EXPORTER_OTLP_ENDPOINT
                  value: http://alloy.${var.observability_namespace}.svc.cluster.local:4318
              resources:
                requests:
                  memory: 128Mi
                  cpu: 100m
                limits:
                  memory: 512Mi
                  cpu: 500m
              volumeMounts:
                - name: beyla-config
                  mountPath: /config
                - name: bpffs
                  mountPath: /sys/fs/bpf
                  mountPropagation: HostToContainer
          volumes:
            - name: beyla-config
              configMap:
                name: ${kubernetes_config_map.beyla.metadata[0].name}
            - name: bpffs
              hostPath:
                path: /sys/fs/bpf
                type: Directory
  YAML

  depends_on = [
    kubernetes_config_map.beyla,
    kubernetes_service_account.beyla,
    kubernetes_cluster_role_binding.beyla,
    kubectl_manifest.alloy_daemonset,
  ]
}
