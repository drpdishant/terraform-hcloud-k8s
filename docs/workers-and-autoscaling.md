# Worker Groups & Autoscaling Guide

This guide describes how heterogeneous worker node pools are configured via [`modules/worker/`](../modules/worker/), provisioned in [`workers.tf`](../workers.tf), and autoscaled via [`autoscaler.tf`](../autoscaler.tf) and [`modules/karpenter-worker/`](../modules/karpenter-worker/).

---

## 1. Worker Group Configuration (`worker_groups`)

Each entry in `worker_groups` defines a pool of worker nodes with its own server type, storage volume, Kubernetes labels, taints, and scaling bounds:

```hcl
worker_groups = {
  general = {
    count               = 0
    min_count           = 0
    max_count           = 3
    node_type           = "cx23"
    fallback_node_types = ["cpx22", "cx33"]
    fallback_locations  = ["nbg1", "hel1"]
    volume_size         = 10
    encrypt_volume      = true # Optional: Talos UserVolumeConfig LUKS2 encryption for static worker_groups (count > 0)
    labels              = { role = "general", tier = "app" }
    taints              = []
  }
  compute = {
    count       = 0
    min_count   = 0
    max_count   = 2
    node_type   = "cpx31"
    volume_size = 0
    labels      = { role = "compute" }
    taints      = ["dedicated=compute:NoExecute"]
  }
}
```

- **Terraform-Managed Workers** ([`workers.tf`](../workers.tf)): Creates `count` `hcloud_server.k8s_worker` instances per group, optional `hcloud_volume.worker_vol` disks when `volume_size > 0`, and tags servers with `hcloud/node-group = <group>` and `managed-by = "terraform"`.
- **Distro Templates** ([`modules/worker/`](../modules/worker/)): Renders `cloud-init` (`k3s` / `rke2`) or `talos_machine_configuration` (`talos`) per group, applying `labels`, `taints`, optional `UserVolumeConfig` for attached `hcloud_volume.worker_vol` (`encrypt_volume = true` for LUKS2), and optional `EPHEMERAL`-only LUKS2 (`enable_talos_worker_ephemeral_encryption = true`).

### Snapshot-Compatible LUKS2 Encryption Options for Talos Workers
1. **Persistent PVCs (`enable_hcloud_csi_encryption = true`)**: Deploys `Secret/hcloud-csi-encryption` and a LUKS-encrypted `StorageClass` (`hcloud-volumes-encrypted`, configurable via `hcloud_csi_encrypted_storage_class_name` and `hcloud_csi_encrypted_storage_class_default`) alongside `hcloud-csi` for both standalone and Omni Talos clusters.
2. **Static Worker Volumes (`worker_groups.<name>.encrypt_volume = true` with `volume_size > 0`)**: Emits a Talos `UserVolumeConfig` (`name = volume_name`, default `"data"`, mounted at `/var/mnt/<name>`) targeting the unformatted attached `hcloud_volume.worker_vol` with `luks2` (`nodeID`, `kms`, `tpm`, or `static`).
3. **Ephemeral Runtime Partition (`enable_talos_worker_ephemeral_encryption = true`)**: Emits a `VolumeConfig` for `EPHEMERAL` (`/var`) only (leaving `STATE` untouched for compatibility with `hcloud-*.raw.xz` snapshots where `EPHEMERAL` is unformatted) via `talos_machine_configuration` (standalone), `user_data` (external Omni join), or `omni_config_patch` (declarative Omni, avoiding duplicate `slot: 0` patches), configurable via `talos_worker_ephemeral_encryption_key_provider` (`"nodeID"`, `"kms"`, `"tpm"`, or `"static"`).

