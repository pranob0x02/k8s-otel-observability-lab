# Architecture

## 1. Cluster topology

`modules/kind-cluster` creates a single `kind` cluster named `k8s-otel-observability-lab` with **one control-plane** and **two worker** nodes. Host ports are mapped from the control-plane node to NodePort Services so the UIs are reachable at familiar `localhost` ports without `kubectl port-forward`.

```mermaid
flowchart LR
  subgraph Host["Host (WSL2 / Linux)"]
    P8200["8200"]
    P3000["3000"]
    P8080["8080"]
    P12345["12345"]
  end

  subgraph CP["control-plane node"]
    N30820["NodePort 30820"]
    N30300["NodePort 30300"]
    N30080["NodePort 30080"]
    N31245["NodePort 31245"]
  end

  subgraph W1["worker-0"]
    A1["Alloy + Beyla pods"]
    B1["demo / observability pods"]
  end

  subgraph W2["worker-1"]
    A2["Alloy + Beyla pods"]
    B2["demo / observability pods"]
  end

  P8200 --> N30820
  P3000 --> N30300
  P8080 --> N30080
  P12345 --> N31245

  CP --- W1
  CP --- W2
```

### Host port map

| Host | NodePort | Service |
|---|---|---|
| `8200` | `30820` | Vault UI (`security/vault`) |
| `3000` | `30300` | Grafana (`observability/grafana`) |
| `8080` | `30080` | Online Boutique frontend (`demo/frontend-external`) |
| `12345` | `31245` | Alloy Live Debugging UI (`observability/alloy-ui`) |
| `8081` | `30081` | Headlamp (`kube-system/headlamp`) — **port-forward**, no host map |

Headlamp is exposed as NodePort `30081`, but the cluster was created without a `8081` host mapping (kind mappings are immutable). Use `make headlamp`.

---

## 2. Namespaces

| Namespace | Managed by | Contents |
|---|---|---|
| `security` | 02 | Vault, External Secrets Operator |
| `demo` | 02 (SAs/secrets) + 05 (apps) | Online Boutique, 11 per-service ServiceAccounts, synced Secrets |
| `observability` | 03 + 04 | Prometheus, Mimir, Loki, Tempo, Grafana, Alloy, Beyla |
| `kube-system` | 03 | Headlamp |
| `local-path-storage` | kind/system | optional local provisioner |

---

## 3. Layer dependency graph

Terragrunt enforces the apply order from each layer's `dependency` blocks:

```mermaid
flowchart LR
  L01["01-cluster<br/>kind + kubeconfig"]
  L02["02-security<br/>Vault + ESO + per-service identity"]
  L03["03-lgtm-backends<br/>Prometheus/Mimir/Loki/Tempo/Grafana/Headlamp"]
  L04["04-telemetry-agents<br/>Alloy + Beyla DaemonSets"]
  L05["05-demo-workloads<br/>Online Boutique"]

  L01 --> L02
  L02 --> L03
  L03 --> L04
  L02 --> L05
  L04 -. instruments .-> L05
```

- `01-cluster` outputs `kubeconfig_path`; every downstream layer consumes it.
- `02-security` outputs `demo_namespace` + `security_namespace`; `03` and `05` consume them.
- `03-lgtm-backends` outputs service endpoints (`prometheus_remote_write_url`, `loki_service`, `tempo_otlp_grpc`, `observability_namespace`); `04` consumes them.
- `05-demo-workloads` only depends on `01` (kubeconfig) and `02` (ServiceAccounts/namespace). Beyla picks the pods up once they exist.

Run everything in dependency order:

```bash
make up      # terragrunt run --all -- apply
make down    # terragrunt run --all -- destroy
```

---

## 4. Components

