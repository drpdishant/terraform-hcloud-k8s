# HA k3s Server Control Plane on Hetzner Cloud

Production-ready Terraform configuration to deploy a High Availability (HA) ready k3s control plane on Hetzner Cloud (`hcloud`).

## Features

- **Initial 1-Instance HA Setup**: Starts with 1 control plane node (`server_count = 1`), reducing initial compute cost while remaining fully HA-ready.
- **Zero Data Loss Rolling Updates**: Control plane nodes are configured with `lifecycle { create_before_destroy = true }`. When upgrading k3s version, server type, or cloud-init image, Terraform creates a new control plane server, attaches it to the Load Balancer, and then destroys the old instance.
- **Persistent HA Datastore**: State (etcd keys & cluster metadata) is stored in a dedicated PostgreSQL datastore backed by a persistent **Hetzner Cloud Volume** (`hcloud_volume`). State survives node destructions and rolling updates.
- **Hetzner Cloud Load Balancer**: Serves as a single, resilient entry point (`https://<LB_IP>:6443`) for `kubectl` and node joins.
- **Isolated Private Network**: Internal node-to-node communication runs over a dedicated Hetzner Cloud Private Network and Firewall.

## Architecture Diagram

```mermaid
flowchart TD
    subgraph External["External Network (Public Internet)"]
        Client["kubectl / CI/CD Client"]
    end

    subgraph HetznerCloud["Hetzner Cloud Infrastructure (fsn1)"]
        subgraph PublicFacing["Public Load Balancer Layer"]
            LB["Hetzner Load Balancer\n(TCP 6443)"]
        end

        subgraph PrivateNet["Private Network (10.0.0.0/16) - Firewall Protected"]
            subgraph ControlPlaneLayer["Control Plane Layer (Stateless)"]
                CP1["k3s Server Node 1\n(10.0.1.x)\n[create_before_destroy]"]
                CP2["(Optional Scale Node 2/3)\n(10.0.1.y)"]
            end

            subgraph DatastoreLayer["State Persistence Layer"]
                DB["PostgreSQL Datastore\n(10.0.1.10:5432)"]
            end
        end

        subgraph StorageLayer["Persistent Storage"]
            VOL[("Hetzner Cloud Volume\n(10GB ext4 /var/lib/postgresql)")]
        end
    end

    Client -->|HTTPS 6443| LB
    LB -->|Internal Traffic 6443| CP1
    LB -.->|Internal Traffic 6443| CP2

    CP1 -->|kine / PostgreSQL Driver| DB
    CP2 -.->|kine / PostgreSQL Driver| DB

    DB -->|Mount Volume| VOL
```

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
hcloud_token = "your-hetzner-cloud-api-token"
location     = "fsn1"
server_count = 1
```

### 3. Deploy

Initialize and apply the Terraform configuration:

```bash
terraform init
terraform plan
terraform apply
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

## Upgrades & Rolling Updates

To perform a zero-downtime rolling update (e.g., upgrading k3s version or changing instance type):

1. Update `k3s_version` or `server_type` in `terraform.tfvars`:
   ```hcl
   k3s_version = "v1.30.3+k3s1"
   ```
2. Run `terraform apply`:
   - Terraform will create the new control plane server instance **before** destroying the old one (`create_before_destroy`).
   - The new instance connects to the PostgreSQL datastore, restores the full cluster state, and passes API health checks via the Load Balancer.
   - Terraform then safely terminates the old instance.

## Scaling Control Plane Nodes

To scale the control plane from 1 instance to 3 instances for compute redundancy:

```hcl
server_count = 3
```

Run `terraform apply`. All nodes will join the HA datastore and load-balance API requests seamlessly.
