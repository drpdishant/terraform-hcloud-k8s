# HA Kubernetes Server Control Plane on Hetzner Cloud

Production-ready Terraform configuration to deploy a High Availability (HA) ready Kubernetes control plane on Hetzner Cloud (`hcloud`), supporting both **K3s** and **RKE2** distributions.

## Features

- **Kubernetes Distribution Choice**: Choose between **K3s** (`k8s_distro = "k3s"`, default) and **RKE2** (`k8s_distro = "rke2"`). Network ports, cloud-init templates, and join/task output commands dynamically adapt to the selected distribution.
- **Strict RKE2 Production HA Enforcement**: RKE2 is an enterprise distribution intended exclusively for HA production use. Terraform enforces `server_count >= 3` when `k8s_distro = "rke2"` to guarantee etcd quorum. For single-node development (`server_count = 1`), use `k8s_distro = "k3s"`.
- **Static IP & etcd State Persistence**: When `server_count = 1` and `datastore_mode = "embedded"` (K3s), static private IP `10.0.1.10` is enforced. This guarantees that `etcd`/SQLite peer URLs stored on `/var/lib/rancher` match the replacement server IP 100% across server instance recreations and updates.
- **Automated Private Network & SAN Binding**: Server cloud-init auto-detects node private IPs (`10.0.1.X`) and node public IPs, setting `node-ip` and `tls-san` so Hetzner Load Balancer TCP health checks and `kubectl` connections pass without `EOF` or TLS errors.
- **Pre-Configured CLI & CRI Environment**: Cloud-init provisions `/etc/profile.d/k8s.sh` and `/etc/crictl.yaml` on control plane nodes. `$PATH` (`/var/lib/rancher/<distro>/bin`), `$KUBECONFIG`, and CRI runtime endpoints (`unix:///run/k8s/containerd/containerd.sock` for RKE2 or `unix:///run/k3s/containerd/containerd.sock` for K3s) work out-of-the-box.
- **Flexible Datastore Options**: When `server_count = 1`, choose between **Embedded Datastore** (`datastore_mode = "embedded"`, default) backed by a dedicated persistent **Hetzner Cloud Volume** (`/var/lib/rancher`) or **External PostgreSQL** (`datastore_mode = "external"`) for external state persistence. When `server_count > 1`, an external PostgreSQL datastore is automatically provisioned for High Availability.
- **Automatic Join Command & Go-Task Integration**: Automatically prints cluster bootstrap tokens, raw agent join commands, and `go-task` commands (`K3S_SERVER=...` / `RKE2_SERVER=... task incus:<distro>-agent-up`) upon deployment via `null_resource` and sensitive output variables.
- **Hetzner Cloud Load Balancer**: Serves as a single, resilient entry point for `kubectl` (port 6443) and node join registration (port 6443 for K3s, supervisor port 9345 for RKE2).
- **Isolated Private Network**: Internal node-to-node communication runs over a dedicated Hetzner Cloud Private Network and Firewall.

## Architecture Diagrams

### Scenario 1: Single-Node K3s with Embedded Datastore (`k8s_distro = "k3s"`, `server_count = 1`, `datastore_mode = "embedded"`)

```mermaid
flowchart TD
    subgraph Public_Internet["🌐 Public Internet & External Clients"]
        Client["💻 kubectl / Client"]
        Agents["🖥️ Worker Agent Nodes (Incus / External)"]
    end

    subgraph Hetzner_Cloud["☁️ Hetzner Cloud Infrastructure (nbg1)"]
        subgraph Load_Balancer_Layer["⚖️ Load Balancer Layer"]
            LB["Hetzner Load Balancer\n(Public IP: 46.X.X.X)\n• K8s API Port 6443"]
        end

        subgraph Private_Network["🔒 Hetzner Private Network (10.0.0.0/16)"]
            FW["🔥 Hetzner Firewall\n• Allow 22, 6443\n• Private CIDR 10.0.0.0/16"]

            subgraph Control_Plane["Control Plane Node (Static IP: 10.0.1.10)"]
                CP1["k8s-ha-cp-1\n(cx23 - Ubuntu 24.04)\n• K3s Server API (6443)\n• CNI: WireGuard / Flannel\n• node-ip: 10.0.1.10"]
            end
        end

        subgraph Persistent_Storage["💾 Storage Layer"]
            VOL1[("Hetzner Cloud Volume\n(10GB ext4)\nMounted at /var/lib/rancher\nSQLite Datastore (state.db)")]
        end
    end

    Client -->|HTTPS :6443| LB
    Agents -->|Join & API :6443| LB
    LB -->|TCP Private Forward :6443| CP1
    CP1 <-->|Read/Write State| VOL1
    FW -.- Private_Network
```

