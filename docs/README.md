# k8s-otel-observability-lab — Documentation

A local-first, production-style **zero-sidecar observability platform** on Kubernetes (`kind`), built with **Terragrunt + Terraform** and a modern **LGTM** stack (Grafana, Loki, Tempo, Mimir) plus **Prometheus**, **Grafana Alloy**, and **Grafana Beyla (eBPF)**.

The lab demonstrates five things end-to-end:

1. **IaC** — a layered kind cluster (cluster → security → backends → agents → workloads).
2. **Zero-trust secrets** — per-microservice Kubernetes ServiceAccounts, scoped Vault policies, and ESO-synced credentials (no hardcoded passwords).
3. **Zero-sidecar telemetry** — node-level Alloy + Beyla DaemonSets, no per-pod proxies or collectors.
4. **eBPF auto-instrumentation** — RED metrics and distributed traces from unmodified applications.
5. **Full telemetry correlation** — Metrics ⇄ Traces ⇄ Logs keyed by `trace_id` in Grafana.

---

## Architecture at a glance

```mermaid
flowchart TB
  subgraph Host["WSL2 / Linux host"]
    direction LR
    H8200["localhost:8200"]
    H3000["localhost:3000"]
    H8080["localhost:8080"]
    H12345["localhost:12345"]
  end

  subgraph Kind["kind: k8s-otel-observability-lab (1 control-plane + 2 workers)"]
    direction TB

    subgraph SecNS["namespace: security"]
      Vault["HashiCorp Vault (dev)<br/>NodePort 30820"]
      ESO["External Secrets Operator"]
    end

    subgraph DemoNS["namespace: demo"]
      Boutique["Online Boutique v0.10.7<br/>11 microservices + redis-cart<br/>per-service ServiceAccount"]
    end

    subgraph ObsNS["namespace: observability"]
      Beyla["Beyla DaemonSet<br/>eBPF auto-instrumentation"]
      Alloy["Alloy DaemonSet<br/>logs + OTLP fan-out"]
      Prom["Prometheus<br/>(scrape + SLO rules)"]
      Mimir["Mimir<br/>(long-term metrics)"]
      Loki["Loki 3.x<br/>(logs)"]
      Tempo["Tempo<br/>(traces + span metrics)"]
      Graf["Grafana<br/>(LGTM UI + correlation)"]
    end

    subgraph SysNS["namespace: kube-system"]
      Headlamp["Headlamp<br/>NodePort 30081"]
    end
  end

  H8200 --> Vault
  H3000 --> Graf
  H8080 --> Boutique
  H12345 --> Alloy
  Headlamp -. "make headlamp" .-> HHeadlamp["localhost:8081"]

  Boutique -->|OTLP metrics/traces| Beyla
  Beyla -->|OTLP| Alloy
  Alloy -->|logs| Loki
  Alloy -->|metrics remote_write| Prom
  Alloy -->|traces OTLP| Tempo
  Prom -->|remote_write| Mimir
  Tempo -->|span metrics / service graph| Mimir
  Graf -->|query| Mimir
  Graf -->|query| Loki
  Graf -->|query| Tempo
  ESO -->|sync secrets| Boutique
  Vault <-->|Kubernetes auth| ESO
```

---

## Quick start

```bash
cd ~/k8s-otel-observability-lab
make up        # applies layers 01 → 05 via Terragrunt
make creds     # prints URLs + Grafana password
```

| UI | URL | Notes |
|---|---|---|
| Vault | http://localhost:8200 | Token: `root` |
| Grafana | http://localhost:3000 | admin + password from `make creds` |
| Online Boutique | http://localhost:8080 | after layer 05 |
| Alloy Live Debugging | http://localhost:12345 | pipeline graph |
| Headlamp | http://localhost:8081 | run `make headlamp` (port-forward) |

Tear down:

```bash
make down
```

---

## Documentation index

| Document | Contents |
|---|---|
| [architecture.md](architecture.md) | Cluster topology, namespaces, layer dependency graph, component reference, storage |
| [security.md](security.md) | Zero-trust secrets: Vault, per-service identity, ESO flow, least-privilege |
| [observability.md](observability.md) | Metrics/logs/traces pipelines, SLO rules, Grafana datasources, correlation |
| [operations.md](operations.md) | Repo layout, Make targets, lifecycle, verification checklist, resource tuning |
| [troubleshooting.md](troubleshooting.md) | Every issue encountered and the fix (Vault conntrack, Mimir, Loki, Tempo, Beyla, Alloy) |

---

## Layer summary

| Layer | Directory | What it deploys |
|---|---|---|
| 01 | `live/local-kind/01-cluster` | kind cluster: 1 control-plane + 2 workers, host port mappings |
| 02 | `live/local-kind/02-security` | Vault, ESO, Vault k8s auth, **per-service** SA/policy/role/SecretStore/ExternalSecret |
| 03 | `live/local-kind/03-lgtm-backends` | Prometheus, Mimir, Loki, Tempo, Grafana, Headlamp |
| 04 | `live/local-kind/04-telemetry-agents` | Alloy DaemonSet (logs + OTLP) and Beyla DaemonSet (eBPF) |
| 05 | `live/local-kind/05-demo-workloads` | Online Boutique (11 services + redis + load generator) |

---

## Known limitations (read this)

- **WSL2 kernel:** Beyla 3.x requires a `security_socket_accept` kprobe that is **absent** on the WSL2 5.15 kernel (only `sock_alloc` exists). Beyla logs `couldn't load tracer` for some processes, so instrumentation can be partial. The `grafana/beyla:2.8.5` line probes `sock_alloc` and is the known fallback; a native Linux host/VM is the robust option.
- **Ephemeral storage:** Mimir, Loki, Tempo, and Prometheus run on `emptyDir` (no PVC) for a small local footprint. Data does not survive pod reschedules.
- **No Alertmanager:** Prometheus evaluates SLO alert rules, but the notification path (Alertmanager) is intentionally not deployed.
- **Trace → Logs** requires `trace_id` in the log lines. Stock Online Boutique does not emit it; the lab enables Beyla's experimental **log enricher** to inject it.
- **7 GB WSL:** the full stack plus Online Boutique is tight. See [operations.md](operations.md#resource-tuning) for levers.
