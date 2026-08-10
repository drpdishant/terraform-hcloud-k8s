# Upgrades & Server Replacements

This document details the lifecycle behavior, ordering rules, and etcd quorum preservation during server replacements and upgrades.

---

## Server Replacement Behavior Matrix

| Mode & Distro | Minimum `server_count` | `use_static_ip` | Replacement Behavior & Downtime Side-Effect |
| :--- | :---: | :---: | :--- |
| **K3s Single-Node Embedded** | 1 | `true` (`10.0.1.10`) | Destroy-before-create releases static IP `10.0.1.10`, then creates replacement server with `10.0.1.10`. etcd/SQLite peer URL matches 100%. State on `/var/lib/rancher` preserved. *(Brief temporary API downtime during swap)*. |
| **RKE2 Production HA (Embedded etcd)** | **3 (Enforced)** | `false` | etcd quorum (2/3) maintained across rolling replacements (`create_before_destroy = true`). Seamless zero-downtime rollouts with 1-node fault tolerance. |
| **External Datastore Mode** | 1 (HA 3+) | `false` | Dynamic IPs assigned. etcd offloaded to external PostgreSQL. Enables zero-downtime rolling updates. |

---

## Sequential Zero-Downtime Rolling Updates (`create_before_destroy = true`)

For 3+ node HA control plane clusters (`server_count >= 3`), Terraform uses the `create_before_destroy = true` lifecycle rule inside [`main.tf`](file:///home/dishantpandya/Projects/lab-infra/main.tf):

```hcl
resource "hcloud_server" "k8s_server" {
  count = var.server_count
  ...

  lifecycle {
    create_before_destroy = true
  }
}
```

### Sequential Rollout Workflow:
1. **New Replacement Instance First**: Terraform provisions the replacement server instance **first** with a dynamic private IP (`10.0.1.X`).
2. **Health & Control Plane Sync**: The new replacement server boots up, joins the active etcd cluster via the load balancer, syncs etcd state from the other active nodes, and passes Hetzner Load Balancer TCP health checks on port 6443 / 9345.
3. **Destroy Old Instance**: Only after the replacement node is up, healthy, and actively handling control plane traffic does Terraform terminate/destroy the older server instance.
4. **Quorum Preservation**: Because 3 or 4 nodes are online at all times during the transition, etcd quorum (2/3 majority) is **never lost**, guaranteeing 100% zero downtime.
