# Rule: Mermaid Diagram Configuration Standard

All Mermaid diagrams in this repository MUST include the following default YAML configuration block at the top of every `mermaid` block:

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
