variable "vault_root_token" {
  type        = string
  description = "Root token for local Vault dev server"
  default     = "root"
}

variable "demo_namespace" {
  type        = string
  description = "Namespace where demo microservice ServiceAccounts and Kubernetes Secrets live"
  default     = "demo"
}

variable "services" {
  type = map(object({
    secret_path = string
    secret_keys = list(string)
  }))
  description = "Per-microservice least-privilege secret identity (Vault KV path + secret keys)"
  default = {
    frontend = {
      secret_path = "demo/frontend"
      secret_keys = ["session-encryption-key"]
    }
    cartservice = {
      secret_path = "demo/cartservice"
      secret_keys = ["redis-password"]
    }
    productcatalogservice = {
      secret_path = "demo/productcatalogservice"
      secret_keys = ["catalog-db-password"]
    }
    currencyservice = {
      secret_path = "demo/currencyservice"
      secret_keys = ["exchange-rate-api-key"]
    }
    paymentservice = {
      secret_path = "demo/paymentservice"
      secret_keys = ["payment-provider-api-key"]
    }
    shippingservice = {
      secret_path = "demo/shippingservice"
      secret_keys = ["carrier-api-key"]
    }
    emailservice = {
      secret_path = "demo/emailservice"
      secret_keys = ["smtp-password"]
    }
    checkoutservice = {
      secret_path = "demo/checkoutservice"
      secret_keys = ["order-signing-key"]
    }
    recommendationservice = {
      secret_path = "demo/recommendationservice"
      secret_keys = ["recommendation-api-key"]
    }
    adservice = {
      secret_path = "demo/adservice"
      secret_keys = ["ad-network-api-key"]
    }
    loadgenerator = {
      secret_path = "demo/loadgenerator"
      secret_keys = ["load-test-token"]
    }
  }
}
