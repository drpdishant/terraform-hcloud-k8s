# Talos Linux & Sidero Omni Management Guide

This document provides complete instructions for deploying and managing **Talos Linux** clusters and configuring **Sidero Omni** on Hetzner Cloud.

---

## 1. Talos Linux Overview (`k8s_distro = "talos"`)

Talos Linux is an immutable, ephemeral, and secure Linux distribution designed specifically for Kubernetes. It has no SSH, bash, or traditional Linux utilities; management is performed via the `talosctl` API (port `50000`) and `kubectl` (port `6443`).

### Enabling Talos in `terraform.tfvars`:
```hcl
k8s_distro   = "talos"
server_count = 3
```

### Accessing the Cluster:

1. **Configure `talosctl`**:
   ```bash
   eval $(terraform output -raw talosconfig_command)
   talosctl containers
   ```

2. **Obtain Kubeconfig**:
   ```bash
   eval $(terraform output -raw kubeconfig_command)
   export KUBECONFIG=~/.kube/config-talos-hetzner
   kubectl get nodes
   ```

---

## 2. Sidero Omni Management Server (`enable_omni = true`)

Sidero Omni is the centralized SaaS/Self-hosted management platform for Talos Linux clusters. Enabling `enable_omni = true` provisions a dedicated, persistent Omni management server instance on Hetzner Cloud.

### Enabling Omni in `terraform.tfvars`:
```hcl
k8s_distro       = "talos"
server_count     = 3
enable_omni      = true
omni_server_type = "cx23"
omni_volume_size = 20
```

### Architecture & Network Ports:
- **Server Instance**: `hcloud_server.omni_server` (`cx23`)
- **Storage**: 20GB persistent Hetzner Cloud Volume mounted at `/var/lib/omni`
- **Container Stack**: `siderolabs/omni:v0.32.0` container managed via Docker Compose
- **Web Console URL**: `https://<OMNI_SERVER_PUBLIC_IP>:443`
- **Machine Registration Ports**: `8090` (Registration) & `8091` (Event Tunnel)

### Sidero Omni Setup Steps:

1. Retrieve the Omni Management Console URL from Terraform outputs:
   ```bash
   terraform output omni_server
   ```
2. Open `https://<OMNI_SERVER_PUBLIC_IP>:443` in your browser.
3. Complete initial admin account registration to manage your Talos Linux clusters.
