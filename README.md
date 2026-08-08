# HA Kubernetes Server Control Plane on Hetzner Cloud

Production-ready Terraform configuration to deploy a High Availability (HA) ready Kubernetes control plane on Hetzner Cloud (`hcloud`), supporting both **K3s** and **RKE2** distributions.

## Features

- **Kubernetes Distribution Choice**: Choose between **K3s** (`k8s_distro = "k3s"`, default) and **RKE2** (`k8s_distro = "rke2"`). Network ports, cloud-init templates, and join/task output commands dynamically adapt to the selected distribution.
- **Flexible Datastore Options**: When `server_count = 1`, choose between **Embedded Datastore** (`datastore_mode = "embedded"`, default) backed by a dedicated persistent **Hetzner Cloud Volume** (`/var/lib/rancher`) or **External PostgreSQL** (`datastore_mode = "external"`) for external state persistence. When `server_count > 1`, an external PostgreSQL datastore is automatically provisioned for High Availability.
- **Zero Data Loss Rolling Updates & Recreations**: Control plane state survives server upgrades, replacements, and node destructions thanks to persistent volume mounting (`/var/lib/rancher` or external PostgreSQL volume) combined with `lifecycle { create_before_destroy = true }`.
- **Automatic Join Command & Go-Task Integration**: Automatically prints cluster bootstrap tokens, raw agent join commands, and `go-task` commands (`K3S_SERVER=...` / `RKE2_SERVER=... task incus:<distro>-agent-up`) upon deployment via `null_resource` and sensitive output variables.
- **Hetzner Cloud Load Balancer**: Serves as a single, resilient entry point for `kubectl` (port 6443) and node join registration (port 6443 for k3s, port 9345 for RKE2 supervisor).
- **Isolated Private Network**: Internal node-to-node communication runs over a dedicated Hetzner Cloud Private Network and Firewall.

## Architecture Diagram

