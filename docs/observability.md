# Observability: Metrics, Logs, Traces & Correlation

The lab uses two layers of observability:

- **Backends (`03-lgtm-backends`):** Prometheus, Mimir, Loki, Tempo, Grafana.
- **Agents (`04-telemetry-agents`):** Grafana Alloy + Grafana Beyla as **node-level DaemonSets** — no sidecars, no per-pod collectors.

```mermaid
flowchart LR
  subgraph Demo["namespace: demo"]
    APP["Online Boutique pods<br/>(unmodified)"]
  end

  subgraph Node["Every node (DaemonSet)"]
    BEYLA["Beyla<br/>eBPF"]
    ALLOY["Alloy<br/>collector"]
  end

  subgraph Obs["namespace: observability"]
    PROM["Prometheus"]
    MIMIR["Mimir"]
    LOKI["Loki"]
    TEMPO["Tempo"]
    GRAF["Grafana"]
  end

  APP -->|syscalls / stdout| BEYLA
  APP -->|stdout → /var/log/pods| ALLOY
  BEYLA -->|OTLP metrics + traces :4318| ALLOY
  ALLOY -->|logs| LOKI
  ALLOY -->|metrics remote_write| PROM
  ALLOY -->|traces OTLP :4317| TEMPO
  PROM -->|remote_write| MIMIR
  TEMPO -->|span metrics / service graph| MIMIR
  GRAF --> MIMIR
  GRAF --> LOKI
  GRAF --> TEMPO
```

---

## 1. Metrics pipeline

```mermaid
flowchart LR
  subgraph Beyla
    B_MET["OTLP metrics"]
  end
  subgraph Alloy
    R["otelcol.receiver.otlp<br/>:4317 / :4318"]
    PB["otelcol.processor.batch.metrics"]
    EP["otelcol.exporter.prometheus<br/>resource_to_telemetry_conversion=true"]
    RW["prometheus.remote_write.prom"]
  end
  subgraph Prometheus
    RWR["web.enable-remote-write-receiver"]
    TSDB["local TSDB (6h)"]
    RR["remote_write"]
    RULES["SLO alert rules"]
  end
  Mimir["Mimir :9009<br/>/api/v1/push"]

  B_MET --> R --> PB --> EP --> RW
  RW -->|POST /api/v1/write| RWR
  RWR --> TSDB
  TSDB --> RULES
  TSDB --> RR --> Mimir
```

Two sources feed Mimir:

1. **Beyla → Alloy → Prometheus → Mimir.** Beyla exports OTLP metrics; Alloy converts them to Prometheus and remote-writes them to Prometheus's remote-write receiver. Prometheus then remote-writes its TSDB to Mimir for long-term storage.
2. **Tempo metrics generator → Mimir** (span metrics + service graphs), so the Tempo `serviceMap`/`tracesToMetrics` panels have data.

Prometheus also uses the chart's default scrape configs (kubelet/cAdvisor, API server, service endpoints), so cluster metrics flow to Mimir too.

### Why this shape?

- **Prometheus** evaluates SLO rules on recent data (low latency) and provides a familiar scrape/alert engine.
- **Mimir** is the long-term, Prometheus-compatible store that Grafana queries by default.
- **Alloy** is the single OTLP fan-out point from Beyla; it uses `resource_to_telemetry_conversion = true` so OTel resource attributes (e.g. `service.name`) become Prometheus labels (`service_name`) — which the SLO rules and dashboards depend on.

### SLO rules

Defined in `modules/lgtm-backends/observability.tf` → Prometheus `serverFiles.alerting_rules.yml`:

| Alert | Expression (summary) | For | Severity |
|---|---|---|---|
| `DemoServiceHighErrorRate` | `5xx / total > 0.05` per `service_name` | 5m | warning |
| `DemoServiceHighErrorRateCritical` | `5xx / total > 0.20` per `service_name` | 2m | critical |
| `DemoServiceSlowRequests` | `< 95%` of requests under `0.5s` per `service_name` | 5m | warning |

Metric contract used by the rules (produced by Beyla → Alloy): `http_server_request_duration_seconds_count`, `..._bucket`, `..._sum`, with labels `service_name`, `http_response_status_code`.

> Alertmanager is intentionally disabled. Prometheus evaluates the rules; alerts are visible in Prometheus but not routed/notified.

---

## 2. Logs pipeline

```mermaid
flowchart LR
  APP["App stdout/stderr"] --> CRI["/var/log/pods/<ns>_<pod>_<uid>/<container>/*.log"]
  CRI --> FM["local.file_match<br/>(expands globs)"]
  subgraph Alloy
    FM --> SF["loki.source.file.pods"]
    SF --> LP["loki.process.pods<br/>stage.cri"]
    LP --> LW["loki.write.default"]
  end
  LW -->|/loki/api/v1/push| LOKI["Loki :3100"]
  LOKI --> GRAF["Grafana"]
```

### How labels are derived

Alloy's `discovery.kubernetes` (role `pod`) + `discovery.relabel` attach labels to each log stream:

| Label | Source |
|---|---|
| `namespace` | `__meta_kubernetes_namespace` |
| `pod` | `__meta_kubernetes_pod_name` |
| `container` | `__meta_kubernetes_pod_container_name` |
| `service_name` | first non-empty of pod label `app`, `app.kubernetes.io/name`, then pod name |
| `service_namespace` | namespace |
| `__path__` | `/var/log/pods/*<pod_uid>/<container>/*.log` |

