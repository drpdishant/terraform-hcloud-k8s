# Architecture Diagrams & Scenarios

This document details the architectural topology for each supported deployment scenario on Hetzner Cloud.

---

## Scenario 1: Single-Node K3s with Embedded Datastore

- **Distribution**: K3s (`k8s_distro = "k3s"`)
- **Server Count**: 1 node (`server_count = 1`)
- **Datastore Mode**: Embedded SQLite/kine (`datastore_mode = "embedded"`)
- **Persistence**: 10GB Hetzner Cloud Volume mounted at `/var/lib/rancher`
- **Network**: Static Private IP (`10.0.1.10`) bound to Hetzner Private Network (`10.0.0.0/16`)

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

## Scenario 2: Multi-Node RKE2 High Availability Production Cluster with Embedded etcd

- **Distribution**: RKE2 (`k8s_distro = "rke2"`)
- **Server Count**: 3+ nodes (`server_count = 3` enforced)
- **Datastore Mode**: Embedded etcd HA Quorum (`datastore_mode = "embedded"`)
- **Persistence**: Dedicated 10GB Hetzner Cloud Volume per node mounted at `/var/lib/rancher`
- **Network**: Dynamic Private IPs (`10.0.1.X`) with 1-node fault tolerance and zero-downtime rolling updates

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

## Scenario 3: High Availability Control Plane with External PostgreSQL Datastore

- **Distribution**: K3s / RKE2 / Talos (`datastore_mode = "external"`)
- **Server Count**: 1+ nodes
- **Datastore Mode**: Offloaded PostgreSQL database instance (`hcloud_server.datastore`)
- **Persistence**: Dedicated 10GB Hetzner Cloud Volume mounted at `/var/lib/postgresql`
- **Network**: Stateless control plane nodes with dynamic private IPs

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

---

## Scenario 4: Talos Linux Cluster with Sidero Omni Management Platform

- **Distribution**: Talos Linux (`k8s_distro = "talos"`)
- **Management Platform**: Sidero Omni Server (`enable_omni = true`)
- **Omni Server**: Dedicated server (`hcloud_server.omni_server`) + 20GB Hetzner Cloud Volume
- **Ports**: 6443 (Kubernetes API), 50000 (Talos API), 443 (Omni Web UI), 8090/8091 (Machine Registration WireGuard event tunnels)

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
    subgraph Public_Internet["🌐 Public Internet & Admin Console"]
        Admin["💻 Administrator / talosctl / kubectl"]
        OmniUI["🌐 Sidero Omni Web Console\n(https://<OMNI_IP>:443)"]
    end

    subgraph Hetzner_Cloud["☁️ Hetzner Cloud Infrastructure (nbg1)"]
        subgraph Omni_Management_Server["🖥️ Dedicated Sidero Omni Management Server"]
            OMNI["k8s-ha-omni-1\n(cx23 - Public IP)\n• Sidero Omni Service (:443)\n• Machine Registration (:8090, :8091)\n• Docker & WireGuard Tunnels"]
            OMNI_VOL[("Omni Volume (20GB)\n/var/lib/omni")]
        end

        subgraph Load_Balancer_Layer["⚖️ Load Balancer Layer"]
            LB["Hetzner Load Balancer\n(Public IP: 46.X.X.X)\n• K8s API Port 6443\n• Talos API Port 50000"]
        end

        subgraph Private_Network["🔒 Hetzner Private Network (10.0.0.0/16)"]
            FW["🔥 Hetzner Firewall\n• Ports 6443, 50000, 443, 8090, 8091"]

            subgraph Talos_Control_Plane["Immutable Talos Linux Control Plane Nodes"]
                CP1["k8s-ha-cp-1\n• Talos API (:50000)\n• K8s API (:6443)\n• etcd Member 1"]
                CP2["k8s-ha-cp-2\n• Talos API (:50000)\n• K8s API (:6443)\n• etcd Member 2"]
                CP3["k8s-ha-cp-3\n• Talos API (:50000)\n• K8s API (:6443)\n• etcd Member 3"]
            end
        end
    end

    Admin -->|https :443| OmniUI
    Admin -->|talosctl :50000| LB
    Admin -->|kubectl :6443| LB

    LB -->|TCP :6443 / :50000| CP1
    LB -->|TCP :6443 / :50000| CP2
    LB -->|TCP :6443 / :50000| CP3

    CP1 -->|Omni Registration :8090| OMNI
    CP2 -->|Omni Registration :8090| OMNI
    CP3 -->|Omni Registration :8090| OMNI

    OMNI <--> OMNI_VOL
    FW -.- Private_Network
```

---

## Scenario 5: Standalone Talos Linux HA + Worker Groups & Autoscaling

- **Distribution**: Talos Linux (`k8s_distro = "talos"`, `talos_version = "v1.14.5"`, `enable_omni = false`)
- **Image & Bootstrap**: `hcloud-talos/imager` builds/uploads the Hetzner snapshot (`talos_schematic_id`); `siderolabs/talos` generates `v1alpha1` + `KubeNodeConfig` (`nodeIP.validSubnets = [10.0.1.0/24]`) and bootstraps etcd via [`talos.tf`](../talos.tf)
- **Worker Groups**: [`modules/worker/`](../modules/worker/) & [`workers.tf`](../workers.tf) provision heterogeneous pools (`labels`, `taints`, `node_type`, optional `hcloud_volume`)
- **Autoscaling**: [`autoscaler.tf`](../autoscaler.tf) deploys either **Kubernetes Cluster Autoscaler** (`worker_autoscaler_provider = "cluster-autoscaler"`) or **Karpenter Hetzner Provider** (`worker_autoscaler_provider = "karpenter"` via [`modules/karpenter-worker/`](../modules/karpenter-worker/)) on the control plane nodes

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
    subgraph External["Provisioning & Clients"]
        TF["Terraform (hcloud + imager + talos)"]
        Factory["Talos Image Factory (.raw.xz)"]
        Client["kubectl / talosctl"]
    end

    subgraph Hetzner_Cloud["Hetzner Cloud (fsn1 / nbg1)"]
        LB["Hetzner Load Balancer (:6443, :50000)"]

        subgraph Private_Network["Hetzner Private Network (10.0.0.0/16)"]
            subgraph Control_Plane["Talos Control Plane (10.0.1.X)"]
                CP["cp-1..3 (cx23)\n• etcd + kube-apiserver\n• Cluster Autoscaler / Karpenter"]
            end

            subgraph Worker_Groups["Worker Groups (modules/worker)"]
                WK1["wk-general-1 (cx23, 10GB Vol)\nrole=general"]
                WK2["wk-compute-1 (cpx31)\nrole=compute | taint: NoExecute"]
                AUTO["Autoscaled Nodes (10.0.1.X)\nCluster Autoscaler / Karpenter NodeClaim"]
            end
        end
    end

    Factory -->|"imager_image snapshot"| TF
    TF -->|"talos_machine_configuration"| CP
    TF -->|"workers.tf"| WK1
    TF -->|"workers.tf"| WK2
    Client -->|"HTTPS :6443 / :50000"| LB
    LB -->|"Private IP :6443 / :50000"| CP
    CP -->|"Hetzner Cloud API"| AUTO
    WK1 ---|"Flannel VXLAN (eth1)"| CP
    WK2 ---|"Flannel VXLAN (eth1)"| CP
    AUTO ---|"Flannel VXLAN (eth1)"| CP
```