[![](https://mermaid.ink/img/pako:eNqFVdtu4jAQ_RXLT0UCghNujbSVFuhuK9GWFaiVtkHIJANEGJt1nLa09N93EnPtNTwQ2zNnzpmL80JDFQH1aalUCmSo5CSe-oEkRPCVSo1PQMwDmR9OhHoMZ1wbMuhkFoQk6Xiq-XJGzp8MaMnFfUC3r-QazKPSc3LSS8ciDsmlzA7AFAI6tO7Z0xYxSIN-83QMoRHEIe1Lp93B_0sZpgm5QwzQOx-QUSDfRL8A8yxBt4VKI0TaLEm-RpSJ5onRaWhSDeRkkkjmyPGUHfPYgVm2v3gYyymCbch3FY9IiwsuQ0Tu8tUBpe3TbR0EP3IIAnkyaPdIvVr1jsMeyDlmoeMHbgBzmHGwi31GWaWc_xxWL5AS-RVreORCoJcymESI3nHbAbeVNFqJHhKDXAbib_ZIvvmJuLxWPZYVyktIH_QDirzG1iEsU5czYuWnAi7uQw1IdzSGidIwigCzr1bDTyBdhDy5WZpYZU3TD7kAi-s6XuEAelV4B_AmeUc6O9xg1TH-VmTfZCnsgU7ixABWxQol-9jIllz8LHzIs5PVtqcSM9XQ_9Pdwx8wZBW_VvXcPAV3M5Ak2hqNFijoB2wnA-MkeQJHoUqlIWeEDT8W912b9BGdT3cad-rMdibIrRLpApJ38Lc33dH5Veu8k43sYgxRBBHJSpsp23hZbb9bBJlXifPAtSPisaOxp2egHbT-XOsGcvhh4LfZ_DLc0tol_8S3mR2-n6032bPXDSmVztYXg0Gvn4_kGkfXHndb-ZG9qrBSA80nExx_a4X9vzcrf2Xn7uL1mDXd5Rj1xtiIeTuu92U4MEfreYyD6JDDhsM7APQaG3Fr6Vrgr02tccfKusq7zSZ7vSlEIGmRTnUcUR_vSCjSBegFz5b0JXMOqJkB1ob6-BpxPQ9oIF_RZ8nlX6UWWzet0umM-hMuElylS6wQdGKObbrY7WosBF7TGQvq15o5BvVf6BP13bpXrnk195Q1GhXWrJzWinRF_ZLnumVWbTDG6pVmwz2tvhbpcx6Wlb1K3WVNxirNJvPcZqNIIYqxKa7sBy3_rr3-Byz6IXs?type=png)](https://mermaid.live/edit#pako:eNqFVdtu4jAQ_RXLT0UqBCfcGmkrLdDdVqItK1ArbYOQSQaIMDbrOG1p6b_vJObeW3ggtmfOnDMX55WGKgLq02KxGMhQyXE88QNJiOBLlRqfgJgFMj8cC_UUTrk2pN_OLAhJ0tFE88WUXDwb0JKLh4BuXskNmCelZ-Skm45EHJIrmR2AKQR0YN2zpyVikAb9ZukIQiOIQ1pXTquN_1cyTBNyjxigtz4go0AeRb8E8yJBt4RKI0RaL0m-RpSx5onRaWhSDeRknEjmyNGEHfLYglm2v3gYywmCrcl3FI9IkwsuQ0Tu8OUepc3Tae4FP3AIAnnSb3VJrVLxDsPuyTlkoeNHbgBzmHGwi11GWbmU_xxWK5Ai-RVreOJCoJcymESI3nHbAreUNFqJLhKDXAbir_dIvvmJuLxWXZYVyktID_QjirzB1iEsU5czYqXnAi4eQg1IdziCsdIwjACzr5aDTyBdhDy5XZhYZU3TC7kAi-s6XmEPell4B3CUvAOdbW6w6hh_I7JnshR2QSdxYgCrYoWSXWxkSy5_Fj7k2c5q21WJmWjo_ens4PcYsrJfrXhunoL7KUgSbYyGcxT0AzaTgXGSPIHDUKXSkHPCBh-L-65NeojOJ1uNW3VmMxPkTol0Dsk7-LvbzvDiunnRzkZ2PoIogohkpc2Urb2stt9NgswrxHnk2hHxyNHY01PQDlp_rnUNOfgw8HE2vwy3sHbJP_FtZgfvZ-soe_a6IcXi-eqy3-_28pFc4eja404zP7JXFVaqr_l4jONvrbD_d2alr-zcbbwus6bbHKPeGBsxb8fVrgx75mg9i3EQHbLfcHgHgF5hI24sXQv8tak1bltZ13m32WSv1oUIJD2lEx1H1Mc7Ek7pHPScZ0v6mjkH1EwBa0N9fI24ngU0kG_os-Dyr1LzjZtW6WRK_TEXCa7SBVYI2jHHNp1vdzUWAq_pjAX13XqOQf1X-oyrmleqelX3jNXrZdYon1VP6ZL6RVbByarUWa3MKl6VlevVt1P6ksdlJa9cc1mDsXKjwTy3gYAQxdgV1_aLln_Y3v4DRq0hnw)


## Datastore Modes

| Datastore Mode | Minimum `server_count` | Description | State Persistence |
| :--- | :--- | :--- | :--- |
| `embedded` **(Default)** | 1 | Single-node Kubernetes with embedded datastore (SQLite/etcd). | Persistent 10GB Hetzner Volume mounted at `/var/lib/rancher`. |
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
k8s_distro     = "k3s"      # "k3s" (default) or "rke2"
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

#### RKE2 Output Example (`k8s_distro = "rke2"`):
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

1. Obtain your kubeconfig using the command output by Terraform:
   ```bash
   eval $(terraform output -raw kubeconfig_command)
   ```
2. Export your kubeconfig path (`config-k3s-hetzner` or `config-rke2-hetzner` depending on `k8s_distro`):
   ```bash
   export KUBECONFIG=~/.kube/config-k3s-hetzner
   kubectl get nodes
   ```

### 5. Joining Worker (Agent) Nodes

#### Standard Agent Join Command
Retrieve and execute the raw agent join script:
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
   - Add keys such as `k8s_distro`, `server_count`, `datastore_mode`, `location`, `server_type`, or `k3s_version` as Terraform variables.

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

To perform a zero-downtime rolling update (e.g., upgrading Kubernetes version or changing instance type):

1. Update `k3s_version` or `server_type` in `terraform.tfvars`:
   ```hcl
   k3s_version = "v1.30.3+k3s1"
   ```
2. Run `terraform apply`:
   - Terraform creates the new control plane server instance **before** destroying the old one (`create_before_destroy`).
   - When using embedded datastore, state is preserved on the dedicated persistent volume (`/var/lib/rancher`).
   - When using external PostgreSQL, the new instance connects to the PostgreSQL datastore, restores full cluster state, and passes API health checks via the Load Balancer.
   - Terraform then safely terminates the old instance.

## Scaling Control Plane Nodes

To scale the control plane from 1 instance to 3 instances for compute redundancy:

```hcl
server_count   = 3
datastore_mode = "external" # External datastore automatically enforced when server_count > 1
```

Run `terraform apply`. All nodes will join the HA datastore and load-balance API requests seamlessly.
