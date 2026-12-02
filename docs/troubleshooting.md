# Troubleshooting & Known Issues

Every issue encountered while building the lab, with root cause and fix.

---

## 1. Vault connection reset during ESO install

**Symptom**

```text
Error: failed to lookup token, err=Get "http://127.0.0.1:8200/v1/auth/token/lookup-self":
read tcp ...: read: connection reset by peer
```

**Cause.** Terraform reaches Vault through the kind NodePort (`127.0.0.1:8200`). Concurrently, the ESO Helm install creates Services, causing kube-proxy to resync iptables and flush conntrack entries for NodePort flows. This resets the Vault provider's keep-alive connection mid-request.

**Fix (in code).** All Vault identity resources `depends_on` the ESO release (`helm_release.external_secrets`), so no Vault NodePort traffic is in flight while ESO churns Services.

```bash
# Recovery after a partial failure: re-apply the layer (state is preserved)
cd live/local-kind/02-security && terragrunt apply -auto-approve
```

---

## 2. Mimir crash: `failed to create activity file`

**Symptom**

```text
err="failed to create activity file: open ./metrics-activity.log: permission denied
error initialising module: activity-tracker"
```

**Cause.** Mimir's `activity-tracker` writes `./metrics-activity.log` relative to the container working dir, which is not writable (non-root user, read-only image root).

**Fix.** In `mimir.tf`:

```yaml
usage_stats:
  enabled: false
activity_tracker:
  filepath: /data/metrics-activity.log
```

plus a pod annotation `checksum/mimir-config` so config changes roll the Deployment automatically.

---

## 3. Helm chart cannot touch `PodSecurityPolicy` (Loki migration)

**Symptom**

```text
resource mapping not found for name: "loki" ... no matches for kind
"PodSecurityPolicy" in version "policy/v1beta1"
```

**Cause.** The old `loki-stack` subchart defaulted `rbac.pspEnabled: true`; PSP (`policy/v1beta1`) was removed in Kubernetes ≥ 1.25. An in-place chart swap triggers Helm to reconcile the removed resource.

**Fix.** Don't upgrade in place — swap cleanly:

```bash
cd live/local-kind/03-lgtm-backends
terragrunt state rm helm_release.loki
kubectl --kubeconfig=../01-cluster/kubeconfig -n observability \
  delete statefulset,service,configmap,serviceaccount,role,rolebinding -l release=loki --ignore-not-found
kubectl --kubeconfig=../01-cluster/kubeconfig -n observability \
  delete secret -l owner=helm,name=loki --ignore-not-found
terragrunt apply -auto-approve
```

The new chart also sets `rbac.pspEnabled: false` / `sccEnabled: false`.

---

## 4. Loki SingleBinary validation error

**Symptom**

```text
You have more than zero replicas configured for both the single binary and
simple scalable targets. ...
```

**Cause.** Chart 7.x still defaults `write`/`read`/`backend` to 3 replicas even in `deploymentMode: SingleBinary`.

**Fix.** In `loki.tf`:

```hcl
write   = { replicas = 0 }
read    = { replicas = 0 }
backend = { replicas = 0 }
```

---

## 5. Loki crashes on `directory` / read-only filesystem

**Symptoms**

- `field directory not found` (invalid storage key)
- writes failing because `/var/loki` is not writable

**Cause.** The chart's filesystem storage uses `chunks_directory`/`rules_directory` (not `directory`), and the single binary only mounts `/var/loki` when persistence is enabled while the container root fs is read-only.

**Fix.** In `loki.tf`:

```hcl
loki = {
  storage = { type = "filesystem" }   # use chart defaults for chunks/rules dirs
}
singleBinary = {
  persistence = { enabled = false }
  extraVolumes     = [{ name = "loki-data", emptyDir = {} }]
  extraVolumeMounts = [{ name = "loki-data", mountPath = "/var/loki" }]
}
```

`volume_enabled = true` then powers Grafana → Drilldown → Logs **volume**.

---

## 6. Tempo: `localblocks processor not found`

**Symptom**

```text
error querying generators ... rpc error: code = Unknown desc = localblocks processor not found
```

**Cause.** The Grafana Traces Drilldown queries the Tempo metrics generator's `local-blocks` processor, which wasn't enabled.

**Fix.** In `tempo.tf`:

```hcl
metricsGenerator = {
  enabled = true
  processor = {
    service_graphs = {}
    span_metrics   = {}
    local_blocks   = { flush_to_storage = true, filter_server_spans = false }
  }
}
overrides = {
  defaults = {
    metrics_generator = {
      processors = ["service-graphs", "span-metrics", "local-blocks"]
    }
  }
}
```

---

## 7. Tempo restarts / `keepalive ping failed`

**Symptom**

```text
frontend_processor.go:84 ... keepalive ping failed to receive ACK within timeout
address=127.0.0.1:9095
```

**Cause.** The query-frontend's gRPC keepalive to the querier fails when the querier is starved/blocked (the metrics generator is CPU/memory heavy). If the container is actually restarting, it is usually an **OOMKill** or a **liveness probe** failure under load.

**Diagnose**

```bash
kubectl --kubeconfig=live/local-kind/01-cluster/kubeconfig -n observability get pod tempo-0
kubectl --kubeconfig=live/local-kind/01-cluster/kubeconfig -n observability describe pod tempo-0 \
  | sed -n '/Last State/,/Restart Count/p'
kubectl --kubeconfig=live/local-kind/01-cluster/kubeconfig describe node \
  | grep -A4 -E 'MemoryPressure|Allocated resources'
```