Important: `loki.source.file` does **not** expand globs. The pipeline uses `local.file_match` to expand `/var/log/pods/*<uid>/<container>/*.log` into real files; otherwise Alloy logs `stat ... no such file or directory` for every pod. See [troubleshooting.md](troubleshooting.md#4-alloy-stat-nosuchfile).

The `service_name` label is what populates Grafana's **Logs Drilldown → service** filter and the Tempo → Loki link.

---

## 3. Traces pipeline

```mermaid
flowchart LR
  APP["App (unmodified)"] -->|syscalls| BEYLA["Beyla eBPF<br/>instrument demo ns"]
  BEYLA -->|OTLP/HTTP :4318| ALLOY["Alloy otelcol.receiver.otlp"]
  ALLOY --> BATCH["otelcol.processor.batch.traces"]
  BATCH --> EXP["otelcol.exporter.otlp"]
  EXP -->|gRPC :4317| TOTLP["tempo-otlp Service"]
  TOTLP --> TEMPO["Tempo :3200 (query)"]
  TEMPO -->|span metrics / service graph| MIMIR["Mimir"]
  GRAF["Grafana"] -->|Tempo datasource| TEMPO
```

- Beyla is a **privileged, `hostPID` DaemonSet** that instruments the `demo` namespace (`discovery.instrument: k8s_namespace: demo`) and exports OTLP to Alloy (`http://alloy.observability:4318`).
- Alloy forwards traces to `tempo-otlp.observability:4317` (a dedicated Service over the Tempo pods, guaranteeing the OTLP ports are reachable regardless of chart defaults).
- Tempo's metrics generator (`service-graphs`, `span-metrics`, `local-blocks`) computes RED/service-graph metrics and remote-writes them to Mimir. `local-blocks` is required by the Grafana Traces Drilldown.

---

## 4. Grafana datasources & correlation

| Datasource | UID | URL | Purpose |
|---|---|---|---|
| Mimir | `mimir` (default) | `http://mimir.observability:9009/prometheus` | Metrics (long-term) |
| Prometheus | `prometheus` | `http://prometheus-server.observability` | Live metrics / SLOs |
| Loki | `loki` | `http://loki.observability:3100` | Logs |
| Tempo | `tempo` | `http://tempo.observability:3200` | Traces |

```mermaid
flowchart LR
  M["Mimir (metrics)"] -->|exemplar trace_id| T["Tempo (traces)"]
  T -->|tracesToLogsV2<br/>filterByTraceID| L["Loki (logs)"]
  L -->|derivedField trace_id| T
  T -->|tracesToMetrics / serviceMap| M
```

- **Metrics → Traces:** Mimir/Prometheus datasource is configured with `exemplarTraceIdDestinations` (label `trace_id`, datasource `tempo`).
- **Traces → Logs:** Tempo datasource uses `tracesToLogsV2` with `datasourceUid: loki`, `filterByTraceID: true`, ±5m window.
- **Traces → Metrics:** Tempo `tracesToMetrics` + `serviceMap` → Mimir.
- **Logs → Traces:** Loki `derivedFields` matches `trace_id=(\w+)` and links to Tempo.

For **Traces → Logs** to actually return rows, the log lines must contain `trace_id`. Stock Online Boutique does not log it, so the lab enables Beyla's experimental **log enricher** (OBI config) which injects `trace_id`/`span_id` into the application's stdout before Alloy tails it.

---

## 5. Dashboard

`modules/lgtm-backends/dashboard.tf` provisions `demo-red-dashboard` (label `grafana_dashboard=1`), auto-loaded by the Grafana sidecar:

- Request rate (all services)
- 5xx error ratio
- p95 latency by service
- Request rate by service
- Demo logs (Loki)

Panels query the **Mimir** datasource (`uid: mimir`).

---

## 6. Verification

```bash
KUBECONFIG=live/local-kind/01-cluster/kubeconfig

# Pods
kubectl --kubeconfig=$KUBECONFIG -n observability get pods
kubectl --kubeconfig=$KUBECONFIG -n demo get pods

# Logs are flowing (Loki)
kubectl --kubeconfig=$KUBECONFIG -n observability logs ds/alloy --tail=30

# Beyla instrumentation
kubectl --kubeconfig=$KUBECONFIG -n observability logs ds/beyla --tail=40

# Alloy live UI
open http://localhost:12345
```

In Grafana:

- **Explore → Mimir:** `sum by (service_name) (rate(http_server_request_duration_seconds_count[5m]))`
- **Explore → Loki:** `{service_name="frontend"}`
- **Explore → Tempo:** search by service `frontend`
- Open a trace → **Logs for this span** (requires the log enricher)
- **Dashboards → Online Boutique — RED, Traces & Logs**

---

## 7. Notes & limitations

- **Beyla on WSL2:** the 5.15 WSL kernel lacks `security_socket_accept` (Beyla 3.x marks it required), so some processes log `couldn't load tracer`. Traces/metrics can be partial. `grafana/beyla:2.8.5` probes `sock_alloc` (present on this kernel) as a fallback; a native Linux host/VM is the robust fix.
- **Trace → Logs** depends on the log enricher (experimental, format-sensitive). If it does not inject, logs won't have `trace_id`.
- **Ephemeral backends:** Mimir/Loki/Tempo/Prometheus use `emptyDir`; data resets on pod reschedule.
- **Prometheus** is server-only (no operator, no node-exporter/kube-state-metrics).
