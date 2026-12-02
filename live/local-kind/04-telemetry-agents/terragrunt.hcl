include "root" {
  path = find_in_parent_folders("root.hcl")
}

terraform {
  source = "../../../modules/telemetry-agents"
}

dependency "cluster" {
  config_path = "../01-cluster"

  mock_outputs = {
    kubeconfig_path = "/tmp/mock-kubeconfig"
  }
}

dependency "security" {
  config_path = "../02-security"

  mock_outputs = {
    demo_namespace = "demo"
  }
}

dependency "lgtm" {
  config_path = "../03-lgtm-backends"

  mock_outputs = {
    observability_namespace     = "observability"
    loki_service                = "http://loki.observability.svc.cluster.local:3100"
    prometheus_remote_write_url = "http://prometheus-server.observability.svc.cluster.local:80/api/v1/write"
    tempo_otlp_grpc             = "tempo-otlp.observability.svc.cluster.local:4317"
  }
}

inputs = {
  kubeconfig_path             = dependency.cluster.outputs.kubeconfig_path
  observability_namespace     = dependency.lgtm.outputs.observability_namespace
  loki_url                    = dependency.lgtm.outputs.loki_service
  prometheus_remote_write_url = dependency.lgtm.outputs.prometheus_remote_write_url
  tempo_otlp_grpc             = dependency.lgtm.outputs.tempo_otlp_grpc
  demo_namespace              = dependency.security.outputs.demo_namespace
}
