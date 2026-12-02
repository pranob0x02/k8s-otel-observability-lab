include "root" {
  path = find_in_parent_folders("root.hcl")
}

terraform {
  source = "../../../modules/kind-cluster"
}

inputs = {
  cluster_name    = "k8s-otel-observability-lab"
  kubeconfig_path = "${get_terragrunt_dir()}/kubeconfig"
}
