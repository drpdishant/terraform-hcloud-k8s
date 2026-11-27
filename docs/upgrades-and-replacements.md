# Upgrades & Server Replacements

This document details the lifecycle behavior, ordering rules, and etcd quorum preservation during server replacements and upgrades.

---

## Server Replacement Behavior Matrix

| Mode & Distro | Minimum `server_count` | `use_static_ip` | Replacement Behavior & Downtime Side-Effect |
| :--- | :---: | :---: | :--- |
| **K3s Single-Node Embedded** | 1 | `true` (`10.0.1.10`) | Destroy-before-create releases static IP `10.0.1.10`, then creates replacement server with `10.0.1.10`. etcd/SQLite peer URL matches 100%. State on `/var/lib/rancher` preserved. *(Brief temporary API downtime during swap)*. |
| **RKE2 Production HA (Embedded etcd)** | **3 (Enforced)** | `false` | etcd quorum (2/3) maintained across rolling replacements. Seamless zero-downtime rollouts with 1-node fault tolerance. |
| **Talos Linux HA (Embedded etcd)** | **3 (Recommended)** | `false` | Use in-place `talosctl upgrade` / `talosctl upgrade-k8s` for control planes and Robot bare-metal workers; Karpenter-managed cloud workers roll automatically via `HCloudNodeClass` drift. |
| **External Datastore Mode** | 1 (HA 3+) | `false` | Dynamic IPs assigned. etcd offloaded to external PostgreSQL. Enables zero-downtime rolling updates. |

---

## Sequential Zero-Downtime Rolling Updates (`create_before_destroy = true`)

For 3+ node HA control plane clusters (`server_count >= 3`), Terraform uses the `create_before_destroy = true` lifecycle rule inside [`main.tf`](../main.tf):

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

---

## Talos Linux, Karpenter, & Robot Worker Upgrades

Simply bump `talos_version` (e.g. `"v1.14.7"`) in `terraform.tfvars` and run `terraform apply`:

### 1. Control Planes, Static Workers, & Robot Bare-Metal Workers (In-Place via Terraform)
- `hcloud_server.k8s_server`, `hcloud_server.k8s_worker`, and `null_resource.flash_talos` ignore `image`, `user_data`, and `talos_version` changes after initial creation, so Terraform **never** destroys control planes (preserving etcd) or re-flashes Robot NVMe disks.
- Instead, `null_resource.talos_upgrade` ([`talos.tf`](../talos.tf)) and `null_resource.upgrade_talos` ([`modules/robot-worker/main.tf`](../modules/robot-worker/main.tf)) automatically run `talosctl upgrade --image factory.talos.dev/installer/<SCHEMATIC_ID>:<TALOS_VERSION> --preserve --wait` sequentially on each node whose running Talos tag differs from `var.talos_version`.
- To upgrade Kubernetes components after a Talos/Kubernetes version bump, run:
  ```bash
  talosctl --nodes <CP_1_IP> --endpoints <LB_IP> upgrade-k8s --to <NEW_K8S_VERSION>
  ```

### 2. Karpenter-Managed Cloud Workers (`worker_autoscaler_provider = "karpenter"`)
1. `imager_image.talos[0]` uploads the new `talos_version` snapshot labeled with `os`, `version`, `arch`, and `schematic`.
2. [`modules/karpenter-worker/`](../modules/karpenter-worker/) updates `HCloudNodeClass.spec.imageSelector` and `karpenter-userdata-<group>`, causing Karpenter to detect **NodeClassDrift** and replace worker `NodeClaim`s one by one with zero downtime.

### 3. CNI & Cloud Integrations (`cni.tf`)
- Bump `cilium_version` in `terraform.tfvars` and run `terraform apply` — [`cni.tf`](../cni.tf) runs `helm upgrade --install` idempotently for Cilium, `hcloud-cloud-controller-manager`, and `hcloud-csi`.
