# Talos Linux & Sidero Omni Management Guide

This document provides complete instructions for deploying and managing **Talos Linux** clusters and configuring **Sidero Omni** on Hetzner Cloud.

---

## 1. Talos Linux Overview (`k8s_distro = "talos"`)

Talos Linux is an immutable, ephemeral, and secure Linux distribution designed specifically for Kubernetes. It has no SSH, bash, or traditional Linux utilities; management is performed via the `talosctl` API (port `50000`) and `kubectl` (port `6443`).

When `enable_omni = false` (standalone mode), this module automatically:
1. Builds and uploads a Hetzner Cloud Talos snapshot from Talos Image Factory using **`hcloud-talos/imager`** (`talos_schematic_id` + `talos_version`, default `v1.14.5`) with `os`, `version`, `arch`, and `schematic` labels unless `talos_image` is explicitly provided.
2. Generates PKI secrets and full `v1alpha1` + `KubeNodeConfig` machine configurations via **`siderolabs/talos`** (`talos_machine_secrets`, `data.talos_machine_configuration`), pinning `nodeIP.validSubnets` to `var.subnetwork_cidr` (`10.0.1.0/24`) and stripping `KubeFlannelCNIConfig` and `KubeProxyConfig`.
3. Bootstraps the cluster via [`talos.tf`](../talos.tf) (`talos_machine_bootstrap`, `talos_cluster_kubeconfig`, `data.talos_client_configuration`) through the Hetzner Load Balancer (`:50000`) and exports sensitive `talosconfig` and `kubeconfig` outputs.
4. Installs **Cilium** (`cilium_version`, default `1.20.5`) with `kubeProxyReplacement = true`, KubePrism (`127.0.0.1:7445`), and `operator.replicas = 2` (when `server_count >= 2`) via [`cni.tf`](../cni.tf).
5. When `enable_hcloud_ccm = true` (default), deploys **`hcloud-cloud-controller-manager`** (with `networking.enabled = true` and `HCLOUD_NETWORK_ROUTES_ENABLED = "false"` so Cilium VXLAN handles pod routing while Hetzner CCM manages node topology labels and LoadBalancers) and **`hcloud-csi`** (providing the default `hcloud-volumes` `StorageClass`).

> **Note on Disk Encryption (`enable_talos_disk_encryption`)**: Pre-formatted `hcloud-*.raw.xz` snapshots cannot encrypt the `STATE` partition in-place, so `enable_talos_disk_encryption` defaults to `false`. Set it to `true` only for fresh ISO/PXE-based installations.

### Private-Only Workers & NAT Gateway (`enable_nat_gateway = true`)

To run worker nodes without public IPv4/IPv6 addresses (`enablePublicIPv4 = false`), set `enable_nat_gateway = true` and choose a `nat_gateway_mode`:

- **`nat_gateway_mode = "dedicated"`** (default): Provisions a dedicated `nat-gw` Ubuntu VM (`10.0.1.254`) with `iptables` `MASQUERADE` and sets `hcloud_network_route.nat_egress` (`0.0.0.0/0 -> 10.0.1.254`).
- **`nat_gateway_mode = "control_plane"`**: Reuses the existing control plane nodes (no extra NAT VM), sets `net.ipv4.ip_forward = 1` on Talos control planes, deploys `DaemonSet/control-plane-nat-gateway` in `kube-system`, and routes `0.0.0.0/0` to `k8s_server[0]`'s private IP.

In both modes, [`modules/worker/main.tf`](../modules/worker/main.tf) injects explicit `eth0` routes (`0.0.0.0/0 -> 10.0.0.1` and `10.0.0.1/32` link route) because Hetzner's private-network DHCP server does not advertise a default gateway.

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

### Omni-Only Mode (`omni_only = true`)
To deploy **only** the Sidero Omni management plane (Load Balancer, persistent 20GB volume, persistent Primary IP, Omni/Dex containers, network, and firewall) without provisioning any Kubernetes cluster nodes—so clusters can be managed from a separate Terraform stack or manually in the Omni UI—use [`tests/configs/omni-only.tfvars`](../tests/configs/omni-only.tfvars):

```hcl
cluster_name       = "omni-mgmt"
location           = "fsn1"
omni_only          = true
omni_server_type   = "cx23"
omni_volume_size   = 20
omni_auth_provider = "dex"
omni_admin_email   = "admin@omni.internal"
# omni_domain      = "omni.example.com"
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
- **Load Balancer Frontend**: Dedicated `hcloud_load_balancer.omni_lb` (`lb11`) serving all TCP/HTTPS/gRPC ports (`443`, `8090`, `8091`, `8100`, `5556`) over private IP (`use_private_ip = true`), plus optional `omni_domain` custom DNS name.
- **Persistent Primary IP**: `hcloud_primary_ip.omni_ipv4` (`auto_delete = false`) keeps the WireGuard UDP (`50180/udp`) IP identical across `omni_server` rotations.
- **Server Instance**: `hcloud_server.omni_server` (`cx23`)
- **Storage & DB Persistence**: 20GB persistent Hetzner Cloud Volume (`hcloud_volume.omni_data_vol`) mounted at `/var/lib/omni` storing Omni SQLite DB (`/var/lib/omni/omni.db`), Dex SQLite DB (`/var/lib/omni/data/dex.db`), and GPG encryption key (`/var/lib/omni/config/omni.asc`) — preserved across `omni_server` rotations.
- **Container Stack**: `ghcr.io/siderolabs/omni:v1.13.3` + `ghcr.io/dexidp/dex:v2.41.1` managed via Docker Compose
- **Web Console URL**: `https://<OMNI_LB_IP_OR_DOMAIN>` (remains unchanged on instance rotation)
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
