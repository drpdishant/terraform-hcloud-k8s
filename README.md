# Terraform Module for High Availability Kubernetes on Hetzner Cloud

Production-ready Terraform module to deploy High Availability (HA) Kubernetes control plane infrastructure on Hetzner Cloud (`hcloud`), supporting **K3s**, **RKE2**, and **Talos Linux** distributions with an optional **Sidero Omni** management platform.

---

## Features

- **Multi-Distribution Support**: Seamlessly deploy **K3s** (`k8s_distro = "k3s"`), **RKE2** (`k8s_distro = "rke2"`), or **Talos Linux** (`k8s_distro = "talos"`).
- **Sidero Omni Platform**: Provision a dedicated, persistent **Sidero Omni** management server (`enable_omni = true`) for Talos cluster management.
- **Production HA & Quorum Enforcement**: Automatically enforces `server_count >= 3` for RKE2 HA etcd production deployment.
- **Zero-Downtime Rolling Updates**: Configured with `create_before_destroy = true` for sequential, non-disruptive node replacements without losing etcd quorum.
- **State Persistence**: Embedded etcd/SQLite datastores backed by dedicated persistent Hetzner Cloud Volumes, or offloaded to an external PostgreSQL datastore server.
- **Automated Networking & Load Balancing**: Hetzner Load Balancer auto-detects private node IPs (`10.0.1.X`) and sets `node-ip` and `tls-san` for `kubectl` and API access over private network and firewalls.

---

## Quick Start

### 1. Basic Usage Example

Add the module to your Terraform configuration:

```hcl
module "k8s_cluster" {
  source = "git@gitlab.com:drpdishant/terraform-hcloud-k8s.git"

  hcloud_token   = var.hcloud_token
  location       = "nbg1"
  k8s_distro     = "k3s"      # "k3s", "rke2", or "talos"
  server_count   = 1          # 1 for K3s/Talos single-node, 3+ for HA
  datastore_mode = "embedded" # "embedded" or "external"
}
```

### 2. Deploy

```bash
terraform init
terraform plan
terraform apply
```

---

## Documentation Directory (`docs/`)

