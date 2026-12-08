# Terraform Module for High Availability Kubernetes on Hetzner Cloud

![Architecture & Enterprise Features](docs/assets/architecture-card.svg)

Production-ready Terraform module to deploy High Availability (HA) Kubernetes control plane and autoscaling worker infrastructure on Hetzner Cloud (`hcloud`) and **Hetzner Robot** bare-metal servers, supporting **K3s**, **RKE2**, and **Talos Linux** distributions with an optional **Sidero Omni** management platform.

---

## Features

- **Multi-Distribution Support**: Seamlessly deploy **K3s** (`k8s_distro = "k3s"`), **RKE2** (`k8s_distro = "rke2"`), or **Talos Linux** (`k8s_distro = "talos"`).
- **Automated Talos Snapshot & Bootstrap**: Automatically builds and uploads Talos Linux Hetzner snapshots via `hcloud-talos/imager` (`talos_schematic_id`, default `talos_version = "v1.14.5"`) and generates/bootstraps full machine configurations via `siderolabs/talos`.
- **Configurable Worker Groups**: Define heterogeneous `worker_groups` via `modules/worker/` with per-group `count`, `min_count`, `max_count`, `node_type`, `volume_size`, Kubernetes `labels`, and `taints`.
- **Worker Autoscaling (Cluster Autoscaler & Karpenter)**: Enable `enable_worker_autoscaler = true` with either `worker_autoscaler_provider = "cluster-autoscaler"` (Hetzner cloud provider) or `worker_autoscaler_provider = "karpenter"` (`modules/karpenter-worker/` deploying `karpenter-provider-hetzner`, `HCloudNodeClass`, and `NodePool`).
- **Sidero Omni Platform**: Provision a dedicated, persistent **Sidero Omni** management server (`enable_omni = true`) for Talos cluster management.
- **Production HA & Quorum Enforcement**: Automatically enforces `server_count >= 3` for RKE2 HA etcd production deployment.
- **Zero-Downtime Rolling Updates**: Configured with `create_before_destroy = true` for sequential, non-disruptive node replacements without losing etcd quorum.
- **State Persistence**: Embedded etcd/SQLite datastores backed by dedicated persistent Hetzner Cloud Volumes, or offloaded to an external PostgreSQL datastore server.
- **Automated Networking, Cilium CNI & Load Balancing**: Hetzner Load Balancer auto-detects private node IPs (`10.0.1.X`), configures private-network routing (`eth1` / `enp7s0`) and `tls-san`, and deploys **Cilium** (`cilium/cilium` via Helm on Talos/K3s, `rke2-cilium` on RKE2).

---

## Quick Start

### 1. Basic Usage Example

Add the module to your Terraform configuration:

```hcl
module "k8s_cluster" {
  source = "git::https://gitlab.com/theseusorg/terraform-hcloud-k8s.git" # Or pin a release tag: ?ref=v1.0.0-alpha.1

  hcloud_token   = var.hcloud_token
  location       = "fsn1"
  k8s_distro     = "talos"    # "k3s", "rke2", or "talos"
  server_count   = 3          # 1 for K3s/Talos single-node, 3+ for HA
  datastore_mode = "embedded" # "embedded" or "external"

  enable_worker_autoscaler   = true
  worker_autoscaler_provider = "karpenter" # "cluster-autoscaler" or "karpenter"

  worker_groups = {
    general = {
      count       = 1
      min_count   = 1
      max_count   = 3
      node_type   = "cx23"
      volume_size = 10
      labels      = { role = "general", tier = "app" }
      taints      = []
    }
    compute = {
      count       = 1
      min_count   = 1
      max_count   = 2
      node_type   = "cpx31"
      volume_size = 0
      labels      = { role = "compute" }
      taints      = ["dedicated=compute:NoExecute"]
    }
  }
}
```

### 2. Deploy

```bash
terraform init
terraform plan
terraform apply
```

### 3. Test Suite

```bash
# Talos HA + Cluster Autoscaler
TF_VAR_hcloud_token="<TOKEN>" ./tests/scripts/run-test.sh --distro talos --apply

# Talos HA + Karpenter Hetzner Provider
TF_VAR_hcloud_token="<TOKEN>" ./tests/scripts/run-test.sh --distro talos --config tests/configs/talos-karpenter.tfvars --apply
```

### 4. Setup `kubeconfig` (Per Distribution)

Once `terraform apply` completes:

#### Talos Linux (Standalone, `enable_omni = false`)
```bash
mkdir -p ~/.kube ~/.talos
terraform output -raw kubeconfig > ~/.kube/config-talos-hetzner && chmod 600 ~/.kube/config-talos-hetzner
terraform output -raw talosconfig > ~/.talos/config-hetzner && chmod 600 ~/.talos/config-hetzner

export KUBECONFIG=~/.kube/config-talos-hetzner
export TALOSCONFIG=~/.talos/config-hetzner
kubectl get nodes -o wide
```

#### Talos Linux + Sidero Omni (`enable_omni = true`)
```bash
# Get Omni URL and admin credentials, then download kubeconfig from the Omni UI or omnictl
terraform output -json omni_server
omnictl kubeconfig ~/.kube/config-talos-omni
export KUBECONFIG=~/.kube/config-talos-omni
kubectl get nodes -o wide
```

#### K3s (`k8s_distro = "k3s"`)
```bash
mkdir -p ~/.kube
# If ssh_public_key was left empty, export the generated SSH private key:
terraform output -raw ssh_private_key > ~/.ssh/hcloud_k3s && chmod 600 ~/.ssh/hcloud_k3s

CP1_IP=$(terraform output -json control_plane_servers | jq -r '.[0].public_ip')
LB_IP=$(terraform output -raw k8s_load_balancer_ip)
ssh -i ~/.ssh/hcloud_k3s root@"$CP1_IP" 'cat /etc/rancher/k3s/k3s.yaml' | sed "s/127.0.0.1/$LB_IP/g" > ~/.kube/config-k3s-hetzner
chmod 600 ~/.kube/config-k3s-hetzner

export KUBECONFIG=~/.kube/config-k3s-hetzner
kubectl get nodes -o wide
```

#### RKE2 (`k8s_distro = "rke2"`)
```bash
mkdir -p ~/.kube
# If ssh_public_key was left empty, export the generated SSH private key:
terraform output -raw ssh_private_key > ~/.ssh/hcloud_rke2 && chmod 600 ~/.ssh/hcloud_rke2

CP1_IP=$(terraform output -json control_plane_servers | jq -r '.[0].public_ip')
LB_IP=$(terraform output -raw k8s_load_balancer_ip)
ssh -i ~/.ssh/hcloud_rke2 root@"$CP1_IP" 'cat /etc/rancher/rke2/rke2.yaml' | sed "s/127.0.0.1/$LB_IP/g" > ~/.kube/config-rke2-hetzner
chmod 600 ~/.kube/config-rke2-hetzner

export KUBECONFIG=~/.kube/config-rke2-hetzner
kubectl get nodes -o wide
```

---

## Documentation Directory (`docs/`)

For detailed technical guides, architecture flowcharts, and operational workflows, refer to the documentation in the [`docs/`](docs/) directory:

- 📐 **[Architecture Diagrams & Scenarios](docs/architecture.md)** — Mermaid flowcharts for all deployment topologies (Single-node K3s, Multi-node RKE2 HA, External PostgreSQL, and Talos + Sidero Omni).
- 🧩 **[Worker Groups & Autoscaling Guide](docs/workers-and-autoscaling.md)** — Heterogeneous `worker_groups`, `modules/worker/`, Kubernetes Cluster Autoscaler, and Karpenter Hetzner Provider (`modules/karpenter-worker/`).
- 🎮 **[Hetzner Robot GPU (vLLM) Onboarding](docs/hetzner-robot-gpu-talos.md)** — Hybrid Hetzner Cloud + Hetzner Robot GPU architecture, vSwitch bridging, Talos NVIDIA setup, taints, and vLLM deployment.
- 💾 **[Datastore Modes & Persistence Guide](docs/datastore-modes.md)** — Embedded etcd/SQLite vs External PostgreSQL, static IP enforcement, and etcd quorum math.
- ⚡ **[Talos Linux & Sidero Omni Guide](docs/talos-and-omni.md)** — `hcloud-talos/imager`, `siderolabs/talos` bootstrap, `talosctl` usage, and Sidero Omni management server setup.
- 🔄 **[Upgrades & Server Replacements](docs/upgrades-and-replacements.md)** — Sequential rolling updates, `create_before_destroy` ordering, and zero-downtime maintenance.
- 💰 **[Infrastructure Cost Breakdown (Infracost)](docs/infracost.md)** — Estimated monthly cost matrix across all scenarios on Hetzner Cloud.
- 🧪 **[Test Matrix (Distros & Features)](docs/test-matrix.md)** — Live-tested vs. plan-only/untested distributions, NAT modes, upgrades, and known upstream caveats.