---

### Scenario 2: Multi-Node RKE2 High Availability Production Cluster with Embedded etcd (`k8s_distro = "rke2"`, `server_count = 3+`, `datastore_mode = "embedded"`)

```mermaid
flowchart TD
    subgraph Public_Internet["🌐 Public Internet & External Clients"]
        Client["💻 kubectl / Client"]
        Agents["🖥️ RKE2 Worker Agent Nodes"]
    end

    subgraph Hetzner_Cloud["☁️ Hetzner Cloud Infrastructure (nbg1)"]
        subgraph Load_Balancer_Layer["⚖️ Load Balancer Layer"]
            LB["Hetzner Load Balancer\n(Public IP: 46.X.X.X)\n• K8s API Port 6443\n• RKE2 Supervisor Port 9345"]
        end

        subgraph Private_Network["🔒 Hetzner Private Network (10.0.0.0/16)"]
            FW["🔥 Hetzner Firewall\n• Allow 22, 6443, 9345\n• Private CIDR 10.0.0.0/16"]

            subgraph HA_Etcd_Cluster["HA Embedded etcd Control Plane Cluster (Quorum: 2/3)"]
                CP1["k8s-ha-cp-1 (Primary / Leader)\n(cx23 - 10.0.1.10)\n• RKE2 Server & API\n• etcd Member 1 (2380)"]
                CP2["k8s-ha-cp-2 (Secondary)\n(cx23 - 10.0.1.11)\n• RKE2 Server & API\n• etcd Member 2 (2380)"]
                CP3["k8s-ha-cp-3 (Tertiary)\n(cx23 - 10.0.1.12)\n• RKE2 Server & API\n• etcd Member 3 (2380)"]
            end
        end

        subgraph Persistent_Storage["💾 Dedicated Storage Layer"]
            VOL1[("Volume 1 (10GB)\n/var/lib/rancher")]
            VOL2[("Volume 2 (10GB)\n/var/lib/rancher")]
            VOL3[("Volume 3 (10GB)\n/var/lib/rancher")]
        end
    end

    Client -->|HTTPS :6443| LB
    Agents -->|Supervisor Join :9345| LB
    Agents -->|Kubernetes API :6443| LB

    LB -->|TCP :6443 / :9345| CP1
    LB -->|TCP :6443 / :9345| CP2
    LB -->|TCP :6443 / :9345| CP3

    CP1 <==>|etcd Peer Sync :2380| CP2
    CP2 <==>|etcd Peer Sync :2380| CP3
    CP3 <==>|etcd Peer Sync :2380| CP1

    CP1 <--> VOL1
    CP2 <--> VOL2
    CP3 <--> VOL3

    FW -.- Private_Network
```

---

### Scenario 3: High Availability Control Plane with External PostgreSQL Datastore (`datastore_mode = "external"`, `server_count = 1+`)

```mermaid
flowchart TD
    subgraph Public_Internet["🌐 Public Internet & External Clients"]
        Client["💻 kubectl / Client"]
        Agents["🖥️ Worker Agent Nodes"]
    end

    subgraph Hetzner_Cloud["☁️ Hetzner Cloud Infrastructure (nbg1)"]
        subgraph Load_Balancer_Layer["⚖️ Load Balancer Layer"]
            LB["Hetzner Load Balancer\n(Public IP: 46.X.X.X)\n• K8s API Port 6443"]
        end

        subgraph Private_Network["🔒 Hetzner Private Network (10.0.0.0/16)"]
            FW["🔥 Hetzner Firewall"]

            subgraph Stateless_Control_Plane["Stateless Control Plane Servers"]
                CP1["k8s-ha-cp-1\n(Dynamic IP)\nK3s/RKE2 Server"]
                CP2["k8s-ha-cp-2\n(Dynamic IP)\nK3s/RKE2 Server"]
                CP3["k8s-ha-cp-3\n(Dynamic IP)\nK3s/RKE2 Server"]
            end

            subgraph Datastore_Node["Dedicated HA Datastore Node"]
                DB["k8s-ha-db-1\n(cx23 - Private IP)\n• PostgreSQL 16 Server (Port 5432)\n• Database: k8s | User: k8s"]
            end
        end

        subgraph Persistent_Storage["💾 Storage Layer"]
            DB_VOL[("Hetzner Cloud Volume (10GB)\nMounted at /var/lib/postgresql\nPGDATA Directory")]
        end
    end

    Client -->|HTTPS :6443| LB
    Agents -->|API :6443| LB

    LB -->|TCP :6443| CP1
    LB -->|TCP :6443| CP2
    LB -->|TCP :6443| CP3

    CP1 -->|PostgreSQL :5432| DB
    CP2 -->|PostgreSQL :5432| DB
    CP3 -->|PostgreSQL :5432| DB

    DB <-->|Read/Write State| DB_VOL
    FW -.- Private_Network
```

