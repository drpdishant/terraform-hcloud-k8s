# Onboarding Hetzner Robot GPU Servers (vLLM) onto Talos Linux

This guide covers onboarding dedicated **Hetzner Robot** GPU servers onto a **Talos Linux (`v1.14.5`)** cluster running in Hetzner Cloud, keeping general-purpose workloads on autoscaling Hetzner Cloud workers while isolating **vLLM** inference workloads on tainted bare-metal GPU nodes.

> **Using Sidero Omni (`omni_only = true`)?** See [Talos & Omni Guide — Section 3](talos-and-omni.md#3-omni-only-workflow-talos-cluster--karpenter--hetzner-robot-servers) for combining Omni-managed clusters, Karpenter autoscaling, and Robot vSwitch servers.

---

## Architecture Overview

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
    subgraph Clients["External Clients & Operators"]
        User["App Traffic / Inference Requests"]
        Admin["Admin (kubectl / talosctl)"]
    end

    subgraph HCloud["Hetzner Cloud (fsn1 / nbg1) - 10.0.1.0/24"]
        LB["Hetzner Load Balancer\n(:6443 K8s API | :50000 Talos API)"]

        subgraph CloudNet["Hetzner Private Network (10.0.0.0/16)"]
            subgraph CP_Group["Control Plane (10.0.1.2..4)"]
                CP["cp-1..3 (cx23)\n• etcd + kube-apiserver\n• Cilium Operator\n• Karpenter / Cluster Autoscaler"]
            end

            subgraph Cloud_Workers["Autoscaling General Workers (10.0.1.5+)"]
                WK_GEN["wk-general-1..N (cx23/cpx31)\n• Label: role=general (Untainted)\n• General Workloads + CoreDNS\n• API Gateway / App Calling vLLM"]
            end
        end
    end

    subgraph VSwitch_Bridge["Hetzner vSwitch (VLAN 4000 | MTU 1400)"]
        VS["hcloud_network_subnet\ntype=vswitch (10.0.2.0/24)"]
    end

    subgraph HRobot["Hetzner Robot Dedicated GPU Servers - 10.0.2.0/24"]
        subgraph GPU_Nodes["Dedicated GPU Nodes (eth0.4000)"]
            GPU1["robot-gpu-1..N (Bare Metal)\n• Labels: workload=llm, accelerator=nvidia\n• Taint: nvidia.com/gpu=present:NoSchedule\n• NVIDIA Device Plugin\n• vLLM Pods (nvidia.com/gpu: 1)"]
        end
    end

    Admin -->|"HTTPS :6443 / :50000"| LB
    User -->|"Ingress / API"| WK_GEN
    LB -->|"Private TCP :6443 / :50000"| CP
    CP -->|"Scale General Pool (Hetzner API)"| WK_GEN
    CP <-->|"Private Routing (10.0.1.X <-> 10.0.2.X)"| VS
    VS <-->|"VLAN 4000"| GPU1
    WK_GEN -->|"Cilium eBPF Service Call (vLLM :8000)"| GPU1
```

---

## Automated Onboarding via Terraform (`modules/robot-worker/`)

Steps 1–4 below can be automated end-to-end using the optional [`modules/robot-worker/`](../modules/robot-worker/) submodule (powered by `kirchdev/hetznerrobot`):

```hcl
enable_robot_workers       = true
robot_vswitch_vlan         = 4000
robot_vswitch_subnet_cidr  = "10.0.2.0/24"
robot_talos_schematic_id   = "<TALOS_NVIDIA_SCHEMATIC_ID>" # Factory schematic with nonfree-kmod-nvidia + nvidia-container-toolkit
robot_ephemeral_max_size   = "150GiB"                     # Optional: cap EPHEMERAL on target_disk to leave space for UserVolumeConfig

robot_user_volumes = [
  {
    name          = "models" # Mounted at /var/mnt/models
    disk_selector = "system_disk"
    min_size      = "50GiB"
    max_size      = "700GiB" # Required when sharing system_disk so grow=true leaves room for EPHEMERAL
  },
  {
    name          = "data" # Mounted at /var/mnt/data on secondary NVMe
    disk_selector = "disk.transport == \"nvme\" && !system_disk"
    min_size      = "50GiB"
    encryption = {
      provider = "luks2"
      keys     = [{ slot = 0, node_id = true }] # Or tpm = true / kms_endpoint
    }
  }
]

robot_servers = {
  gpu-1 = {
    server_number = 123456
    public_ip     = "203.0.113.10"
    private_ip    = "10.0.2.10/24"
    interface     = "eth0"
    target_disk   = "/dev/nvme0n1"
    wipe_disks    = ["/dev/nvme1n1"] # Clears secondary NVMe before Talos provisions UserVolumeConfig
    labels        = { workload = "llm", accelerator = "nvidia" }
    taints        = ["nvidia.com/gpu=present:NoSchedule"]
  }
}
```

Set Robot Webservice credentials via `HETZNER_ROBOT_USER` / `HETZNER_ROBOT_PASSWORD` (or `robot_username` / `robot_password` tfvars). When `enable_robot_workers = true`, Terraform automatically creates the vSwitch + Cloud network bridge (when `robot_use_vswitch = true`, default), boots each Robot server into Rescue System, flashes `metal-amd64.raw.zst`, and applies the Talos worker configuration via `talos_machine_configuration_apply`.

> **Custom Disk Partitioning (`robot_ephemeral_max_size` & `robot_user_volumes`)**: Optionally emits Talos `VolumeConfig` (`EPHEMERAL`) and `UserVolumeConfig` (`/var/mnt/<name>`) documents in both standalone Talos and Sidero Omni (`omni_config_patch.robot` + initial join config). Per-server `ephemeral_min_size`, `ephemeral_max_size`, and `user_volumes` overrides are also supported on each `robot_servers` entry.

> **Without vSwitch (`robot_use_vswitch = false` + `enable_kubespan = true`)**: Omit `private_ip` in `robot_servers` and set `enable_kubespan = true` (and `kubespan_advertise_kubernetes_networks = true` if Cloud workers are behind NAT). Keep `robot_use_vswitch = true` when Cloud and Robot are in the same Hetzner region and workers are behind NAT so Robot ↔ Worker traffic stays on the private network instead of traversing the NAT gateway.

---

## Step 1: Connect Hetzner Robot to Hetzner Cloud via vSwitch

1. In the **Hetzner Robot Console**, create a **vSwitch** (note its `vSwitch ID` and `VLAN ID`, e.g., `4000`) and assign your Robot GPU server(s) to it.
2. Attach a vSwitch subnet inside `10.0.0.0/16` (separate from `10.0.1.0/24`) to `hcloud_network.k8s_net` in [`network.tf`](../network.tf):

   ```hcl
   resource "hcloud_network_subnet" "robot_vswitch" {
     network_id   = hcloud_network.k8s_net.id
     type         = "vswitch"
     network_zone = "eu-central"
     ip_range     = "10.0.2.0/24"
     vswitch_id   = <ROBOT_VSWITCH_ID>
   }
   ```

   [`hcloud_firewall.k8s_fw`](../network.tf#L149-L168) already allows all internal TCP/UDP/ICMP traffic from `10.0.0.0/16`, so Cloud nodes (`10.0.1.X`) and Robot nodes (`10.0.2.X`) communicate over the private network without exposing kubelet or Cilium ports publicly.

---

## Step 2: Install Talos Linux (`metal`) on the Hetzner Robot Server

1. Generate a **Talos Image Factory** schematic at [factory.talos.dev](https://factory.talos.dev) with NVIDIA GPU extensions:
   - `siderolabs/nvidia-open-gpu-kernel-modules`
   - `siderolabs/nvidia-container-toolkit`
2. In **Hetzner Robot Console**, activate **Rescue System (`linux64`)** and reboot the server.
3. SSH into the Robot server in Rescue mode, identify the target disk (`lsblk`, e.g. `/dev/nvme0n1`), and write the Talos `metal` image:

   ```bash
   curl -L "https://factory.talos.dev/image/<NVIDIA_SCHEMATIC_ID>/v1.14.5/metal-amd64.raw.xz" -o metal-amd64.raw.xz
   xz -dc metal-amd64.raw.xz | dd of=/dev/nvme0n1 bs=4M status=progress conv=fsync
   sync && reboot
   ```

4. After rebooting, the Robot server enters **Talos maintenance mode** listening on port `50000`.

---

## Step 3: Prepare the Robot GPU Worker Config

1. Export a base worker config from your Terraform workspace (which already contains your cluster's CA, tokens, and Load Balancer endpoint):

   ```bash
   terraform console <<< 'nonsensitive(module.worker.user_data["general-1"])' | sed '1d;$d' > robot-gpu-worker.yaml
   ```

   *(If you have no Terraform-managed workers, export `module.talos[0].user_data[0]` and change `machine.type: controlplane` to `worker`, or generate with `talosctl gen config` using the same `talos_machine_secrets`.)*

2. Inspect the Robot server's physical NIC name:

   ```bash
   talosctl --insecure --nodes <ROBOT_PUBLIC_IP> get links
   ```

3. Update `robot-gpu-worker.yaml` for bare-metal NVMe, NVIDIA kernel modules, and vSwitch VLAN `4000` (MTU `1400`):

   ```yaml
   machine:
     type: worker
     install:
       disk: /dev/nvme0n1
       image: factory.talos.dev/metal-installer/<NVIDIA_SCHEMATIC_ID>:v1.14.5
     kernel:
       modules:
         - name: nvidia
         - name: nvidia_uvm
         - name: nvidia_drm
         - name: nvidia_modeset
     network:
       interfaces:
         - interface: enp41s0 # physical NIC on Robot server
           dhcp: true
           vlans:
             - vlanId: 4000
               mtu: 1400
               addresses:
                 - 10.0.2.10/24
               routes:
                 - network: 10.0.0.0/16
                   gateway: 10.0.2.1
   ```

4. Update `KubeNodeConfig` in `robot-gpu-worker.yaml` (matching [`modules/worker/main.tf`](../modules/worker/main.tf#L64-L74)) so kubelet and Cilium register with `10.0.2.10` and apply GPU labels/taints:

   ```yaml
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

5. Remove any `UnattendedInstallConfig` block referencing `/dev/sda` so Talos does not conflict with `/dev/nvme0n1`.

---

## Step 4: Apply Config & Verify Join

```bash
talosctl validate --config robot-gpu-worker.yaml --mode metal
talosctl apply-config --insecure --nodes <ROBOT_PUBLIC_IP> --file robot-gpu-worker.yaml
```

Verify the node joins as `Ready` on `10.0.2.10` with Cilium running:

```bash
kubectl get nodes -o wide --show-labels
kubectl -n kube-system get pods -l k8s-app=cilium -o wide
```

---

## Step 5: Deploy NVIDIA Device Plugin & vLLM

1. Install the **NVIDIA Device Plugin** with a toleration for `nvidia.com/gpu=present:NoSchedule`:

   ```bash
   helm repo add nvdp https://nvidia.github.io/k8s-device-plugin && helm repo update
   helm upgrade --install nvidia-device-plugin nvdp/nvidia-device-plugin \
     --namespace kube-system \
     --set-json 'tolerations=[{"key":"nvidia.com/gpu","operator":"Exists","effect":"NoSchedule"}]'
   ```

2. Verify `nvidia.com/gpu` capacity is advertised:

   ```bash
   kubectl describe node <ROBOT_NODE_NAME> | grep -A 5 "Capacity:"
   ```

3. Deploy **vLLM** pinned to the tainted Robot GPU nodes:

   ```yaml
   apiVersion: apps/v1
   kind: Deployment
   metadata:
     name: vllm
     namespace: default
   spec:
     replicas: 1
     selector:
       matchLabels:
         app: vllm
     template:
       metadata:
         labels:
           app: vllm
       spec:
         nodeSelector:
           workload: llm
         tolerations:
           - key: "nvidia.com/gpu"
             operator: "Equal"
             value: "present"
             effect: "NoSchedule"
         containers:
           - name: vllm
             image: vllm/vllm-openai:latest
             ports:
               - containerPort: 8000
             resources:
               limits:
                 nvidia.com/gpu: 1
   ```
