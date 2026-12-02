include "root" {
  path = find_in_parent_folders("root.hcl")
}

terraform {
  source = "../../../modules/demo-workloads"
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

inputs = {
  kubeconfig_path = dependency.cluster.outputs.kubeconfig_path
  demo_namespace  = dependency.security.outputs.demo_namespace
}