## Datastore Modes

| Datastore Mode | Minimum `server_count` | Description | State Persistence & IP Behavior |
| :--- | :--- | :--- | :--- |
| `embedded` **(Default for K3s)** | 1 (K3s)<br>**3 (RKE2 Enforced)** | Kubernetes control plane with embedded datastore (SQLite for K3s, HA etcd for RKE2/K3s). | Persistent 10GB Hetzner Volume mounted at `/var/lib/rancher`. Enforces static private IP (`10.0.1.10`) for single-node K3s. RKE2 enforces `server_count >= 3` for etcd HA quorum. |
| `external` | 1 (Scalable to 3+) | Dedicated external PostgreSQL database instance. | Persistent 10GB Hetzner Volume mounted at `/var/lib/postgresql`. Control plane servers use dynamic IPs. |

> [!IMPORTANT]  
> **RKE2 Production HA Enforcement**:  
> RKE2 (`k8s_distro = "rke2"`) is an enterprise distribution intended exclusively for HA production use and **enforces `server_count >= 3`**. For single-node development or lightweight clusters (`server_count = 1`), use `k8s_distro = "k3s"`.

## Quick Start

### 1. Prerequisites

- [Terraform](https://www.terraform.io/) >= 1.5.0 installed.
- Hetzner Cloud Account and an API Token with read & write permissions.

### 2. Configuration

Copy the example variables file and configure your Hetzner Cloud token:

```bash
cp terraform.tfvars.example terraform.tfvars
```

Edit `terraform.tfvars`:

```hcl
hcloud_token   = "your-hetzner-cloud-api-token"
location       = "nbg1"
k8s_distro     = "k3s"      # "k3s" (default) or "rke2"
server_count   = 1          # K3s: 1+, RKE2: 3+ (enforced for HA etcd)
datastore_mode = "embedded" # "embedded" (default) or "external"
```

### 3. Deploy

Initialize and apply the Terraform configuration:

```bash
terraform init
terraform plan
terraform apply
```

Upon successful deployment, Terraform prints a summary block with cluster join information tailored to your selected distribution:

#### K3s Output Example (`k8s_distro = "k3s"`):
```text
==========================================================================
  K3S CLUSTER JOIN & AGENT INFORMATION
==========================================================================
  Bootstrap / Cluster Join Token:
  <cluster_token>

  Full K3s Agent Join Command:
  curl -sfL https://get.k3s.io | K3S_URL=https://<LB_IP>:6443 K3S_TOKEN=<TOKEN> sh -s - agent

  Go-Task Incus K3s Agent Up Command:
  K3S_SERVER=https://<LB_IP>:6443 K3S_TOKEN=<TOKEN> task incus:k3s-agent-up
==========================================================================
```

#### RKE2 Output Example (`k8s_distro = "rke2"`, `server_count = 3`):
```text
==========================================================================
  RKE2 CLUSTER JOIN & AGENT INFORMATION
==========================================================================
  Bootstrap / Cluster Join Token:
  <cluster_token>

  Full RKE2 Agent Join Command:
  curl -sfL https://get.rke2.io | RKE2_URL=https://<LB_IP>:9345 RKE2_TOKEN=<TOKEN> sh -s - agent

  Go-Task Incus RKE2 Agent Up Command:
  RKE2_SERVER=https://<LB_IP>:9345 RKE2_TOKEN=<TOKEN> task incus:rke2-agent-up
==========================================================================
```

### 4. Accessing the Cluster

After `terraform apply` completes:

1. **Local Access via `kubectl`**:
   Obtain your kubeconfig using the command output by Terraform:
   ```bash
   eval $(terraform output -raw kubeconfig_command)
   export KUBECONFIG=~/.kube/config-${k8s_distro}-hetzner
   kubectl get nodes
   ```

2. **On-Node Access via SSH**:
   SSH into any control plane server node (`root@<SERVER_PUBLIC_IP>`). Binary paths (`kubectl`, `crictl`, `ctr`), `$KUBECONFIG`, and `/etc/crictl.yaml` socket configuration are pre-set automatically via `/etc/profile.d/k8s.sh`:
   ```bash
   crictl ps
   kubectl get nodes
   ```

### 5. Joining Worker (Agent) Nodes

- **K3s Agent Join**: Agents join using API port 6443 (`K3S_URL=https://<LB_IP>:6443`).
- **RKE2 Agent Join**: Per official RKE2 specifications, node registration connects via supervisor port 9345 (`RKE2_URL=https://<LB_IP>:9345`), while Kubernetes API traffic uses port 6443.

#### Standard Agent Join Command
Retrieve and execute the raw agent join script:
```bash
eval $(terraform output -raw agent_join_command)
```

#### Go-Task / Incus Agent Join Command
For `go-task` users launching worker nodes with Incus:
```bash
eval $(terraform output -raw agent_task_command)
```

## Upgrades & Server Replacements

### Server Replacement Behavior Matrix

| Mode & Distro | Minimum `server_count` | `use_static_ip` | Replacement Behavior & Downtime Side-Effect |
| :--- | :---: | :---: | :--- |
| **K3s Single-Node Embedded** | 1 | `true` (`10.0.1.10`) | Destroy-before-create releases static IP `10.0.1.10`, then creates replacement server with `10.0.1.10`. etcd/SQLite peer URL matches 100%. State on `/var/lib/rancher` preserved. *(Brief temporary API downtime during swap)*. |
| **RKE2 Production HA (Embedded etcd)** | **3 (Enforced)** | `false` | etcd quorum (2/3) maintained across rolling replacements. Seamless zero-downtime rollouts with 1-node fault tolerance. |
| **External Datastore Mode** | 1 (HA 3+) | `false` | Dynamic IPs assigned. etcd offloaded to external PostgreSQL. Enables zero-downtime rolling updates. |

## Configuring with HCP Terraform (Terraform Cloud)

You can manage this infrastructure remotely using **HCP Terraform** (formerly Terraform Cloud) using either CLI-driven, VCS-driven, or API-driven workflows.

### Step 1: Create an HCP Terraform Workspace
1. Sign in to [HCP Terraform](https://app.terraform.io/).
2. Create or select an **Organization** (e.g. `your-organization`).
3. Create a new **Workspace**:
   - Choose **CLI-driven** (runs via local CLI connected to HCP backend) or **VCS-driven** (connects directly to your GitLab repository `lab-li/lab-infra`).
   - Name your workspace (e.g. `lab-infra`).

### Step 2: Configure Workspace Variables
In HCP Terraform, navigate to your workspace **Variables** tab:

1. **Environment Variables**:
   - Add `TF_VAR_hcloud_token` (or `HCLOUD_TOKEN`) with your Hetzner Cloud API token.
   - Mark the variable as **Sensitive**.

2. **Terraform Variables** (Optional Overrides):
   - Add keys such as `k8s_distro`, `server_count`, `datastore_mode`, `location`, `server_type`, or `k8s_version` as Terraform variables.

### Step 3: Enable the `cloud` Block in `providers.tf`
Uncomment and edit the `cloud` block in [`providers.tf`](file:///home/dishantpandya/Projects/lab-infra/providers.tf):

```hcl
terraform {
  required_version = ">= 1.5.0"

  cloud {
    organization = "your-hcp-organization"

    workspaces {
      name = "lab-infra"
    }
  }
  ...
}
```

### Step 4: Authenticate & Deploy

#### CLI-Driven Workflow:
1. Log in to HCP Terraform from your local terminal:
   ```bash
   terraform login
   ```
2. Re-initialize Terraform to migrate state to HCP Terraform:
   ```bash
   terraform init
   ```
3. Run remote speculative plan or apply:
   ```bash
   terraform plan
   terraform apply
   ```

#### VCS-Driven Workflow (GitLab Integration):
1. Connect your workspace to the GitLab repository (`lab-li/lab-infra`).
2. Any `git push` or Merge Request to `main` branch will automatically trigger `terraform plan` and `terraform apply` directly inside HCP Terraform runners.


## Scaling Control Plane Nodes

To scale the control plane from 1 instance to 3 instances for compute redundancy:

```hcl
server_count   = 3
datastore_mode = "external" # External datastore automatically enforced when server_count > 1
```

Run `terraform apply`. All nodes will join the HA datastore and load-balance API requests seamlessly.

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

No modules.

## Resources

| Name | Type |
| ---- | ---- |
| [hcloud_firewall.k8s_fw](https://registry.terraform.io/providers/hetznercloud/hcloud/latest/docs/resources/firewall) | resource |
| [hcloud_load_balancer.k8s_lb](https://registry.terraform.io/providers/hetznercloud/hcloud/latest/docs/resources/load_balancer) | resource |
| [hcloud_load_balancer_network.k8s_lb_net](https://registry.terraform.io/providers/hetznercloud/hcloud/latest/docs/resources/load_balancer_network) | resource |
| [hcloud_load_balancer_service.k8s_lb_api](https://registry.terraform.io/providers/hetznercloud/hcloud/latest/docs/resources/load_balancer_service) | resource |
| [hcloud_load_balancer_service.k8s_lb_rke2_supervisor](https://registry.terraform.io/providers/hetznercloud/hcloud/latest/docs/resources/load_balancer_service) | resource |
| [hcloud_load_balancer_target.k8s_lb_target](https://registry.terraform.io/providers/hetznercloud/hcloud/latest/docs/resources/load_balancer_target) | resource |
| [hcloud_network.k8s_net](https://registry.terraform.io/providers/hetznercloud/hcloud/latest/docs/resources/network) | resource |
| [hcloud_network_subnet.k8s_subnet](https://registry.terraform.io/providers/hetznercloud/hcloud/latest/docs/resources/network_subnet) | resource |
| [hcloud_server.datastore](https://registry.terraform.io/providers/hetznercloud/hcloud/latest/docs/resources/server) | resource |
| [hcloud_server.k8s_server](https://registry.terraform.io/providers/hetznercloud/hcloud/latest/docs/resources/server) | resource |
| [hcloud_ssh_key.main](https://registry.terraform.io/providers/hetznercloud/hcloud/latest/docs/resources/ssh_key) | resource |
| [hcloud_volume.datastore_vol](https://registry.terraform.io/providers/hetznercloud/hcloud/latest/docs/resources/volume) | resource |
| [hcloud_volume.k8s_data_vol](https://registry.terraform.io/providers/hetznercloud/hcloud/latest/docs/resources/volume) | resource |
| [hcloud_volume_attachment.datastore_vol_attach](https://registry.terraform.io/providers/hetznercloud/hcloud/latest/docs/resources/volume_attachment) | resource |
| [hcloud_volume_attachment.k8s_data_vol_attach](https://registry.terraform.io/providers/hetznercloud/hcloud/latest/docs/resources/volume_attachment) | resource |
| [null_resource.k8s_join_info](https://registry.terraform.io/providers/hashicorp/null/latest/docs/resources/resource) | resource |
| [null_resource.rke2_ha_check](https://registry.terraform.io/providers/hashicorp/null/latest/docs/resources/resource) | resource |
| [random_id.cluster_id](https://registry.terraform.io/providers/hashicorp/random/latest/docs/resources/id) | resource |
| [random_id.datastore_id](https://registry.terraform.io/providers/hashicorp/random/latest/docs/resources/id) | resource |
| [random_id.server_id](https://registry.terraform.io/providers/hashicorp/random/latest/docs/resources/id) | resource |
| [random_password.cluster_token](https://registry.terraform.io/providers/hashicorp/random/latest/docs/resources/password) | resource |
| [random_password.db_password](https://registry.terraform.io/providers/hashicorp/random/latest/docs/resources/password) | resource |
| [tls_private_key.cluster_ssh](https://registry.terraform.io/providers/hashicorp/tls/latest/docs/resources/private_key) | resource |

## Inputs

| Name | Description | Type | Default | Required |
| ---- | ----------- | ---- | ------- | :------: |
| <a name="input_cluster_name"></a> [cluster\_name](#input\_cluster\_name) | Name prefix for all resources created in Hetzner Cloud | `string` | `"k8s-ha"` | no |
| <a name="input_cluster_token"></a> [cluster\_token](#input\_cluster\_token) | Custom secret token used for Kubernetes node joining. If empty, a random token is generated. | `string` | `""` | no |
| <a name="input_datastore_mode"></a> [datastore\_mode](#input\_datastore\_mode) | Datastore mode when server\_count = 1 ('embedded' for SQLite/etcd, 'external' for PostgreSQL server). Always 'external' for server\_count > 1. | `string` | `"embedded"` | no |
| <a name="input_datastore_type"></a> [datastore\_type](#input\_datastore\_type) | Server type for the PostgreSQL HA datastore node | `string` | `"cx23"` | no |
| <a name="input_datastore_volume_size"></a> [datastore\_volume\_size](#input\_datastore\_volume\_size) | Size of the Hetzner Cloud Volume (in GB) for PostgreSQL state persistence | `number` | `10` | no |
| <a name="input_db_password"></a> [db\_password](#input\_db\_password) | Custom password for PostgreSQL database. If empty, a random password is generated. | `string` | `""` | no |
| <a name="input_flannel_backend"></a> [flannel\_backend](#input\_flannel\_backend) | Flannel CNI backend overlay mode (wireguard-native for NAT bypass & encryption, vxlan, or none) | `string` | `"wireguard-native"` | no |
| <a name="input_hcloud_token"></a> [hcloud\_token](#input\_hcloud\_token) | Hetzner Cloud API token | `string` | n/a | yes |
| <a name="input_k8s_data_volume_size"></a> [k8s\_data\_volume\_size](#input\_k8s\_data\_volume\_size) | Size of the Hetzner Cloud Volume (in GB) for embedded Kubernetes state persistence (/var/lib/rancher) when server\_count = 1 | `number` | `10` | no |
| <a name="input_k8s_distro"></a> [k8s\_distro](#input\_k8s\_distro) | Kubernetes server distribution ('k3s' or 'rke2') | `string` | `"k3s"` | no |
| <a name="input_k8s_version"></a> [k8s\_version](#input\_k8s\_version) | Kubernetes release tag (e.g., v1.36.2+k3s1, v1.30.3+rke2r1) or update channel (stable, latest) | `string` | `"v1.36.2+k3s1"` | no |
| <a name="input_location"></a> [location](#input\_location) | Hetzner Cloud datacenter location (e.g., nbg1, fsn1, hel1) | `string` | `"nbg1"` | no |
| <a name="input_network_cidr"></a> [network\_cidr](#input\_network\_cidr) | CIDR range for the private network | `string` | `"10.0.0.0/16"` | no |
| <a name="input_os_image"></a> [os\_image](#input\_os\_image) | Base OS image for Hetzner Cloud instances (e.g., ubuntu-24.04, debian-12, rocky-9, almalinux-9, or a custom image ID) | `string` | `"ubuntu-24.04"` | no |
| <a name="input_server_count"></a> [server\_count](#input\_server\_count) | Number of Kubernetes control plane server nodes (K3s: 1+, RKE2: 3+ for HA production etcd) | `number` | `1` | no |
| <a name="input_server_type"></a> [server\_type](#input\_server\_type) | Server type for Kubernetes control plane nodes (e.g., cx23, cpx21, cx21) | `string` | `"cx23"` | no |
| <a name="input_ssh_public_key"></a> [ssh\_public\_key](#input\_ssh\_public\_key) | Public SSH key for node access. If left empty, a keypair will be generated dynamically. | `string` | `""` | no |
| <a name="input_subnetwork_cidr"></a> [subnetwork\_cidr](#input\_subnetwork\_cidr) | CIDR range for the private subnetwork | `string` | `"10.0.1.0/24"` | no |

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
| <a name="output_ssh_private_key"></a> [ssh\_private\_key](#output\_ssh\_private\_key) | Auto-generated private SSH key (if no external public key was provided) |
<!-- END_TF_DOCS -->