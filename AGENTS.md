# Agent Guidelines & Repository Directives

## Mermaid Diagram Configuration Standard

All Mermaid diagrams generated or edited in this repository MUST include the following default configuration header at the top of every `mermaid` code block:

```yaml
---
config:
  layout: elk
  theme: base
  look: classic
  elk:
    mergeEdges: true
    nodePlacementStrategy: LINEAR_SEGMENTS
  flowchart:
    nodeSpacing: 60
    rankSpacing: 60
    padding: 10
---
```

### Example Syntax:

````markdown
```mermaid
---
config:
  layout: elk
  theme: base
  look: classic
  elk:
    mergeEdges: true
    nodePlacementStrategy: LINEAR_SEGMENTS
  flowchart:
    nodeSpacing: 60
    rankSpacing: 60
    padding: 10
---
flowchart TD
    A[Node A] --> B[Node B]
```
````

---

## Infrastructure Standards

1. **Primary Provider**: Hetzner Cloud (`hcloud`)
2. **Supported Kubernetes Distributions**: K3s (`k3s`), RKE2 (`rke2`), Talos Linux (`talos`).
3. **Control Plane HA Rule**: RKE2 enforces `server_count >= 3` for etcd quorum.
4. **Sidero Omni Option**: Provisioned via `enable_omni = true` with a 20GB persistent Hetzner Cloud Volume.
5. **Rolling Updates**: `create_before_destroy = true` set on control plane instances for zero-downtime replacements.