**Fix.** `tempo.tf` now requests `256Mi`/`200m` and limits `1Gi`/`1000m`. If the node reports `MemoryPressure`, reduce demo load:

```bash
kubectl --kubeconfig=live/local-kind/01-cluster/kubeconfig -n demo scale deploy/loadgenerator --replicas=0
```

---

## 8. Alloy: `stat ... no such file or directory` for every pod

**Symptom**

```text
failed to create source, skipping ... stat /var/log/pods/*<uid>/<container>/*.log:
no such file or directory
```

**Cause.** `loki.source.file` does **not** expand globs. The `__path__` was passed literally.

**Fix.** Add `local.file_match` between relabel and `loki.source.file`:

```alloy
local.file_match "pods" { path_targets = discovery.relabel.pods.output }
loki.source.file "pods" { targets = local.file_match.pods.targets ... }
```

---

## 9. Grafana service filter empty / no `service_name`

**Symptom.** Logs Drilldown shows no services in the filter.

**Cause.** Alloy only attached `namespace`/`pod`/`container`; Grafana's service picker reads `service_name`.

**Fix.** Added relabel rules deriving `service_name` (from pod label `app`, then `app.kubernetes.io/name`, then pod name) and `service_namespace`. Only logs ingested after the Alloy rollout carry the labels.

---

## 10. No `trace_id` in logs / "Logs for this span" empty

**Symptom.** Grafana Tempo "Logs for this span" opens Loki filtered by `trace_id` but returns nothing; "Filter by fields" has no `trace_id`.

**Cause.** The applications don't write trace context into their logs, and Beyla's eBPF spans are not automatically injected into app stdout. Grafana's "Filter by fields" parses **log content**, not the trace store.

**Fix.** Enable Beyla/OBI's experimental **log enricher** (`modules/telemetry-agents/beyla.tf` → `obi-config.yml`) which injects `trace_id`/`span_id` into each log line before Alloy tails it. Caveats: experimental, format-sensitive (JSON vs plain text), and only new logs are enriched.

Alternative: app-level OTel logging (rebuild images) or accept service+time correlation.

---

## 11. Beyla: `security_socket_accept` not found (WSL2)

**Symptom**

```text
couldn't load tracer ... instrumenting function "security_socket_accept":
... token __x64_security_socket_accept: not found
```

**Cause.** Beyla 3.x marks `security_socket_accept` as a required kprobe, but the WSL2 5.15 kernel doesn't expose it. On this kernel:

```bash
uname -r                              # 5.15.x-microsoft-standard-WSL2
sudo grep -wE 'security_socket_accept|sock_alloc' /proc/kallsyms
# only sock_alloc is present
ls -l /sys/kernel/btf/vmlinux         # BTF present
```

**Workarounds.**

1. Pin a Beyla v2 release that probes `sock_alloc` (e.g. `grafana/beyla:2.8.5`) — the v2 line predates the OBI `security_socket_accept` change.
2. Run the cluster on a native Linux host/VM with a mainline kernel (recommended for full eBPF).
3. Accept partial instrumentation.

---

## 12. Alloy config error: `resource_to_telemetry_conversion` must be an attribute

**Symptom**

```text
"resource_to_telemetry_conversion" must be an attribute, but is used as a block
```

**Fix.** In Alloy it is a **bool attribute**:

```alloy
otelcol.exporter.prometheus "default" {
  forward_to                         = [prometheus.remote_write.prom.receiver]
  resource_to_telemetry_conversion = true
}
```

---

## 13. Headlamp not reachable on `localhost:8081`

**Cause.** Headlamp is a NodePort (`30081`), but the kind cluster was created without a `8081` host mapping. kind port mappings are immutable (changing them recreates the cluster).

**Fix.** Use the port-forward target:

```bash
make headlamp          # kubectl -n kube-system port-forward svc/headlamp 8081:80
make headlamp-token    # cluster-admin token for login
```

To get a permanent `localhost:8081` later, add the mapping in `modules/kind-cluster/main.tf` and recreate the cluster (`make down && make up`).

---

## 14. k9s / other tools don't see the cluster

**Cause.** The kind kubeconfig is written to a custom path (`live/local-kind/01-cluster/kubeconfig`), not `~/.kube/config`.

**Fix.**

```bash
KUBECONFIG=~/k8s-otel-observability-lab/live/local-kind/01-cluster/kubeconfig k9s
# or merge:
kind export kubeconfig --name k8s-otel-observability-lab
```

---

## 15. Demo images / registry

The Online Boutique images are pulled from:

```text
us-central1-docker.pkg.dev/online-boutique-ci/microservices-demo/<service>:v0.10.7
```

These are public (verified `HTTP 200` against the registry manifest endpoint). If you switch registries, update `modules/demo-workloads/manifests/*.yaml`.

---

## 16. Useful debug commands

```bash
export KUBECONFIG=live/local-kind/01-cluster/kubeconfig

# Everything
kubectl get pods -A
kubectl get events -A --sort-by=.lastTimestamp | tail -40

# A crash-looping pod
kubectl -n <ns> describe pod <pod>
kubectl -n <ns> logs <pod> --previous

# Restart counts
kubectl -n observability get pods -o custom-columns='NAME:.metadata.name,RESTARTS:.status.containerStatuses[*].restartCount'

# Helm releases
kubectl -n observability get secret -l owner=helm
```

| Handler |
|---|
| Prometheus | `http://prometheus-server.observability` (via Grafana datasource or port-forward) |
| Mimir | `http://mimir.observability:9009/prometheus` |
| Loki | `http://loki.observability:3100` |
| Tempo | `http://tempo.observability:3200` |
| Alloy | `http://localhost:12345` |
