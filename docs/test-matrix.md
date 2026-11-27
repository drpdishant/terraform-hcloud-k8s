# Test Matrix — Distros & Features

This document tracks which Kubernetes distributions and repository features have been **live-tested on Hetzner Cloud** versus **statically validated only** (`terraform validate` / `terraform plan` / `talosctl validate`).

---

## 1. Distribution Matrix

| Distribution | Control Plane Topology | CNI | Autoscaler | NAT Gateway | Live Tested? | Notes |
| :--- | :--- | :--- | :--- | :--- | :---: | :--- |
| **Talos Linux (`v1.14.5` / `v1.14.7`)** | 3-node HA (`cx23`, embedded etcd) | Cilium (`1.20.5`, `kubeProxyReplacement=true`) | Karpenter (`v3.1.0`, `count = 0`) | `control_plane` & `dedicated` | ✅ **Yes** | Verified LB bootstrap, `hcloud-ccm` + `hcloud-csi`, private-only workers (`public_ipv4: null`), in-place `v1.14.5 → v1.14.7` upgrade, and clean `destroy`. |
| **RKE2** | 3-node HA (`cx23`, embedded etcd) | `rke2-cilium` | Karpenter (`v3.1.0`, `count = 0`) | `dedicated` | ✅ **Yes** | Verified 5/5 checks in [`tests/scripts/validate-rke2.sh`](../tests/scripts/validate-rke2.sh) with [`tests/configs/rke2-karpenter.tfvars`](../tests/configs/rke2-karpenter.tfvars) and clean `destroy`. |
| **RKE2** | 3-node HA | `rke2-cilium` | `cluster-autoscaler` / `control_plane` NAT | `control_plane` | ⏳ **Not Live-Tested** | Validated via Terraform config only. |
| **K3s** | Single-node (`embedded` / `external` DB) or HA | Cilium (`1.20.5`) / Flannel | `cluster-autoscaler` / `karpenter` | `dedicated` / `control_plane` | ⏳ **Not Live-Tested** | Validated via `terraform validate` only in this cycle. |
| **Talos + Sidero Omni** | `enable_omni = true` (Dex OIDC / Auth0) | Flannel / Cilium | Omni-managed | N/A | ⏳ **Not Live-Tested** | Not live-tested in this cycle. |

---

## 2. Feature & Integration Matrix

| Feature / Module | Status | Verification Scope & Notes |
| :--- | :---: | :--- |
| **Talos Snapshot Builder (`hcloud-talos/imager`)** | ✅ **Tested** | Built & uploaded `v1.14.5` and `v1.14.7` `amd64` snapshots with `os`, `version`, `arch`, and `schematic` labels. |
| **Talos LB Bootstrap (`talos.tf`)** | ✅ **Tested** | `talos_machine_bootstrap`, `talos_cluster_kubeconfig`, and `data.talos_client_configuration` verified via Hetzner LB (`:50000` / `:6443`). |
| **Talos In-Place Upgrade (`null_resource.talos_upgrade`)** | ✅ **Tested** | Verified `v1.14.5 → v1.14.7` sequentially across 3 control planes (`5m34s`) with zero server replacement and preserved `HostnameConfig` (`auto: off`). |
| **Cilium (`1.20.5`) + `kubeProxyReplacement`** | ✅ **Tested** | Verified `operator.replicas = 2`, KubePrism (`127.0.0.1:7445`), and `KubeProxyConfig` stripped on Talos. |
| **Hetzner CCM & CSI (`enable_hcloud_ccm = true`)** | ✅ **Tested** | Verified `hcloud-cloud-controller-manager` node initialization/topology labels and `hcloud-csi` (`hcloud-volumes` default `StorageClass`). |
| **Karpenter (`v3.1.0`, `100%` managed workers)** | ✅ **Tested** | Verified `HCloudNodeClass` (`enablePublicIPv4 = false`), `NodePool/general` provisioning, `NodeClassDrift` on `v1.14.5 → v1.14.7`, and consolidation. |
| **NAT Gateway (`nat_gateway_mode = "dedicated"`)** | ✅ **Tested** | Verified on both RKE2 and Talos with private-only workers (`iptables` `MASQUERADE` counters confirmed). |
| **NAT Gateway (`nat_gateway_mode = "control_plane"`)** | ✅ **Tested** | Verified on Talos (`net.ipv4.ip_forward = 1` + `control-plane-nat-gateway` DaemonSet; `MASQUERADE` counters confirmed). |
| **Hetzner Robot Workers (`modules/robot-worker/`)** | ⏳ **Plan Only** | `kirchdev/hetznerrobot` (`v0.1.1`) initialized, formatted, validated, and `terraform plan` verified; not run against physical Robot hardware. |
| **Static Terraform Workers (`worker_groups.*.count > 0`)** | ⏳ **Plan / Config Only** | Validated via `terraform plan` and `talosctl validate`; live tests used `count = 0` (Karpenter-managed). |
| **Karpenter Tainted `compute` Pool & `fallback_node_types`** | ⏳ **Reconciled Only** | `NodePool/compute` and `fallback_node_types` reconciled `Ready: True`; live pod scheduling onto `compute` / fallback failover not triggered. |
| **Kubernetes Cluster Autoscaler (`cluster-autoscaler`)** | ⏳ **Not Live-Tested** | Not live-tested in this cycle (Karpenter was used). |
| **External PostgreSQL Datastore (`datastore_mode = "external"`)** | ⏳ **Not Live-Tested** | Not live-tested in this cycle. |
| **ARM64 (`cax*`) / Multi-Arch Pools** | ⏳ **Not Live-Tested** | Live tests used `cx23` (`amd64`). |
| **Talos LUKS2 Disk Encryption (`enable_talos_disk_encryption`)** | ⚠️ **Incompatible w/ Snapshots** | Confirmed incompatible with pre-formatted `hcloud-*.raw.xz` snapshots (`STATE` already formatted); defaulted to `false` (for ISO/PXE installs only). |
| **Karpenter `placementGroupStrategy = "spread"`** | ⚠️ **Upstream Bug (`v3.1.0`)** | Confirmed `karpenter-provider-hetzner` `v3.1.0` returns `invalid input in field 'labels'` on placement group creation; defaulted to `"none"`. |