| Component | Namespace | Kind | Image / chart | Port(s) | Role |
|---|---|---|---|---|---|
| Vault | `security` | Helm `hashicorp/vault` (dev) | `hashicorp/vault` | 8200 / NodePort 30820 | KV-v2 secrets, Kubernetes auth |
| External Secrets Operator | `security` | Helm `external-secrets` | `external-secrets` | — | Sync Vault → K8s Secrets |
| Prometheus | `observability` | Helm `prometheus-community/prometheus` (server only) | `quay.io/prometheus/prometheus` | 9090 / svc 80 | Scrape, SLO rules, remote-write, remote-write receiver |
| Mimir | `observability` | raw Deployment (`target: all`) | `grafana/mimir:3.2.7` | 9009 (HTTP), 9095 (gRPC) | Long-term metrics (Prometheus-compatible) |
| Loki | `observability` | Helm `grafana/loki` chart `7.7.0`, `SingleBinary` | `grafana/loki:3.6.x` | 3100 | Log storage/query |
| Tempo | `observability` | Helm `grafana/tempo` | `grafana/tempo` | 3200 (query), 4317/4318 (OTLP) | Trace storage + metrics generator |
| `tempo-otlp` | `observability` | raw Service (selector on Tempo) | — | 4317, 4318 | Guaranteed OTLP entry point for Alloy |
| Grafana | `observability` | Helm `grafana/grafana` | `grafana/grafana` | 3000 / NodePort 30300 | Dashboards + Explore + correlation |
| Headlamp | `kube-system` | Helm `kubernetes-sigs/headlamp` | `headlamp` | 30081 | Kubernetes resource UI |
| Alloy | `observability` | raw DaemonSet | `grafana/alloy:v1.22.0` | 4317/4318/12345 | Logs + OTLP collector on every node |
| Beyla | `observability` | raw DaemonSet (privileged) | `grafana/beyla:3.45.0` | — | eBPF RED metrics + traces |
| Online Boutique | `demo` | raw manifests | `us-central1-docker.pkg.dev/online-boutique-ci/...:v0.10.7` | 8080 frontend | Workload |

---

## 5. Per-layer highlights

### 01 — Cluster (`modules/kind-cluster`)
- `tehcyx/kind` provider `~> 0.6.0`.
- Control-plane holds the `extra_port_mappings`; two worker nodes for spreading pods.
- kubeconfig written to `live/local-kind/01-cluster/kubeconfig` (not the default `~/.kube/config`), which is why tools like k9s need `KUBECONFIG=...`.

### 02 — Security (`modules/security-vault`)
See [security.md](security.md). Summary:
- Vault dev server (KV-v2) + ESO.
- Vault Kubernetes auth backend wired to `kube-root-ca.crt`.
- **For each of 11 services:** `ServiceAccount`, scoped `vault_policy`, `vault_kubernetes_auth_backend_role`, `SecretStore`, `ExternalSecret`, and a generated 24-char secret at `secret/demo/<service>`.

### 03 — LGTM backends (`modules/lgtm-backends`)
See [observability.md](observability.md). Summary:
- **Prometheus** (no operator, no exporters): server-only chart with `web.enable-remote-write-receiver`, `remote_write → Mimir`, and SLO rules in `serverFiles.alerting_rules.yml`.
- **Mimir**: single binary (`target: all`), filesystem storage, `multitenancy_enabled: false`, `activity_tracker.filepath` under `/data`.
- **Loki**: modern chart `SingleBinary`, filesystem storage (`chunks_directory`/`rules_directory`), `volume_enabled: true`, `chunksCache`/`resultsCache`/`gateway` disabled, emptyDir at `/var/loki`.
- **Tempo**: single binary, local storage, metrics generator (`service-graphs`, `span-metrics`, `local-blocks`) remote-writing to Mimir.
- **Grafana**: admin creds from Vault via ESO; datasources wired for correlation.
- **Headlamp**: cluster-admin SA + token stored in Vault (`secret/platform/headlamp`).

### 04 — Telemetry agents (`modules/telemetry-agents`)
See [observability.md](observability.md). Summary:
- **Alloy DaemonSet**: tails `/var/log/pods`, derives `service_name`/`service_namespace`/`namespace`/`pod`/`container`, ships to Loki; receives OTLP from Beyla, forwards metrics to Prometheus (remote-write) and traces to Tempo.
- **Beyla DaemonSet**: privileged + `hostPID`, instruments the `demo` namespace, sends OTLP to Alloy; experimental log enricher injects `trace_id`/`span_id`.

### 05 — Demo workloads (`modules/demo-workloads`)
- Vendored Online Boutique v0.10.7 manifests (24 objects: 12 Deployments incl. `redis-cart`, 12 Services).
- Upstream ServiceAccounts are **removed**; pods use the per-service SAs created by layer 02.
- `frontend-external` is converted from `LoadBalancer` to `NodePort 30080` (host `8080`).
- Applied with `kubectl_manifest` `for_each` over `manifests/*.yaml`.

---

## 6. Storage model

| Component | Storage | Persistence |
|---|---|---|
| Prometheus | `emptyDir` | Ephemeral |
| Mimir | `emptyDir` at `/data` (filesystem backend) | Ephemeral |
| Loki | `emptyDir` at `/var/loki` (filesystem backend) | Ephemeral |
| Tempo | `emptyDir` at `/var/tempo` + `/tmp` generator WAL | Ephemeral |
| Vault | dev mode in-memory | Ephemeral (re-apply recreates secrets) |

This is intentional for a local lab. Production would use PVCs / object storage (S3/MinIO/GCS).
