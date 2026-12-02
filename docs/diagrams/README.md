# Rendered diagrams

Mermaid sources (`*.mmd`) and rendered exports (`*.svg`, `*.png`) of every diagram in the docs.

| Source | Diagram |
|---|---|
| `README-01` | Architecture at a glance |
| `architecture-01` | Cluster topology & host-port mappings |
| `architecture-02` | Layer dependency graph (01 → 05) |
| `security-01` | Zero-trust components (SA / ESO / Vault) |
| `security-02` | Per-service secret isolation (service A vs B) |
| `security-03` | End-to-end secrets flow (sequence diagram) |
| `observability-01` | Overall telemetry flow |
| `observability-02` | Metrics pipeline (Beyla → Alloy → Prometheus → Mimir) |
| `observability-03` | Logs pipeline (stdout → Alloy → Loki) |
| `observability-04` | Traces pipeline (Beyla → Alloy → Tempo) |
| `observability-05` | Grafana correlation (Metrics ⇄ Traces ⇄ Logs) |
| `operations-01` | Layer apply order |

Regenerate after editing a doc's Mermaid block:

```bash
# extract the ```mermaid blocks into docs/diagrams/*.mmd
python3 - <<'PY'
import re, glob, os
for f in sorted(glob.glob('docs/*.md')):
    base = os.path.splitext(os.path.basename(f))[0]
    for i, b in enumerate(re.findall(r'```mermaid\n(.*?)```', open(f).read(), re.S), 1):
        open(f'docs/diagrams/{base}-{i:02d}.mmd', 'w').write(b.strip() + '\n')
PY

# render via mermaid.ink (needs network + a User-Agent)
for f in docs/diagrams/*.mmd; do
  base=$(basename "$f" .mmd)
  b64=$(python3 -c "import base64;print(base64.urlsafe_b64encode(open('$f','rb').read()).decode().rstrip('='),end='')")
  curl -s -A "Mozilla/5.0" -o "docs/diagrams/$base.svg" "https://mermaid.ink/svg/$b64"
  curl -s -A "Mozilla/5.0" -o "docs/diagrams/$base.png" "https://mermaid.ink/img/$b64"
done
```
