# Operations Runbook

## 1. Repository layout

```text
k8s-otel-observability-lab/
├── Makefile
├── docs/
├── live/
│   └── local-kind/
│       ├── root.hcl                     # remote state + generated k8s/helm/kubectl providers
│       ├── 01-cluster/terragrunt.hcl
│       ├── 02-security/terragrunt.hcl
│       ├── 03-lgtm-backends/terragrunt.hcl
│       ├── 04-telemetry-agents/terragrunt.hcl
│       └── 05-demo-workloads/terragrunt.hcl
└── modules/
    ├── kind-cluster/                    # kind cluster + port mappings
    ├── security-vault/                  # Vault, ESO, per-service identity
    ├── lgtm-backends/                   # Prometheus, Mimir, Loki, Tempo, Grafana, Headlamp
    ├── telemetry-agents/                # Alloy + Beyla DaemonSets
    └── demo-workloads/                  # Online Boutique manifests (vendored)
```

`root.hcl` generates the Kubernetes/Helm/kubectl providers for every layer except `01-cluster`, which uses its own `kind` provider. Each layer stores local Terraform state beside its `terragrunt.hcl`.

---

## 2. Make targets

| Command | What it does |
|---|---|
| `make plan` | `terragrunt run --all -- plan` across all layers |
| `make up` | Applies layers in dependency order, then prints credentials |
| `make down` | Destroys all layers in reverse order (deletes the kind cluster) |
| `make creds` | Prints UI URLs + the Grafana admin password |
| `make headlamp` | `kubectl port-forward svc/headlamp 8081:80` (UI at localhost:8081) |
| `make headlamp-token` | Mints a cluster-admin token for Headlamp login |
| `make status` | `kubectl get pods -A` |

Layer-specific operations:

```bash
cd live/local-kind/03-lgtm-backends
terragrunt plan
terragrunt apply -auto-approve
```

---

## 3. Apply order

```mermaid
flowchart LR
  A["01-cluster"] --> B["02-security"] --> C["03-lgtm-backends"] --> D["04-telemetry-agents"]
  B --> E["05-demo-workloads"]
```

`terragrunt run --all` figures this out from the `dependency` blocks. Requires: Docker running (for kind), `terragrunt`, `terraform`, `kubectl`.

---

## 4. URLs and credentials

| Service | Address | Credentials |
|---|---|---|
| Vault | http://localhost:8200 | Token `root` |
| Grafana | http://localhost:3000 | `admin` / `make creds` |
| Online Boutique | http://localhost:8080 | none |
| Alloy Live Debugging | http://localhost:12345 | none |
| Headlamp | http://localhost:8081 | `make headlamp` + `make headlamp-token` |

`make creds` reads the Grafana password from the ESO-synced `observability/grafana-admin` Secret.

---

## 5. Verification checklist

```bash
export KUBECONFIG=live/local-kind/01-cluster/kubeconfig

# 1. Cluster
kubectl get nodes -o wide

# 2. Security
kubectl -n security get pods
kubectl -n demo get externalsecret
kubectl -n demo get secret

# 3. Backends
kubectl -n observability get pods
kubectl -n observability get svc prometheus-server mimir loki tempo grafana

# 4. Agents (must be two separate DaemonSets)
kubectl -n observability get ds
kubectl -n observability logs ds/alloy --tail=30
kubectl -n observability logs ds/beyla --tail=40

# 5. Demo
kubectl -n demo get pods
kubectl -n demo get svc frontend-external
```

---

## 6. Resource tuning

The full stack + Online Boutique is designed for a **~7 GB WSL2** host and is tight. If pods are `Pending`, `OOMKilled`, or nodes report `MemoryPressure`:

```bash
# Reduce demo load
kubectl --kubeconfig=live/local-kind/01-cluster/kubeconfig -n demo scale deploy/loadgenerator --replicas=0

# Inspect pressure
kubectl --kubeconfig=live/local-kind/01-cluster/kubeconfig describe node | grep -A4 -E 'MemoryPressure|Allocated resources'
```

Levers:

- Lower `recommendationservice` / `loadgenerator` requests in `modules/demo-workloads/manifests/`.
- Raise Mimir/Loki/Tempo memory limits only if the host has headroom.
- Increase WSL memory via `%UserProfile%\.wslconfig` (`memory=12GB`) and `wsl --shutdown`.
- Scale the `demo` namespace down when not demonstrating: `kubectl -n demo scale deploy --all --replicas=0`.

---

## 7. Teardown & reset

```bash
make down          # destroys all layers and deletes the kind cluster
make up            # fresh cluster + stack
```

Vault is dev-mode (in-memory): `make down` loses secrets, and `make up` regenerates them (random values are recreated because state is destroyed with the layers).

---

## 8. Accessing the kind kubeconfig

This lab writes the kubeconfig to a **custom path**, not `~/.kube/config`:

```bash
live/local-kind/01-cluster/kubeconfig
```

Use it directly:

```bash
KUBECONFIG=~/k8s-otel-observability-lab/live/local-kind/01-cluster/kubeconfig k9s
```

or merge it once:

```bash
kind export kubeconfig --name k8s-otel-observability-lab
```
