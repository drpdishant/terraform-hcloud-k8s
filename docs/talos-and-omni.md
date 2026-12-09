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

> **Note on Disk Encryption (`enable_talos_disk_encryption` vs. Worker Options)**: Pre-formatted `hcloud-*.raw.xz` snapshots cannot encrypt the `STATE` partition in-place, so `enable_talos_disk_encryption` defaults to `false` (for fresh ISO/PXE-based installations). For workers booted from snapshots, use `enable_hcloud_csi_encryption = true` (LUKS `StorageClass` for PVCs), `worker_groups.<name>.encrypt_volume = true` (LUKS2 `UserVolumeConfig` on attached `hcloud_volume.worker_vol`), and/or `enable_talos_worker_ephemeral_encryption = true` (`EPHEMERAL`-only `VolumeConfig` when `EPHEMERAL` is unformatted in the snapshot).

### Private-Only Workers & NAT Gateway (`enable_nat_gateway = true`)

To run worker nodes without public IPv4/IPv6 addresses (`enablePublicIPv4 = false`), set `enable_nat_gateway = true` and choose a `nat_gateway_mode`:

- **`nat_gateway_mode = "dedicated"`** (default): Provisions a dedicated `nat-gw` Ubuntu VM (`10.0.1.254`) with `iptables` `MASQUERADE` and sets `hcloud_network_route.nat_egress` (`0.0.0.0/0 -> 10.0.1.254`).
- **`nat_gateway_mode = "control_plane"`**: Reuses the existing control plane nodes (no extra NAT VM), sets `net.ipv4.ip_forward = 1` on Talos control planes, deploys `DaemonSet/control-plane-nat-gateway` in `kube-system`, and routes `0.0.0.0/0` to `k8s_server[0]`'s private IP. `DaemonSet/control-plane-nat-gateway` enforces two networking rules on each control plane node ([`nat_gateway.tf`](../nat_gateway.tf)):
  - **Outbound SNAT**: `iptables -t nat -A POSTROUTING -s 10.0.0.0/16 -o <PUB_IF> -j MASQUERADE`
  - **KubeSpan Return-Traffic Bypass**: `ip rule add pref 32400 iif <PUB_IF> to 10.0.0.0/16 lookup main` (runs before KubeSpan's `pref 32500` `fwmark 0x40/0x60 -> table 180` rule so NAT return packets arriving on `eth0` route back out `eth1` instead of being blackholed into an un-established `kubespan` tunnel)

In both modes, [`modules/worker/main.tf`](../modules/worker/main.tf) injects explicit `eth0` routes (`0.0.0.0/0 -> 10.0.0.1` and `10.0.0.1/32` link route) because Hetzner's private-network DHCP server does not advertise a default gateway.

### Talos KubeSpan Mesh (`enable_kubespan = true`)

Set `enable_kubespan = true` to enable Talos KubeSpan WireGuard mesh (`51820/udp`, automatically opened in `hcloud_firewall.k8s_fw`) across both standalone Talos (`modules/talos`, `modules/worker`, `modules/robot-worker`) and Omni-managed clusters (`omni_config_patch.kubespan` in [`omni_cluster.tf`](../omni_cluster.tf)):

- `kubespan_mtu` (default `1420`): Adjust to `1370` or `1320` if combining KubeSpan with Hetzner vSwitch (`1400` MTU) and CNI VXLAN encapsulation.
- `kubespan_advertise_kubernetes_networks` (default `false`): Enable when pod/service CIDRs need to traverse KubeSpan directly (e.g., cross-region or non-vSwitch bare-metal nodes).
- `robot_use_vswitch` (default `true`): Keep `true` for same-region Robot ↔ NAT-only Cloud worker direct private routing (`10.0.2.0/24 <-> 10.0.1.0/24`); set `false` with `enable_kubespan = true` to onboard Robot servers over public IPs without a vSwitch.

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
- **Load Balancer Frontend**: Dedicated `hcloud_load_balancer.omni_lb` (`lb11`) serving all TCP/HTTPS/gRPC ports (`443`, `8090`, `8091`, `8100`, `8443`) over private IP (`use_private_ip = true`), plus optional `omni_domain` custom DNS name.
- **Persistent Primary IP**: `hcloud_primary_ip.omni_ipv4` (`auto_delete = false`) keeps the WireGuard UDP (`50180/udp`) IP identical across `omni_server` rotations.
- **Server Instance**: `hcloud_server.omni_server` (`cx23`)
- **Storage & DB Persistence**: 20GB persistent Hetzner Cloud Volume (`hcloud_volume.omni_data_vol`) mounted at `/var/lib/omni` storing Omni SQLite DB (`/var/lib/omni/data/omni.db`, mounted as `/var/lib/omni/omni.db` inside the container), Omni embedded etcd database (`--etcd-embedded=true`, `/var/lib/omni/data/etcd`, mounted as `/var/lib/omni/etcd`), Dex SQLite DB (`/var/lib/omni/data/dex.db`), and GPG encryption key (`/var/lib/omni/config/omni.asc`, optionally pinned via `omni_gpg_private_key`) — preserved across `omni_server` rotations.
- **Container Stack**: `ghcr.io/siderolabs/omni:v1.13.3` + `ghcr.io/dexidp/dex:v2.41.1` managed via Docker Compose
- **Web Console URL**: `https://<OMNI_LB_IP_OR_DOMAIN>` (remains unchanged on instance rotation)
- **Network Ports**:
  - `443` TCP (Omni UI and API)
  - `8090` TCP (SideroLink Machine API)
  - `8091` TCP (Event Sink)
  - `8100` TCP (Kubernetes Proxy)
  - `8443` TCP (Dex OIDC Identity Provider)
  - `50180` UDP (WireGuard SideroLink Tunnel)

### Sidero Omni Setup & Access:

1. Retrieve the Omni Management Console URL and initial Admin Credentials from Terraform outputs:
   ```bash
   terraform output omni_server
   ```
2. Open `https://<OMNI_LB_IP_OR_DOMAIN>` in your browser (accepting the self-signed cert or using your TLS-terminating proxy/DNS).
3. Sign in using your configured `omni_admin_email` and auto-generated `admin_credentials.password`.

---

## 3. Omni-Only Workflow: Talos Cluster + Karpenter + Hetzner Robot Servers

When deploying Omni with `omni_only = true`, Omni acts as the persistent control-plane manager while **Karpenter** autoscales Hetzner Cloud workers and **Hetzner Robot** bare-metal servers join over a **vSwitch**:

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
    Admin["Admin (Omni UI / omnictl / kubectl)"] -->|"HTTPS :443 / :8443 / :8100"| OmniLB["Hetzner LB (omni_lb)\nStable Endpoint"]
    OmniLB -->|"Private IP"| OmniVM["Omni Server + 20GB Volume\n(omni.db + dex.db + omni.asc)"]

    subgraph CloudNet["Hetzner Private Network (10.0.0.0/16)"]
        CP["Talos Control Planes (10.0.1.2..4)\nRegistered via SideroLink"]
        Karpenter["Karpenter Controller\n(HCloudNodeClass + NodePool)"]
        WK["Karpenter Cloud Workers (10.0.1.X)\nAuto-provisioned via Omni Join Config"]
        VS["hcloud_network_subnet\ntype=vswitch (10.0.2.0/24)"]
    end

    subgraph Robot["Hetzner Robot Bare-Metal / GPU (10.0.2.X)"]
        RB["Robot Server (eth0.4000, MTU 1400)\nFlashed w/ Talos + NVIDIA Extensions"]
    end

    CP -->|"SideroLink :8090 / WG :50180"| OmniLB
    CP -->|"Scale Workers"| Karpenter
    Karpenter -->|"Provision + userDataSecretRef"| WK
    WK -->|"SideroLink Auto-Register"| OmniLB
    VS <-->|"VLAN 4000"| RB
    RB -->|"SideroLink :8090"| OmniLB
```

### Step 1: Deploy Omni Management Plane (`omni_only = true`)
1. Run `terraform apply -var-file=tests/configs/omni-only.tfvars -var="omni_domain=omni.example.com"`.
2. Retrieve the Load Balancer IP (`public_ip`) and persistent Primary IP (`server_public_ip`) from `terraform output omni_server`.
3. Point your DNS `A` record (`omni.example.com`) to **`public_ip` (the Load Balancer IP)**.

### Step 2: Create the Talos Cluster in Omni
1. In the Omni UI (`https://omni.example.com`), click **Download Installation Media** (select Hetzner Cloud `amd64` or copy the **SideroLink Join Config**).
2. Provision 3 control plane VMs in Hetzner Cloud (`cx23`, attached to the same `hcloud_network` `10.0.1.0/24`, with the Omni SideroLink `user_data`), or use Omni's Hetzner Infra Provider.
3. Once the 3 machines appear in Omni **Machines**, create a Talos cluster (via Omni UI or `omnictl cluster template sync`) with:
   - `KubeFlannelCNIConfig` / `KubeProxyConfig` disabled (for Cilium `kubeProxyReplacement = true`)
   - `nodeIP.validSubnets: ["10.0.1.0/24"]`
   - `externalCloudProvider.enabled: true`
4. Install **Cilium** (`kubeProxyReplacement=true`, `karpenter` / `k8sServiceHost=127.0.0.1`, `k8sServicePort=7445`), **`hcloud-cloud-controller-manager`**, and **`hcloud-csi`** into the cluster.

### Step 3: Add Karpenter Autoscaling (`karpenter-provider-hetzner`)
To let Karpenter autoscale Hetzner Cloud workers into the Omni-managed cluster:

1. **Extract Omni's SideroLink Registration YAML** from the Omni UI (**Machines → Join Config**) or `omnictl get jointokens` and combine it with a `KubeNodeConfig` patch for the pool's labels/taints:
   ```yaml
   # omni-worker-userdata.yaml
   apiVersion: v1alpha1
   kind: SideroLinkConfig
   apiUrl: https://omni.example.com:8090/?jointoken=<OMNI_JOIN_TOKEN>
   ---
   apiVersion: v1alpha1
   kind: EventSinkConfig
   endpoint: '[fdae:41e4:649b:9303::1]:8091'
   ---
   apiVersion: v1alpha1
   kind: KmsgLogConfig
   name: omni-kmsg
   url: tcp://[fdae:41e4:649b:9303::1]:8092
   ---
   apiVersion: v1alpha1
   kind: TrustedRootsConfig
   name: omni-ca
   certificates: |
     <OMNI_CA_CERT_PEM>
   ---
   apiVersion: v1alpha1
   kind: KubeNodeConfig
   nodeIP:
     validSubnets:
       - 10.0.1.0/24
   labels:
     role: general
   ```
2. **Create Secrets & Install `karpenter-provider-hetzner`**:
   ```bash
   kubectl -n kube-system create secret generic hcloud-token \
     --from-literal=token="<HCLOUD_TOKEN>"

   kubectl -n kube-system create secret generic karpenter-userdata-general \
     --from-file=userData=omni-worker-userdata.yaml

   helm upgrade --install karpenter-provider-hetzner \
     oci://ghcr.io/stubbi/charts/karpenter-provider-hetzner \
     --version 3.1.0 \
     --namespace kube-system \
     --set clusterName="<CLUSTER_NAME>" \
     --set auth.secretRef.name=hcloud-token \
     --set auth.secretRef.key=token
   ```
3. **Apply `HCloudNodeClass` & `NodePool`**:
   ```yaml
   apiVersion: karpenter.hetzner.cloud/v1
   kind: HCloudNodeClass
   metadata:
     name: general
   spec:
     locations: ["fsn1"]
     networkID: <HCLOUD_NETWORK_ID>
     firewallIDs: [<HCLOUD_FIREWALL_ID>]
     sshKeyIDs: [<HCLOUD_SSH_KEY_ID>]
     enablePublicIPv4: true   # Set false if using NAT gateway + explicit eth0 routes
     enablePublicIPv6: false
     placementGroupStrategy: none
     imageSelector:
       family: talos
       selector:
         os: talos
         version: v1.14.5
     userDataSecretRef:
       name: karpenter-userdata-general
       namespace: kube-system
       key: userData
   ---
   apiVersion: karpenter.sh/v1
   kind: NodePool
   metadata:
     name: general
   spec:
     template:
       metadata:
         labels:
           role: general
       spec:
         nodeClassRef:
           group: karpenter.hetzner.cloud
           kind: HCloudNodeClass
           name: general
         requirements:
           - key: kubernetes.io/arch
             operator: In
             values: ["amd64"]
           - key: karpenter.sh/capacity-type
             operator: In
             values: ["on-demand"]
           - key: node.kubernetes.io/instance-type
             operator: In
             values: ["cx23", "cpx22"]
     limits:
       nodes: "5"
   ```
4. Configure an **Auto-Accept / Dynamic MachineSet** in Omni (or label-matched MachineClass) so newly registered SideroLink machines join the cluster's worker MachineSet automatically.

### Step 4: Add Hetzner Robot Bare-Metal / GPU Servers
1. **Bridge vSwitch to the Cloud Network**: Create a vSwitch (VLAN `4000`) in Hetzner Robot, assign your Robot server(s), and attach a `vswitch` subnet (`10.0.2.0/24`) to `hcloud_network.k8s_net` (see [Hetzner Robot GPU Onboarding](hetzner-robot-gpu-talos.md)).
2. **Flash Bare-Metal Talos**: Boot the Robot server into **Linux Rescue System**, stream the Talos Image Factory `metal-amd64.raw.zst` image (with `nonfree-kmod-nvidia` + `nvidia-container-toolkit` extensions for GPU nodes) to `/dev/nvme0n1`, and reboot into Talos maintenance mode (`:50000`).
3. **Register into Omni with vSwitch Networking**:
   Combine Omni's `SideroLinkConfig` YAML with the vSwitch VLAN interface patch and apply it:
   ```yaml
   # robot-omni-patch.yaml
   machine:
     network:
       interfaces:
         - interface: eth0
           dhcp: true
           vlans:
             - vlanId: 4000
               mtu: 1400
               addresses:
                 - 10.0.2.10/24
               routes:
                 - network: 10.0.0.0/16
                   gateway: 10.0.2.1
   ---
   apiVersion: v1alpha1
   kind: KubeNodeConfig
   nodeIP:
     validSubnets:
       - 10.0.2.0/24
   labels:
     workload: llm
     accelerator: nvidia
   taints:
     nvidia.com/gpu: present:NoSchedule
   ```
   ```bash
   cat omni-join-config.yaml <(echo "---") robot-omni-patch.yaml > robot-register.yaml
   talosctl apply-config --insecure --nodes <ROBOT_PUBLIC_IP> --endpoints <ROBOT_PUBLIC_IP> --file robot-register.yaml
   ```
4. The Robot server appears in Omni **Machines**; assign it to your cluster's GPU worker MachineSet in Omni (or via `omnictl cluster template sync`) and deploy the NVIDIA Device Plugin as described in [Hetzner Robot GPU Onboarding](hetzner-robot-gpu-talos.md).

---

## 4. Joining & Creating a Talos Cluster on an Existing Omni Control Plane

When an Omni management plane is already running (e.g., deployed separately with `omni_only = true`), this module supports two modes to provision Talos nodes and attach them to that existing Omni instance:

### Option A: Full Declarative Cluster Creation (`siderolabs/omni` Provider)

Provide `omni_endpoint` and `omni_service_account_key` (generated via `omnictl serviceaccount create terraform`). The module will:
1. Create an `omni_join_token` (or reuse `omni_join_token` if provided) and fetch per-node SideroLink `user_data` via `data.omni_machine_join_config` (automatically injecting `TrustedRootsConfig` via `data.tls_certificate` when `omni_insecure_skip_tls_verify = true`).
2. Provision the Hetzner Cloud control plane and static worker VMs with those join configs.
3. Wait for each machine (`omni_machine_wait`), create the `omni_cluster`, apply `omni_config_patch` (`hcloud-ccm`, `hcloud-kubenode-ip`, `hcloud-etcd-subnet`, and `hcloud-cp-nat-forward` when `enable_nat_gateway = true` and `nat_gateway_mode = "control_plane"`), assign nodes (`omni_machine_set` / `omni_machine_set_node`), and wait for cluster readiness (`omni_cluster_wait`).
4. Deploy cluster bootstrap addons as ordered `omni_kubernetes_manifest` groups (`mode = "full"`) in [`omni_cluster.tf`](../omni_cluster.tf):
   - `cilium` (`weight = 50`, when `omni_talos_cni = "cilium"`): applies `omni_config_patch.cilium_cni` (`cni.name = "none"`, `proxy.disabled = true`) and deploys Cilium (`kubeProxyReplacement = true`, KubePrism `127.0.0.1:7445`).
   - `hcloud-ccm` (`weight = 100`): `Secret/hcloud` + `hcloud-cloud-controller-manager` (`networking.enabled = true`, `HCLOUD_NETWORK_ROUTES_ENABLED = "false"`).
   - `hcloud-csi` (`weight = 200`): `hcloud-csi` with control-plane tolerations.
   - `null_resource.omni_flannel_patch` (when `omni_talos_cni = "flannel"`, default): pins `ds/kube-flannel` VXLAN to the private network (`--iface-can-reach=<net_gateway_ip>`), and [`nat_gateway.tf`](../nat_gateway.tf) deploys `control-plane-nat-gateway` when `nat_gateway_mode = "control_plane"`.
5. When `enable_worker_autoscaler = true` and `worker_autoscaler_provider = "karpenter"`, [`omni_cluster.tf`](../omni_cluster.tf) creates `omni_machine_class` + `Unlimited` `omni_machine_set` per worker group, applies `omni_config_patch.karpenter_nat_route` (`DHCPv4Config` + `LinkConfig` routes on `eth0` for private workers when `enable_nat_gateway = true`), renders `karpenter-provider-hetzner` (`data.helm_template.omni_karpenter`), and deploys ordered `omni_kubernetes_manifest` groups:
   - `karpenter` (`weight = 300`): `Secret/hcloud-token`, `Secret/karpenter-userdata-*` (with `omni_machine_join_config`, `TrustedRootsConfig`, and NAT `eth0` routes), and `karpenter-provider-hetzner` patched with `hostNetwork = true` and `dnsPolicy = "Default"`.
   - `karpenter-pools` (`weight = 350`): `HCloudNodeClass` and `NodePool` manifests from [`modules/karpenter-worker/`](../modules/karpenter-worker/).
   - `omni-karpenter-gc` (`weight = 400`): `CronJob/omni-karpenter-gc` (`*/1 * * * *`, `hostNetwork = true`, `dnsPolicy = "ClusterFirstWithHostNet"`, scheduled on control planes) to automatically clean up stale Karpenter machines in Omni.
   - `flux-operator` (`weight = 500`, when `enable_flux_operator = true`): deploys `oci://ghcr.io/controlplaneio-fluxcd/charts/flux-operator` (plus `Namespace/${flux_operator_namespace}`) into `flux-system`.

```hcl
module "k8s_cluster" {
  source = "git@gitlab.com:theseusorg/terraform-hcloud-k8s.git"

  cluster_name  = "ortum-talos"
  hcloud_token  = var.hcloud_token
  location      = "fsn1"
  k8s_distro    = "talos"
  server_count  = 3
  talos_version = "v1.14.7"
  k8s_version   = "v1.36.2"

  enable_worker_autoscaler   = true
  worker_autoscaler_provider = "karpenter"
  enable_nat_gateway         = true
  nat_gateway_mode           = "control_plane"

  omni_endpoint                 = "https://omni.example.com"
  omni_service_account_key      = var.omni_service_account_key
  omni_use_grpc_tunnel          = false # Direct SideroLink UDP 50180 + TCP 8090
  omni_insecure_skip_tls_verify = false # True if using self-signed Omni TLS instead of Caddy Let's Encrypt

  worker_groups = {
    general = {
      count       = 0
      min_count   = 0
      max_count   = 3
      node_type   = "cx23"
      volume_size = 10
      labels      = { role = "general", tier = "app" }
      taints      = []
    }
  }
}
```

### Option B: Token-Only Machine Registration (`omni_join_token`)

If you prefer to create the cluster manually in the Omni UI/CLI and only want Terraform to boot Hetzner VMs registered to Omni, omit `omni_service_account_key` and pass `omni_endpoint` + `omni_join_token` (and optional `omni_ca_cert` for self-signed Omni servers):

```hcl
module "k8s_cluster" {
  source = "git@gitlab.com:drpdishant/terraform-hcloud-k8s.git"

  cluster_name = "ortum-prod"
  hcloud_token = var.hcloud_token
  location     = "fsn1"
  k8s_distro   = "talos"
  server_count = 3

  omni_endpoint   = "https://<OMNI_LB_PUBLIC_IP>:8090"
  omni_join_token = var.omni_join_token
  omni_ca_cert    = var.omni_ca_cert # Optional PEM CA cert
}
```

---

## 5. Future Plan: HashiCorp Vault KMS & Secret Integration

To replace `nodeID` keys or Terraform-managed `hcloud-csi` passphrases with centralized HashiCorp Vault key management in a future iteration:

### A. Talos Node Disks (`EPHEMERAL` / `UserVolumeConfig`) via Vault Transit + KMS Proxy
Talos's `kms` key provider speaks Sidero Labs' gRPC KMS protocol (`Seal` / `Unseal`), whereas Vault's Transit Secrets Engine exposes an HTTP REST API (`/v1/transit/encrypt/...` and `/v1/transit/decrypt/...`). Connecting them requires:

1. **Vault Transit Engine**: Enable `transit` on Vault and create a dedicated key (e.g., `transit/keys/talos-luks2`) with a policy allowing `update` on `transit/encrypt/*` and `transit/decrypt/*`.
2. **External Talos-to-Vault KMS gRPC Proxy**: Run a lightweight gRPC KMS bridge (e.g., `talos-kms-vault`) **outside** the target Kubernetes cluster (for example alongside Vault or on the Omni management host) behind HTTPS TLS so Talos nodes can unseal disks at early boot before CNI/kubelet start.
3. **Terraform Configuration**:
   ```hcl
   enable_talos_worker_ephemeral_encryption       = true
   talos_worker_ephemeral_encryption_key_provider = "kms"
   talos_worker_ephemeral_encryption_kms_endpoint = "https://kms.example.com:4443"
   ```
   *(For static Cloud or Robot `UserVolumeConfig` disks, set `volume_encryption_key_provider = "kms"` and `volume_encryption_kms_endpoint`, or `kms_endpoint` in `robot_user_volumes`.)*

### B. `hcloud-csi` PVCs via External Secrets Operator + Vault KV v2
Instead of storing `hcloud_csi_encryption_passphrase` in Terraform state (`enable_hcloud_csi_encryption = true`):

1. Store `encryption-passphrase` in Vault KV v2 (e.g., `main/infra/hcloud-csi`).
2. Leave `enable_hcloud_csi_encryption = false` in Terraform (or add an `existing_secret` toggle) and manage `ExternalSecret/hcloud-csi-encryption` + `StorageClass/hcloud-volumes-encrypted` in GitOps/Flux referencing your `ClusterSecretStore` (`vault`).