For detailed technical guides, architecture flowcharts, and operational workflows, refer to the documentation in the [`docs/`](file:///home/dishantpandya/Projects/lab-infra/docs) directory:

- 📐 **[Architecture Diagrams & Scenarios](file:///home/dishantpandya/Projects/lab-infra/docs/architecture.md)** — Mermaid flowcharts for all 4 deployment topologies (Single-node K3s, Multi-node RKE2 HA, External PostgreSQL, and Talos + Sidero Omni).
- 💾 **[Datastore Modes & Persistence Guide](file:///home/dishantpandya/Projects/lab-infra/docs/datastore-modes.md)** — Embedded etcd/SQLite vs External PostgreSQL, static IP enforcement, and etcd quorum math.
- ⚡ **[Talos Linux & Sidero Omni Guide](file:///home/dishantpandya/Projects/lab-infra/docs/talos-and-omni.md)** — `talosctl` usage, machine config templates, and Sidero Omni management server setup.
- 🔄 **[Upgrades & Server Replacements](file:///home/dishantpandya/Projects/lab-infra/docs/upgrades-and-replacements.md)** — Sequential rolling updates, `create_before_destroy` ordering, and zero-downtime maintenance.
- 💰 **[Infrastructure Cost Breakdown (Infracost)](file:///home/dishantpandya/Projects/lab-infra/docs/infracost.md)** — Estimated monthly cost matrix across all scenarios on Hetzner Cloud.

---

<!-- BEGIN_TF_DOCS -->
## Requirements

| Name | Version |
| ---- | ------- |
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | >= 1.5.0 |
| <a name="requirement_hcloud"></a> [hcloud](#requirement\_hcloud) | ~> 1.45 |
| <a name="requirement_null"></a> [null](#requirement\_null) | ~> 3.2 |
| <a name="requirement_random"></a> [random](#requirement\_random) | ~> 3.5 |
| <a name="requirement_tls"></a> [tls](#requirement\_tls) | ~> 4.0 |

## Providers

| Name | Version |
| ---- | ------- |
| <a name="provider_hcloud"></a> [hcloud](#provider\_hcloud) | 1.68.0 |
| <a name="provider_null"></a> [null](#provider\_null) | 3.3.0 |
| <a name="provider_random"></a> [random](#provider\_random) | 3.9.0 |
| <a name="provider_tls"></a> [tls](#provider\_tls) | 4.3.0 |

## Modules

| Name | Source | Version |
| ---- | ------ | ------- |
| <a name="module_k3s"></a> [k3s](#module\_k3s) | ./modules/k3s | n/a |
| <a name="module_omni"></a> [omni](#module\_omni) | ./modules/omni | n/a |
| <a name="module_rke2"></a> [rke2](#module\_rke2) | ./modules/rke2 | n/a |
| <a name="module_talos"></a> [talos](#module\_talos) | ./modules/talos | n/a |

## Inputs

| Name | Description | Type | Default | Required |
| ---- | ----------- | ---- | ------- | :------: |
| <a name="input_cluster_name"></a> [cluster\_name](#input\_cluster\_name) | Name prefix for all resources created in Hetzner Cloud | `string` | `"k8s-ha"` | no |
| <a name="input_cluster_token"></a> [cluster\_token](#input\_cluster\_token) | Custom secret token used for Kubernetes node joining. If empty, a random token is generated. | `string` | `""` | no |
| <a name="input_datastore_mode"></a> [datastore\_mode](#input\_datastore\_mode) | Datastore mode when server\_count = 1 ('embedded' for SQLite/etcd, 'external' for PostgreSQL server). Always 'external' for server\_count > 1. | `string` | `"embedded"` | no |
| <a name="input_datastore_type"></a> [datastore\_type](#input\_datastore\_type) | Server type for the PostgreSQL HA datastore node | `string` | `"cx23"` | no |
| <a name="input_datastore_volume_size"></a> [datastore\_volume\_size](#input\_datastore\_volume\_size) | Size of the Hetzner Cloud Volume (in GB) for PostgreSQL state persistence | `number` | `10` | no |
| <a name="input_db_password"></a> [db\_password](#input\_db\_password) | Custom password for PostgreSQL database. If empty, a random password is generated. | `string` | `""` | no |
| <a name="input_enable_omni"></a> [enable\_omni](#input\_enable\_omni) | Set to true to provision a dedicated Sidero Omni management server instance for Talos cluster management | `bool` | `false` | no |
| <a name="input_flannel_backend"></a> [flannel\_backend](#input\_flannel\_backend) | Flannel CNI backend overlay mode (wireguard-native for NAT bypass & encryption, vxlan, or none) | `string` | `"wireguard-native"` | no |
| <a name="input_hcloud_token"></a> [hcloud\_token](#input\_hcloud\_token) | Hetzner Cloud API token | `string` | n/a | yes |
| <a name="input_k8s_data_volume_size"></a> [k8s\_data\_volume\_size](#input\_k8s\_data\_volume\_size) | Size of the Hetzner Cloud Volume (in GB) for embedded Kubernetes state persistence (/var/lib/rancher) when server\_count = 1 | `number` | `10` | no |
| <a name="input_k8s_distro"></a> [k8s\_distro](#input\_k8s\_distro) | Kubernetes server distribution ('k3s', 'rke2', or 'talos') | `string` | `"k3s"` | no |
| <a name="input_k8s_version"></a> [k8s\_version](#input\_k8s\_version) | Kubernetes release tag (e.g., v1.36.2+k3s1, v1.30.3+rke2r1, v1.30.0) or update channel (stable, latest) | `string` | `"v1.36.2+k3s1"` | no |
| <a name="input_location"></a> [location](#input\_location) | Hetzner Cloud datacenter location (e.g., nbg1, fsn1, hel1) | `string` | `"nbg1"` | no |
| <a name="input_network_cidr"></a> [network\_cidr](#input\_network\_cidr) | CIDR range for the private network | `string` | `"10.0.0.0/16"` | no |
| <a name="input_omni_server_type"></a> [omni\_server\_type](#input\_omni\_server\_type) | Hetzner Cloud server type for the Sidero Omni management server | `string` | `"cx23"` | no |
| <a name="input_omni_volume_size"></a> [omni\_volume\_size](#input\_omni\_volume\_size) | Size of the Hetzner Cloud Volume (in GB) for Sidero Omni data persistence | `number` | `20` | no |
| <a name="input_os_image"></a> [os\_image](#input\_os\_image) | Base OS image for Hetzner Cloud instances (e.g., ubuntu-24.04, debian-12, rocky-9, almalinux-9, or a custom image ID) | `string` | `"ubuntu-24.04"` | no |
| <a name="input_server_count"></a> [server\_count](#input\_server\_count) | Number of Kubernetes control plane server nodes (K3s: 1+, RKE2: 3+ for HA production etcd) | `number` | `1` | no |
| <a name="input_server_type"></a> [server\_type](#input\_server\_type) | Server type for Kubernetes control plane nodes (e.g., cx23, cpx21, cx21) | `string` | `"cx23"` | no |
| <a name="input_ssh_public_key"></a> [ssh\_public\_key](#input\_ssh\_public\_key) | Public SSH key for node access. If left empty, a keypair will be generated dynamically. | `string` | `""` | no |
| <a name="input_subnetwork_cidr"></a> [subnetwork\_cidr](#input\_subnetwork\_cidr) | CIDR range for the private subnetwork | `string` | `"10.0.1.0/24"` | no |
| <a name="input_talos_version"></a> [talos\_version](#input\_talos\_version) | Talos Linux release version (e.g., v1.8.0) | `string` | `"v1.8.0"` | no |

## Outputs

| Name | Description |
| ---- | ----------- |
| <a name="output_agent_join_command"></a> [agent\_join\_command](#output\_agent\_join\_command) | Full command to join a worker node (agent) to the cluster via Load Balancer |
| <a name="output_agent_task_command"></a> [agent\_task\_command](#output\_agent\_task\_command) | Go-task command format to launch an agent node using Incus |
| <a name="output_cluster_token"></a> [cluster\_token](#output\_cluster\_token) | Bootstrap / Cluster join token for adding server or agent nodes |
| <a name="output_control_plane_servers"></a> [control\_plane\_servers](#output\_control\_plane\_servers) | Control plane server details |
| <a name="output_datastore_server"></a> [datastore\_server](#output\_datastore\_server) | PostgreSQL HA datastore server details (null if using embedded SQLite/etcd datastore) |
| <a name="output_k8s_data_volume"></a> [k8s\_data\_volume](#output\_k8s\_data\_volume) | Persistent Hetzner Cloud Volume details for embedded Kubernetes data persistence (null if using external datastore) |
| <a name="output_k8s_load_balancer_ip"></a> [k8s\_load\_balancer\_ip](#output\_k8s\_load\_balancer\_ip) | Public IP address of the Hetzner Load Balancer for K8s API server (port 6443) |
| <a name="output_kubeconfig_command"></a> [kubeconfig\_command](#output\_kubeconfig\_command) | Command to fetch kubeconfig from a control plane node and configure access via Load Balancer IP |
| <a name="output_omni_server"></a> [omni\_server](#output\_omni\_server) | Sidero Omni Management Server details (null if enable\_omni = false) |
| <a name="output_ssh_private_key"></a> [ssh\_private\_key](#output\_ssh\_private\_key) | Auto-generated private SSH key (if no external public key was provided) |
| <a name="output_talosconfig_command"></a> [talosconfig\_command](#output\_talosconfig\_command) | Command to generate and fetch talosctl configuration when using Talos Linux distribution |
<!-- END_TF_DOCS -->