> **Future Plan (HashiCorp Vault KMS)**: See [Talos & Omni — Future Plan: HashiCorp Vault KMS & Secret Integration](talos-and-omni.md#5-future-plan-hashicorp-vault-kms--secret-integration) for wiring Vault Transit (via a gRPC KMS proxy) and External Secrets Operator (`ClusterSecretStore/vault`) into `kms` and `hcloud-csi` encryption.

---

## 2. Autoscaling Architecture

```mermaid
---
config:
  layout: elk
  theme: dark
  elk:
    mergeEdges: true
    nodePlacementStrategy: LINEAR_SEGMENTS
  flowchart:
    nodeSpacing: 60
    rankSpacing: 60
    padding: 10
---
flowchart TD
    Pending["Pending Pods (Insufficient CPU/Mem)"] --> ControlPlane["Control Plane Nodes"]
    ControlPlane --> CA["cluster-autoscaler (Hetzner Provider)"]
    ControlPlane --> Karpenter["karpenter-provider-hetzner (HCloudNodeClass + NodePool)"]
    CA -->|"HCLOUD_CLUSTER_CONFIG_FILE"| HetznerAPI["Hetzner Cloud API"]
    Karpenter -->|"NodeClaim + userDataSecretRef"| HetznerAPI
    HetznerAPI -->|"New cx23/cpx31 Nodes (10.0.1.X)"| Cluster["Kubernetes Cluster"]
```

---

## 3. Autoscaler Modes

### Option A: Kubernetes Cluster Autoscaler (`worker_autoscaler_provider = "cluster-autoscaler"`)
- Deployed by [`autoscaler.tf`](../autoscaler.tf) (`registry.k8s.io/autoscaling/cluster-autoscaler:v1.36.2`) on control plane nodes with `hostNetwork: true` and `dnsPolicy: Default`.
- Uses `HCLOUD_CLUSTER_CONFIG_FILE` containing per-group `cloudInit`, `labels`, `taints`, `imagesForArch`, and `subnetIPRange`.
- Scales each group between `min_count` and `max_count`.

### Option B: Karpenter Hetzner Provider (`worker_autoscaler_provider = "karpenter"`)
- Deployed by [`modules/karpenter-worker/`](../modules/karpenter-worker/) via Helm (`oci://ghcr.io/stubbi/charts/karpenter-provider-hetzner`, default `v3.1.0`) for standalone/K3s/RKE2 clusters, or rendered via `data.helm_template.omni_karpenter` and deployed as ordered `omni_kubernetes_manifest` groups (`karpenter` weight `300`, `karpenter-pools` weight `350`, `omni-karpenter-gc` weight `400`) in [`omni_cluster.tf`](../omni_cluster.tf) when `omni_endpoint` + `omni_service_account_key` are configured.
- Creates a `karpenter-userdata-<group>` Secret, an `HCloudNodeClass` (`karpenter.hetzner.cloud/v1` with `enablePublicIPv4 = !var.enable_nat_gateway`, `enablePublicIPv6: false`, `placementGroupStrategy = var.karpenter_placement_group_strategy`, `locations` from `var.location` + `fallback_locations` / `karpenter_fallback_locations`, and `imageSelector` matching `os`, `version`, `arch`, and `schematic`), and a `NodePool` (`karpenter.sh/v1`) per worker group supporting `fallback_node_types`.
- Note: `karpenter_placement_group_strategy` defaults to `"none"` because `karpenter-provider-hetzner` `v3.1.0` rejects placement group creation with `invalid input in field 'labels'` when set to `"spread"`.
- Example test configs: [`tests/configs/talos-karpenter.tfvars`](../tests/configs/talos-karpenter.tfvars) and [`tests/configs/rke2-karpenter.tfvars`](../tests/configs/rke2-karpenter.tfvars).

---

## 4. Cleanup on Destroy

Both [`autoscaler.tf`](../autoscaler.tf) and [`modules/karpenter-worker/main.tf`](../modules/karpenter-worker/main.tf) run a `when = destroy` `local-exec` provisioner that deletes autoscaler-created Hetzner servers (`!managed-by`) attached to the cluster network before Terraform destroys `hcloud_network.k8s_net`.
