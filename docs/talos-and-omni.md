# Talos Linux & Sidero Omni Management Guide

This document provides complete instructions for deploying and managing **Talos Linux** clusters and configuring **Sidero Omni** on Hetzner Cloud.

---

## 1. Talos Linux Overview (`k8s_distro = "talos"`)

Talos Linux is an immutable, ephemeral, and secure Linux distribution designed specifically for Kubernetes. It has no SSH, bash, or traditional Linux utilities; management is performed via the `talosctl` API (port `50000`) and `kubectl` (port `6443`).

When `enable_omni = false` (standalone mode), this module automatically:
1. Builds and uploads a Hetzner Cloud Talos snapshot from Talos Image Factory using **`hcloud-talos/imager`** (`talos_schematic_id` + `talos_version`, default `v1.14.5`) unless `talos_image` is explicitly provided.
2. Generates PKI secrets and full `v1alpha1` + `KubeNodeConfig` machine configurations via **`siderolabs/talos`** (`talos_machine_secrets`, `data.talos_machine_configuration`), pinning `nodeIP.validSubnets` to `var.subnetwork_cidr` (`10.0.1.0/24`) so Flannel routes over `eth1`.
3. Bootstraps the cluster via [`talos.tf`](../talos.tf) (`talos_machine_bootstrap`, `talos_cluster_kubeconfig`, `data.talos_client_configuration`) and exports sensitive `talosconfig` and `kubeconfig` outputs.

### Enabling Talos in `terraform.tfvars`:
```hcl
k8s_distro   = "talos"
server_count = 3
talos_version = "v1.14.5"
```

### Accessing the Cluster:

1. **Export `talosconfig` and `kubeconfig`**:
   ```bash
   terraform output -raw talosconfig > ~/.talos/config-hetzner && chmod 600 ~/.talos/config-hetzner
   terraform output -raw kubeconfig > ~/.kube/config-talos-hetzner && chmod 600 ~/.kube/config-talos-hetzner
   export TALOSCONFIG=~/.talos/config-hetzner
   export KUBECONFIG=~/.kube/config-talos-hetzner
   ```

2. **Verify Cluster & Nodes**:
   ```bash
   talosctl --nodes <CP_PUBLIC_IP> --endpoints <CP_PUBLIC_IP> version
   kubectl get nodes -o wide --show-labels
   ```

---

## 2. Self-Hosted Sidero Omni Management Server (`enable_omni = true`)

Sidero Omni is the centralized management platform for Talos Linux clusters. Setting `enable_omni = true` provisions a dedicated, persistent Omni management server instance with built-in **Dex OIDC** authentication on Hetzner Cloud based on the official [Sidero Labs On-Prem Guide](https://docs.siderolabs.com/omni/self-hosted/run-omni-on-prem).

### Enabling Omni in `terraform.tfvars`:
```hcl
k8s_distro          = "talos"
server_count        = 3
enable_omni         = true
omni_server_type    = "cx23"
omni_volume_size    = 20
omni_auth_provider  = "dex"                 # Built-in self-hosted Dex OIDC (or "auth0")
omni_admin_email    = "admin@omni.internal" # Initial admin login email
```

### Architecture & Network Ports:
- **Server Instance**: `hcloud_server.omni_server` (`cx23`)
- **Storage**: 20GB persistent Hetzner Cloud Volume mounted at `/var/lib/omni`
- **Container Stack**: `ghcr.io/siderolabs/omni:v0.32.0` + `ghcr.io/dexidp/dex:v2.41.1` managed via Docker Compose
- **Web Console URL**: `https://<OMNI_SERVER_PUBLIC_IP>:443`
- **Network Ports**:
  - `443` TCP (Omni UI and API)
  - `8090` TCP (SideroLink Machine API)
  - `8091` TCP (Event Sink)
  - `8100` TCP (Kubernetes Proxy)
  - `5556` TCP (Dex OIDC Identity Provider)
  - `50180` UDP (WireGuard SideroLink Tunnel)

### Sidero Omni Setup & Access:

1. Retrieve the Omni Management Console URL and initial Admin Credentials from Terraform outputs:
   ```bash
   terraform output omni_server
   ```
2. Open `https://<OMNI_SERVER_PUBLIC_IP>:443` in your browser.
3. Sign in using your configured `omni_admin_email` and auto-generated `admin_credentials.password`.
