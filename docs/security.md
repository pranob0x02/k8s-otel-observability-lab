# Security & Zero-Trust Secrets

## 1. Goal

No passwords in Git, `.tf` files, or environment variables. Every credential is:

1. **Generated** at apply time (`random_password`).
2. **Stored** in HashiCorp Vault (KV-v2).
3. **Scoped** by a Vault policy that a single microservice's identity can read.
4. **Synced** into a native Kubernetes Secret by External Secrets Operator (ESO).

The stronger property in this lab is **per-service least privilege**: each microservice has its **own** ServiceAccount, its own Vault policy, and its own Vault Kubernetes auth role. A service cannot read another service's secret even if it knows the path.

---

## 2. Components

```mermaid
flowchart LR
  subgraph K8s["Kubernetes"]
    SA["ServiceAccount<br/>demo/adservice"]
    ESO["External Secrets Operator<br/>security/external-secrets"]
    ES["ExternalSecret<br/>demo/adservice-credentials"]
    SS["SecretStore<br/>demo/adservice-store"]
    SEC["Secret<br/>demo/adservice-credentials"]
    POD["Pod<br/>serviceAccountName: adservice"]
  end

  subgraph Vault["HashiCorp Vault (dev)"]
    KV["KV-v2<br/>secret/demo/adservice"]
    POL["Policy<br/>adservice-read-policy"]
    ROLE["K8s auth role<br/>adservice"]
    AUTH["auth/kubernetes"]
  end

  POD -->|runs as| SA
  ES -->|references| SS
  SS -->|auth as| SA
  ESO -->|reconciles| ES
  ESO -->|obtains JWT via TokenRequest| SA
  ESO -->|login| AUTH
  AUTH -->|validates SA| ROLE
  ROLE -->|issues token with| POL
  ESO -->|read| KV
  ESO -->|writes| SEC
```

- **Vault (dev mode):** exposed at `http://localhost:8200`, root token `root`. Uses in-memory storage, so a Vault restart wipes secrets; Terraform re-creates them on the next apply.
- **Vault Kubernetes auth:** Vault validates ServiceAccount JWTs against the API server using `kube-root-ca.crt` (`disable_iss_validation = true` for the local cluster).
- **ESO:** bridges Vault and native Kubernetes Secrets.

---

## 3. Per-service identity model

For every service in `var.services` (default: the 11 Online Boutique services), `modules/security-vault/service-identity.tf` creates:

| Resource | Example | Purpose |
|---|---|---|
| `kubernetes_service_account` | `demo/adservice` | Pod identity |
| `random_password` | 24 chars | Generated credential |
| `vault_kv_secret_v2` | `secret/demo/adservice` | Stores the credential |
| `vault_policy` | `adservice-read-policy` | `read` only on `secret/data/demo/adservice` |
| `vault_kubernetes_auth_backend_role` | `adservice` | Binds SA `demo/adservice` → policy |
| `kubectl_manifest` SecretStore | `demo/adservice-store` | Per-service Vault connection using `serviceAccountRef: adservice` |
| `kubectl_manifest` ExternalSecret | `demo/adservice-credentials` | Syncs Vault → K8s Secret |

Key point: the `SecretStore` authenticates **as the service's own ServiceAccount**, not as a shared ESO admin identity. That is what makes the isolation real at the Vault layer.

```mermaid
flowchart TB
  subgraph "Service A (paymentservice)"
    A_SA["SA paymentservice"]
    A_SS["SecretStore paymentservice-store"]
    A_ES["ExternalSecret paymentservice-credentials"]
    A_POL["Vault policy: read secret/data/demo/paymentservice"]
  end
  subgraph "Service B (adservice)"
    B_SA["SA adservice"]
    B_SS["SecretStore adservice-store"]
    B_ES["ExternalSecret adservice-credentials"]
    B_POL["Vault policy: read secret/data/demo/adservice"]
  end
  A_SS -->|token for SA| A_POL
  B_SS -->|token for SA| B_POL
  B_ES -. "denied" .-> A_POL
  A_ES -. "denied" .-> B_POL
```