---

<!-- BEGIN_TF_DOCS -->
## Requirements

| Name | Version |
| ---- | ------- |
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | >= 1.5.0 |
| <a name="requirement_hcloud"></a> [hcloud](#requirement\_hcloud) | ~> 1.45 |
| <a name="requirement_hetznerrobot"></a> [hetznerrobot](#requirement\_hetznerrobot) | ~> 0.1 |
| <a name="requirement_imager"></a> [imager](#requirement\_imager) | ~> 1.0 |
| <a name="requirement_null"></a> [null](#requirement\_null) | ~> 3.2 |
| <a name="requirement_random"></a> [random](#requirement\_random) | ~> 3.5 |
| <a name="requirement_talos"></a> [talos](#requirement\_talos) | ~> 0.12 |
| <a name="requirement_tls"></a> [tls](#requirement\_tls) | ~> 4.0 |

## Providers

| Name | Version |
| ---- | ------- |
| <a name="provider_hcloud"></a> [hcloud](#provider\_hcloud) | 1.70.2 |
| <a name="provider_hetznerrobot"></a> [hetznerrobot](#provider\_hetznerrobot) | 0.1.1 |
| <a name="provider_imager"></a> [imager](#provider\_imager) | 1.0.26 |
| <a name="provider_null"></a> [null](#provider\_null) | 3.3.2 |
| <a name="provider_random"></a> [random](#provider\_random) | 3.9.1 |
| <a name="provider_talos"></a> [talos](#provider\_talos) | 0.12.0 |
| <a name="provider_tls"></a> [tls](#provider\_tls) | 4.4.2 |

## Modules

| Name | Source | Version |
| ---- | ------ | ------- |
| <a name="module_k3s"></a> [k3s](#module\_k3s) | ./modules/k3s | n/a |
| <a name="module_karpenter_worker"></a> [karpenter\_worker](#module\_karpenter\_worker) | ./modules/karpenter-worker | n/a |
| <a name="module_omni"></a> [omni](#module\_omni) | ./modules/omni | n/a |
| <a name="module_rke2"></a> [rke2](#module\_rke2) | ./modules/rke2 | n/a |
| <a name="module_robot_worker"></a> [robot\_worker](#module\_robot\_worker) | ./modules/robot-worker | n/a |
| <a name="module_talos"></a> [talos](#module\_talos) | ./modules/talos | n/a |
| <a name="module_worker"></a> [worker](#module\_worker) | ./modules/worker | n/a |

## Inputs

| Name | Description | Type | Default | Required |
| ---- | ----------- | ---- | ------- | :------: |
| <a name="input_cilium_version"></a> [cilium\_version](#input\_cilium\_version) | Cilium Helm chart version installed on Talos and K3s clusters | `string` | `"1.20.5"` | no |
| <a name="input_cluster_autoscaler_version"></a> [cluster\_autoscaler\_version](#input\_cluster\_autoscaler\_version) | Container image tag for registry.k8s.io/autoscaling/cluster-autoscaler | `string` | `"v1.36.2"` | no |
| <a name="input_cluster_name"></a> [cluster\_name](#input\_cluster\_name) | Name prefix for all resources created in Hetzner Cloud | `string` | `"k8s-ha"` | no |
| <a name="input_cluster_token"></a> [cluster\_token](#input\_cluster\_token) | Custom secret token used for Kubernetes node joining. If empty, a random token is generated. | `string` | `""` | no |
| <a name="input_datastore_mode"></a> [datastore\_mode](#input\_datastore\_mode) | Datastore mode when server\_count = 1 ('embedded' for SQLite/etcd, 'external' for PostgreSQL server). Always 'external' for server\_count > 1. | `string` | `"embedded"` | no |
| <a name="input_datastore_type"></a> [datastore\_type](#input\_datastore\_type) | Server type for the PostgreSQL HA datastore node | `string` | `"cx23"` | no |
| <a name="input_datastore_volume_size"></a> [datastore\_volume\_size](#input\_datastore\_volume\_size) | Size of the Hetzner Cloud Volume (in GB) for PostgreSQL state persistence | `number` | `10` | no |
| <a name="input_db_password"></a> [db\_password](#input\_db\_password) | Custom password for PostgreSQL database. If empty, a random password is generated. | `string` | `""` | no |
| <a name="input_enable_hcloud_ccm"></a> [enable\_hcloud\_ccm](#input\_enable\_hcloud\_ccm) | Deploy Hetzner Cloud Controller Manager (hcloud-ccm) and CSI Driver (hcloud-csi) on standalone Talos clusters | `bool` | `true` | no |
| <a name="input_enable_nat_gateway"></a> [enable\_nat\_gateway](#input\_enable\_nat\_gateway) | Enable NAT gateway egress routing (0.0.0.0/0) so worker nodes can run without public IPv4 addresses | `bool` | `false` | no |
| <a name="input_enable_omni"></a> [enable\_omni](#input\_enable\_omni) | Set to true to provision a dedicated Sidero Omni management server instance for Talos cluster management | `bool` | `false` | no |
| <a name="input_enable_robot_workers"></a> [enable\_robot\_workers](#input\_enable\_robot\_workers) | Enable onboarding Hetzner Robot dedicated servers onto the Talos cluster via vSwitch | `bool` | `false` | no |
| <a name="input_enable_talos_disk_encryption"></a> [enable\_talos\_disk\_encryption](#input\_enable\_talos\_disk\_encryption) | Enable Talos LUKS2 system disk encryption (STATE and EPHEMERAL using nodeID key; only supported on fresh ISO/PXE installs, not pre-formatted hcloud snapshots) | `bool` | `false` | no |
| <a name="input_enable_worker_autoscaler"></a> [enable\_worker\_autoscaler](#input\_enable\_worker\_autoscaler) | Deploy worker autoscaling (Cluster Autoscaler or Karpenter) for worker\_groups | `bool` | `false` | no |
| <a name="input_flannel_backend"></a> [flannel\_backend](#input\_flannel\_backend) | Flannel CNI backend overlay mode (wireguard-native for NAT bypass & encryption, vxlan, or none) | `string` | `"wireguard-native"` | no |
| <a name="input_hcloud_token"></a> [hcloud\_token](#input\_hcloud\_token) | Hetzner Cloud API token | `string` | n/a | yes |
| <a name="input_k8s_data_volume_size"></a> [k8s\_data\_volume\_size](#input\_k8s\_data\_volume\_size) | Size of the Hetzner Cloud Volume (in GB) for embedded Kubernetes state persistence (/var/lib/rancher) when server\_count = 1 | `number` | `10` | no |
| <a name="input_k8s_distro"></a> [k8s\_distro](#input\_k8s\_distro) | Kubernetes server distribution ('k3s', 'rke2', or 'talos') | `string` | `"k3s"` | no |
| <a name="input_k8s_version"></a> [k8s\_version](#input\_k8s\_version) | Kubernetes release tag (e.g., v1.36.2+k3s1, v1.30.3+rke2r1, v1.30.0) or update channel (stable, latest) | `string` | `"v1.36.2+k3s1"` | no |
| <a name="input_karpenter_placement_group_strategy"></a> [karpenter\_placement\_group\_strategy](#input\_karpenter\_placement\_group\_strategy) | Hetzner placement group strategy for Karpenter HCloudNodeClass ('none' or 'spread') | `string` | `"none"` | no |
| <a name="input_karpenter_version"></a> [karpenter\_version](#input\_karpenter\_version) | karpenter-provider-hetzner Helm chart version when worker\_autoscaler\_provider = 'karpenter' | `string` | `"v3.1.0"` | no |
| <a name="input_location"></a> [location](#input\_location) | Hetzner Cloud datacenter location (e.g., nbg1, fsn1, hel1) | `string` | `"nbg1"` | no |
| <a name="input_nat_gateway_mode"></a> [nat\_gateway\_mode](#input\_nat\_gateway\_mode) | NAT gateway architecture when enable\_nat\_gateway = true ('dedicated' for a dedicated NAT VM, or 'control\_plane' to route worker egress through control plane nodes) | `string` | `"dedicated"` | no |
| <a name="input_network_cidr"></a> [network\_cidr](#input\_network\_cidr) | CIDR range for the private network | `string` | `"10.0.0.0/16"` | no |
| <a name="input_omni_admin_email"></a> [omni\_admin\_email](#input\_omni\_admin\_email) | Admin user email address for Dex OIDC and Sidero Omni initial user | `string` | `"admin@omni.internal"` | no |
| <a name="input_omni_admin_password"></a> [omni\_admin\_password](#input\_omni\_admin\_password) | Admin user password for Dex OIDC login (leave empty to auto-generate) | `string` | `""` | no |
| <a name="input_omni_auth0_client_id"></a> [omni\_auth0\_client\_id](#input\_omni\_auth0\_client\_id) | Auth0 Client ID (required if omni\_auth\_provider = 'auth0') | `string` | `""` | no |
| <a name="input_omni_auth0_domain"></a> [omni\_auth0\_domain](#input\_omni\_auth0\_domain) | Auth0 domain URL (required if omni\_auth\_provider = 'auth0') | `string` | `""` | no |
| <a name="input_omni_domain"></a> [omni\_domain](#input\_omni\_domain) | Optional custom DNS domain pointing to the Omni Load Balancer IP (defaults to LB IPv4 if empty) | `string` | `""` | no |
| <a name="input_omni_auth_provider"></a> [omni\_auth\_provider](#input\_omni\_auth\_provider) | Authentication provider mode: 'dex' (inbuilt self-hosted Dex OIDC) or 'auth0' | `string` | `"dex"` | no |
| <a name="input_omni_only"></a> [omni\_only](#input\_omni\_only) | Provision only the Sidero Omni management plane (LB, persistent volume, Primary IP, Omni/Dex, network, firewall) without any Kubernetes cluster nodes | `bool` | `false` | no |
| <a name="input_omni_server_type"></a> [omni\_server\_type](#input\_omni\_server\_type) | Hetzner Cloud server type for the Sidero Omni management server | `string` | `"cx23"` | no |
| <a name="input_omni_volume_size"></a> [omni\_volume\_size](#input\_omni\_volume\_size) | Size of the Hetzner Cloud Volume (in GB) for Sidero Omni data persistence | `number` | `20` | no |
| <a name="input_os_image"></a> [os\_image](#input\_os\_image) | Base OS image for Hetzner Cloud instances (e.g., ubuntu-24.04, debian-12, rocky-9, almalinux-9, or a custom image ID) | `string` | `"ubuntu-24.04"` | no |
| <a name="input_robot_password"></a> [robot\_password](#input\_robot\_password) | Hetzner Robot Webservice password (or set HETZNER\_ROBOT\_PASSWORD) | `string` | `""` | no |
| <a name="input_robot_servers"></a> [robot\_servers](#input\_robot\_servers) | Map of Hetzner Robot dedicated servers to flash with Talos and join via vSwitch | `map(object(...))` | `{}` | no |
| <a name="input_robot_talos_schematic_id"></a> [robot\_talos\_schematic\_id](#input\_robot\_talos\_schematic\_id) | Talos Image Factory schematic ID for Robot bare-metal servers (defaults to var.talos\_schematic\_id if empty) | `string` | `""` | no |
| <a name="input_robot_username"></a> [robot\_username](#input\_robot\_username) | Hetzner Robot Webservice username (or set HETZNER\_ROBOT\_USER) | `string` | `""` | no |
| <a name="input_robot_vswitch_id"></a> [robot\_vswitch\_id](#input\_robot\_vswitch\_id) | Existing Hetzner Robot vSwitch ID (0 to create a new vSwitch) | `number` | `0` | no |
| <a name="input_robot_vswitch_subnet_cidr"></a> [robot\_vswitch\_subnet\_cidr](#input\_robot\_vswitch\_subnet\_cidr) | Private subnet CIDR dedicated to the Robot vSwitch inside network\_cidr | `string` | `"10.0.2.0/24"` | no |
| <a name="input_robot_vswitch_vlan"></a> [robot\_vswitch\_vlan](#input\_robot\_vswitch\_vlan) | VLAN ID for the Robot vSwitch (4000-4091) | `number` | `4000` | no |
| <a name="input_server_count"></a> [server\_count](#input\_server\_count) | Number of Kubernetes control plane server nodes (K3s: 1+, RKE2: 3+ for HA production etcd) | `number` | `1` | no |
| <a name="input_server_type"></a> [server\_type](#input\_server\_type) | Server type for Kubernetes control plane nodes (e.g., cx23, cpx21, cx21) | `string` | `"cx23"` | no |
| <a name="input_ssh_public_key"></a> [ssh\_public\_key](#input\_ssh\_public\_key) | Public SSH key for node access. If left empty, a keypair will be generated dynamically. | `string` | `""` | no |
| <a name="input_subnetwork_cidr"></a> [subnetwork\_cidr](#input\_subnetwork\_cidr) | CIDR range for the private subnetwork | `string` | `"10.0.1.0/24"` | no |
| <a name="input_talos_image"></a> [talos\_image](#input\_talos\_image) | Optional pre-existing Hetzner Cloud Snapshot ID or custom image for Talos Linux nodes (auto-built via hcloud-talos/imager if empty) | `string` | `""` | no |
| <a name="input_talos_schematic_id"></a> [talos\_schematic\_id](#input\_talos\_schematic\_id) | Talos Image Factory schematic ID used by hcloud-talos/imager to build/upload the Hetzner snapshot | `string` | `"ce4c980550dd2ab1b17bbf2b08801c7eb59418eafe8f279833297925d67c7515"` | no |
| <a name="input_talos_version"></a> [talos\_version](#input\_talos\_version) | Talos Linux release version (e.g., v1.14.5) | `string` | `"v1.14.5"` | no |
| <a name="input_worker_autoscaler_provider"></a> [worker\_autoscaler\_provider](#input\_worker\_autoscaler\_provider) | Autoscaler implementation when enable\_worker\_autoscaler = true ('cluster-autoscaler' or 'karpenter') | `string` | `"cluster-autoscaler"` | no |
| <a name="input_worker_groups"></a> [worker\_groups](#input\_worker\_groups) | Map of worker node groups with configurable count, min\_count, max\_count, node\_type, fallback\_node\_types, volume\_size (GB), Kubernetes labels, and taints | `map(object(...))` | `{}` | no |

## Outputs

| Name | Description |
| ---- | ----------- |
| <a name="output_agent_join_command"></a> [agent\_join\_command](#output\_agent\_join\_command) | Full command to join a worker node (agent) to the cluster via Load Balancer |
| <a name="output_agent_task_command"></a> [agent\_task\_command](#output\_agent\_task\_command) | Go-task command format to launch an agent node using Incus |
| <a name="output_cluster_token"></a> [cluster\_token](#output\_cluster\_token) | Bootstrap / Cluster join token for adding server or agent nodes |
| <a name="output_control_plane_servers"></a> [control\_plane\_servers](#output\_control\_plane\_servers) | Control plane server details |
| <a name="output_datastore_server"></a> [datastore\_server](#output\_datastore\_server) | PostgreSQL HA datastore server details (null if using embedded SQLite/etcd datastore) |
| <a name="output_k8s_data_volume"></a> [k8s\_data\_volume](#output\_k8s\_data\_volume) | Persistent Hetzner Cloud Volume details for embedded Kubernetes data persistence (null if using external datastore or Talos) |
| <a name="output_k8s_load_balancer_ip"></a> [k8s\_load\_balancer\_ip](#output\_k8s\_load\_balancer\_ip) | Public IP address of the Hetzner Load Balancer for K8s API server (port 6443) |
| <a name="output_kubeconfig"></a> [kubeconfig](#output\_kubeconfig) | Generated Kubernetes kubeconfig (for standalone Talos clusters) |
| <a name="output_kubeconfig_command"></a> [kubeconfig\_command](#output\_kubeconfig\_command) | Command to fetch kubeconfig from a control plane node and configure access via Load Balancer IP |
| <a name="output_nat_gateway"></a> [nat\_gateway](#output\_nat\_gateway) | NAT gateway details (null if enable\_nat\_gateway = false) |
| <a name="output_omni_server"></a> [omni\_server](#output\_omni\_server) | Sidero Omni Management Server details (null if enable\_omni = false) |
| <a name="output_robot_workers"></a> [robot\_workers](#output\_robot\_workers) | Hetzner Robot vSwitch and onboarded dedicated worker node details (null if enable\_robot\_workers = false) |
| <a name="output_ssh_private_key"></a> [ssh\_private\_key](#output\_ssh\_private\_key) | Auto-generated private SSH key (if no external public key was provided) |
| <a name="output_talosconfig"></a> [talosconfig](#output\_talosconfig) | Generated talosctl client configuration (for standalone Talos clusters) |
| <a name="output_talosconfig_command"></a> [talosconfig\_command](#output\_talosconfig\_command) | Command to generate and fetch talosctl configuration when using Talos Linux distribution |
| <a name="output_worker_servers"></a> [worker\_servers](#output\_worker\_servers) | Provisioned worker server details grouped by '<group>-<index>' |
<!-- END_TF_DOCS -->
