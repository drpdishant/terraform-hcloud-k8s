# HA k3s Server Control Plane on Hetzner Cloud

Production-ready Terraform configuration to deploy a High Availability (HA) ready k3s control plane on Hetzner Cloud (`hcloud`).

## Features

- **Flexible Datastore Options**: When `server_count = 1`, choose between **Embedded SQLite** (`datastore_mode = "embedded"`, default) backed by a dedicated persistent **Hetzner Cloud Volume** (`/var/lib/rancher/k3s`) or **External PostgreSQL** (`datastore_mode = "external"`) for external state persistence. When `server_count > 1`, an external PostgreSQL datastore is automatically provisioned for High Availability.
- **Zero Data Loss Rolling Updates & Recreations**: Control plane state survives server upgrades, replacements, and node destructions thanks to persistent volume mounting (`/var/lib/rancher/k3s` or external PostgreSQL volume) combined with `lifecycle { create_before_destroy = true }`.
- **Automatic Join Command & Go-Task Integration**: Automatically prints cluster bootstrap tokens, raw `k3s-agent` join commands, and `go-task` commands (`K3S_SERVER=... K3S_TOKEN=... task incus:k3s-agent-up`) upon deployment via `null_resource` and sensitive output variables.
- **Hetzner Cloud Load Balancer**: Serves as a single, resilient entry point (`https://<LB_IP>:6443`) for `kubectl` and node joins.
- **Isolated Private Network**: Internal node-to-node communication runs over a dedicated Hetzner Cloud Private Network and Firewall.

## Architecture Diagram

```mermaid
---
config:
  layout: elk
---
flowchart TD
    subgraph External["External Network (Public Internet)"]
        Client["kubectl / CI/CD / Incus Worker"]
    end

    subgraph HetznerCloud["Hetzner Cloud Infrastructure (fsn1/nbg1)"]
        subgraph PublicFacing["Public Load Balancer Layer"]
            LB["Hetzner Load Balancer\n(TCP 6443)"]
        end

        subgraph PrivateNet["Private Network (10.0.0.0/16) - Firewall Protected"]
            subgraph ControlPlaneLayer["Control Plane Layer"]
                CP1["k3s Server Node 1\n(10.0.1.x)\n[create_before_destroy]"]
                CP2["(Optional Scale Node 2/3)\n(10.0.1.y)"]
            end

            subgraph DatastoreLayer["State Persistence Layer (Optional for HA)"]
                DB["PostgreSQL Datastore\n(10.0.1.10:5432)\n[When datastore_mode=external or server_count > 1]"]
            end
        end

        subgraph StorageLayer["Persistent Hetzner Volumes"]
            VOL_EMBED["Embedded k3s Data Volume\n(10GB ext4 /var/lib/rancher/k3s)\n[When datastore_mode=embedded]"]
            VOL_DB["PostgreSQL Volume\n(10GB ext4 /var/lib/postgresql)\n[When datastore_mode=external]"]
        end
    end

    Client -->|HTTPS 6443| LB
    LB -->|Internal Traffic 6443| CP1
    LB -.->|Internal Traffic 6443| CP2

    CP1 -.->|Embedded SQLite State| VOL_EMBED
    CP1 -->|kine / PostgreSQL Driver| DB
    CP2 -.->|kine / PostgreSQL Driver| DB

    DB -->|Mount Volume| VOL_DB
```

## Datastore Modes

| Datastore Mode | Minimum `server_count` | Description | State Persistence |
| :--- | :--- | :--- | :--- |
| `embedded` **(Default)** | 1 | Single-node k3s with embedded SQLite database. | Persistent 10GB Hetzner Volume mounted at `/var/lib/rancher/k3s`. |
| `external` | 1 (Scalable to 3+) | Dedicated external PostgreSQL database instance. | Persistent 10GB Hetzner Volume mounted at `/var/lib/postgresql`. |

When `server_count > 1`, `use_external_datastore` is automatically enforced to ensure multi-node High Availability.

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
server_count   = 1
datastore_mode = "embedded" # "embedded" (default) or "external"
```

### 3. Deploy

Initialize and apply the Terraform configuration:

```bash
terraform init
terraform plan
terraform apply
```

Upon successful deployment, Terraform prints a summary block with cluster join information:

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

### 4. Accessing the Cluster

After `terraform apply` completes:

1. Obtain your kubeconfig using the command output by Terraform:
   ```bash
   eval $(terraform output -raw kubeconfig_command)
   ```
2. Export your kubeconfig path:
   ```bash
   export KUBECONFIG=~/.kube/config-k3s-hetzner
   kubectl get nodes
   ```

### 5. Joining Worker (Agent) Nodes

#### Standard Agent Join Command
Retrieve and execute the raw `k3s-agent` join script:
```bash
eval $(terraform output -raw k3s_agent_join_command)
```

#### Go-Task / Incus Agent Join Command
For `go-task` users launching worker nodes with Incus:
```bash
eval $(terraform output -raw k3s_agent_task_command)
```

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
   - Add keys such as `server_count`, `datastore_mode`, `location`, `server_type`, or `k3s_version` as Terraform variables.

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


## Upgrades & Rolling Updates

To perform a zero-downtime rolling update (e.g., upgrading k3s version or changing instance type):

1. Update `k3s_version` or `server_type` in `terraform.tfvars`:
   ```hcl
   k3s_version = "v1.30.3+k3s1"
   ```
2. Run `terraform apply`:
   - Terraform creates the new control plane server instance **before** destroying the old one (`create_before_destroy`).
   - When using embedded SQLite, state is preserved on the dedicated persistent volume (`/var/lib/rancher/k3s`).
   - When using external PostgreSQL, the new instance connects to the PostgreSQL datastore, restores full cluster state, and passes API health checks via the Load Balancer.
   - Terraform then safely terminates the old instance.

## Scaling Control Plane Nodes

To scale the control plane from 1 instance to 3 instances for compute redundancy:

```hcl
server_count   = 3
datastore_mode = "external" # External datastore automatically enforced when server_count > 1
```

Run `terraform apply`. All nodes will join the HA datastore and load-balance API requests seamlessly.
