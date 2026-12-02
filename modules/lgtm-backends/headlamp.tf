resource "helm_release" "headlamp" {
  name       = "headlamp"
  repository = format("%s://%s.github.io/headlamp/", "https", "kubernetes-sigs")
  chart      = "headlamp"
  namespace  = "kube-system"
  wait       = true
  timeout    = 300

  values = [
    yamlencode({
      service = {
        type     = "NodePort"
        nodePort = 30081
      }
    })
  ]

  depends_on = [
    time_sleep.wait_for_vault_identity,
    vault_kv_secret_v2.headlamp,
  ]
}

resource "kubernetes_service_account" "headlamp_admin" {
  metadata {
    name      = "headlamp-platform-admin"
    namespace = "kube-system"
  }
}

resource "kubernetes_cluster_role_binding" "headlamp_admin" {
  metadata {
    name = "headlamp-platform-admin"
  }

  role_ref {
    api_group = "rbac.authorization.k8s.io"
    kind      = "ClusterRole"
    name      = "cluster-admin"
  }

  subject {
    kind      = "ServiceAccount"
    name      = "headlamp-platform-admin"
    namespace = "kube-system"
  }
}

resource "kubernetes_secret" "headlamp_token" {
  metadata {
    name      = "headlamp-platform-admin-token"
    namespace = "kube-system"
    annotations = {
      "kubernetes.io/service-account.name" = "headlamp-platform-admin"
    }
  }

  type = "kubernetes.io/service-account-token"

  depends_on = [kubernetes_cluster_role_binding.headlamp_admin]
}

resource "vault_kv_secret_v2" "headlamp" {
  mount = "secret"
  name  = "platform/headlamp"

  data_json = jsonencode({
    url   = "http://localhost:8081"
    token = kubernetes_secret.headlamp_token.data["token"]
  })

  depends_on = [time_sleep.wait_for_vault_identity]
}
