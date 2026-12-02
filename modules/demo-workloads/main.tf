terraform {
  required_providers {
    kubectl = {
      source  = "alekc/kubectl"
      version = "~> 2.1"
    }
  }
}

locals {
  files = fileset("${path.module}/manifests", "*.yaml")

  docs = {
    for f in local.files :
    trimsuffix(f, ".yaml") => yamldecode(file("${path.module}/manifests/${f}"))
  }
}

resource "kubectl_manifest" "workloads" {
  for_each  = local.docs
  yaml_body = yamlencode(each.value)
}