---

## 4. End-to-end connection flow

```mermaid
sequenceDiagram
  autonumber
  participant TF as Terraform (layer 02)
  participant V as Vault
  participant SA as K8s ServiceAccount
  participant ESO as ESO controller
  participant API as K8s API
  participant K as K8s Secret
  participant P as Pod

  TF->>V: write secret/demo/adservice (random 24 chars)
  TF->>V: create policy adservice-read-policy
  TF->>V: create auth role adservice → SA demo/adservice
  TF->>API: create SA demo/adservice
  TF->>API: create SecretStore adservice-store
  TF->>API: create ExternalSecret adservice-credentials

  ESO->>API: TokenRequest for SA adservice
  API-->>ESO: short-lived JWT
  ESO->>V: POST /v1/auth/kubernetes/login (role adservice, JWT)
  V->>API: TokenReview / validates SA + namespace
  V-->>ESO: Vault token scoped to adservice-read-policy
  ESO->>V: GET /v1/secret/data/demo/adservice
  V-->>ESO: data
  ESO->>K: create/update Secret adservice-credentials
  K-->>P: envFrom / volume mount (when referenced)
```

---

## 5. Platform identity (Grafana)

Grafana is not a demo microservice, but it also needs zero-hardcoded credentials. `modules/lgtm-backends/grafana.tf` applies the same pattern:

- SA `observability/grafana-secrets` (distinct from the Grafana chart's own SA to avoid a collision).
- Vault policy `grafana-read-policy` → `secret/data/observability/grafana`.
- Vault role `grafana` → SA `observability/grafana-secrets`.
- `SecretStore grafana-store` + `ExternalSecret grafana-admin`.
- Grafana chart consumes the secret via `admin.existingSecret: grafana-admin`.

The Headlamp token is generated by Kubernetes and stored in Vault at `secret/platform/headlamp`.

---

## 6. Least-privilege caveat

The Vault policy/role isolation is per **ServiceAccount**. Kubernetes Secrets, however, are **namespace-scoped**: once ESO writes `adservice-credentials` into `demo`, any pod in `demo` with RBAC permission to read Secrets could mount it. This lab demonstrates isolation at the **Vault auth** layer; strict pod-level isolation would need separate namespaces per service and/or tighter RBAC.

---

## 7. Verification

```bash
KUBECONFIG=live/local-kind/01-cluster/kubeconfig

# Per-service ExternalSecrets + synced Secrets
kubectl --kubeconfig=$KUBECONFIG -n demo get externalsecret
kubectl --kubeconfig=$KUBECONFIG -n demo get secret

# Inspect one
kubectl --kubeconfig=$KUBECONFIG -n demo describe externalsecret adservice-credentials

# Vault side (inside the Vault pod)
kubectl --kubeconfig=$KUBECONFIG -n security exec deploy/vault -- \
  sh -c 'VAULT_TOKEN=root vault kv get secret/demo/adservice'

# Prove isolation: a policy only has read on its own path
kubectl --kubeconfig=$KUBECONFIG -n security exec deploy/vault -- \
  sh -c 'VAULT_TOKEN=root vault policy read adservice-read-policy'
```

---

## 8. Why Vault writes are serialized after ESO

During early iterations, creating many Vault objects in parallel with the **ESO Helm install** caused a transient failure:

```
failed to lookup token ... read: connection reset by peer
```

Root cause: Vault is reached over a **kind NodePort** (`127.0.0.1:8200`). ESO's install creates several Kubernetes Services, which makes kube-proxy resync iptables and flush conntrack entries for NodePort flows — resetting the Terraform Vault provider's keep-alive connection mid-request.

Fix: all Vault identity resources (`vault_auth_backend`, `vault_kv_secret_v2`, `vault_policy`, etc.) now `depends_on` the ESO release, so no NodePort traffic to Vault is in flight while ESO churns Services. See [troubleshooting.md](troubleshooting.md#1-vault-connection-reset-during-eso-install).
