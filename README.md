# k8s-otel-observability-lab

A local-first, production-style **zero-sidecar Kubernetes observability platform**, built with **Terragrunt + Terraform** on a multi-node `kind` cluster.

It combines:

- **LGTM backends:** Grafana, Loki, Tempo, Mimir — plus **Prometheus** for scraping and SLO rules.
- **Zero-code eBPF auto-instrumentation:** Grafana **Beyla** DaemonSet producing RED metrics and distributed traces from unmodified apps.
- **Node-level collection:** Grafana **Alloy** DaemonSet shipping logs and fanning out OTLP (metrics → Prometheus, traces → Tempo).
- **Zero-trust secrets:** per-microservice Kubernetes ServiceAccounts with scoped Vault policies, synced by External Secrets Operator.
- **A real demo workload:** Google Online Boutique (11 microservices + redis + load generator).

Everything is layered and reproducible with `make up` / `make down`.

---

## Architecture

```mermaid
flowchart TB
  subgraph Host["Host ports"]
    direction LR
    P8200["8200"]
    P3000["3000"]
    P8080["8080"]
    P12345["12345"]
  end

  subgraph Kind["kind: 1 control-plane + 2 workers"]
    subgraph Sec["security"]
      Vault["Vault (dev)<br/>NodePort 30820"]
      ESO["External Secrets Operator"]
    end
    subgraph Demo["demo"]
      OB["Online Boutique<br/>per-service SA"]
    end
    subgraph Obs["observability"]
      Beyla["Beyla DaemonSet<br/>eBPF"]
      Alloy["Alloy DaemonSet"]
      Prom["Prometheus"]
      Mimir["Mimir"]
      Loki["Loki"]
      Tempo["Tempo"]
      Graf["Grafana"]
    end
  end

  P8200 --> Vault
  P3000 --> Graf
  P8080 --> OB
  P12345 --> Alloy

  OB -->|syscalls| Beyla
  OB -->|stdout → /var/log/pods| Alloy
  Beyla -->|OTLP| Alloy
  Alloy -->|logs| Loki
  Alloy -->|remote_write| Prom
  Alloy -->|OTLP| Tempo
  Prom -->|remote_write| Mimir
  Tempo -->|span metrics| Mimir
  Graf --> Mimir
  Graf --> Loki
  Graf --> Tempo
  Vault <-->|K8s auth| ESO
  ESO -->|sync secrets| OB
```

---

## Quick start

```bash
cd ~/k8s-otel-observability-lab
make up       # applies layers 01 → 05 in dependency order
make creds    # URLs + Grafana password
```

| UI | URL |
|---|---|
| Vault | http://localhost:8200 (token `root`) |
| Grafana | http://localhost:3000 |
| Online Boutique | http://localhost:8080 |
| Alloy Live Debugging | http://localhost:12345 |
| Headlamp | http://localhost:8081 (`make headlamp`) |

Teardown: `make down`.

---

## Documentation

Full docs live in [`docs/`](docs/):

| Document | Contents |
|---|---|
| [docs/README.md](docs/README.md) | Overview, architecture, quick start, limitations |
| [docs/architecture.md](docs/architecture.md) | Cluster topology, namespaces, layer graph, component reference, storage |
| [docs/security.md](docs/security.md) | Zero-trust secrets, per-service Vault/ESO flow, least privilege |
| [docs/observability.md](docs/observability.md) | Metrics/logs/traces pipelines, SLOs, Grafana correlation |
| [docs/operations.md](docs/operations.md) | Make targets, lifecycle, verification, resource tuning |
| [docs/troubleshooting.md](docs/troubleshooting.md) | Every issue hit and its fix |

Rendered diagrams (Mermaid → SVG/PNG) are in [`docs/diagrams/`](docs/diagrams/) for portfolios/slides.

---

## Layer layout

| Layer | Directory | Contents |
|---|---|---|
| 01 | `live/local-kind/01-cluster` | kind cluster + host port mappings |
| 02 | `live/local-kind/02-security` | Vault, ESO, per-service SA/policy/role/SecretStore/ExternalSecret |
| 03 | `live/local-kind/03-lgtm-backends` | Prometheus, Mimir, Loki, Tempo, Grafana, Headlamp |
| 04 | `live/local-kind/04-telemetry-agents` | Alloy + Beyla DaemonSets |
| 05 | `live/local-kind/05-demo-workloads` | Online Boutique v0.10.7 |

Modules live in `modules/` (`kind-cluster`, `security-vault`, `lgtm-backends`, `telemetry-agents`, `demo-workloads`).

---

## Known limitations

- **WSL2 kernel:** Beyla 3.x needs a `security_socket_accept` kprobe that WSL2 5.15 lacks (only `sock_alloc` exists), so instrumentation can be partial. The `grafana/beyla:2.8.5` v2 line is the fallback; a native Linux host/VM is the robust option.
- **Ephemeral backends:** Mimir, Loki, Tempo, Prometheus use `emptyDir` (no PVCs). Data resets on reschedule.
- **No Alertmanager:** Prometheus evaluates SLO rules but notifications are not routed.
- **Trace → Logs** needs `trace_id` in the log lines; stock Online Boutique doesn't emit it, so the experimental Beyla log enricher is enabled.
- Designed for a **~7 GB WSL2** host; see [docs/operations.md](docs/operations.md#resource-tuning).
