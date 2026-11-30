# Estimated Infrastructure Cost (Infracost) & Trade-off Guide

This document provides estimated monthly cost breakdowns, component pricing references, and an in-depth **Cost vs. Trade-offs Decision Matrix** to help you select the optimal deployment scenario for your workload on Hetzner Cloud.

---

## Estimated Monthly Cost Summary

*Prices based on Hetzner Cloud EU locations (`nbg1` / `fsn1`) standard rates (`cx23` @ €3.85/mo, `lb11` @ €5.35/mo, Volumes @ €0.048/GB/mo). AWS EKS reference uses `us-east-1` on-demand rates (EKS control plane @ $73.00/mo, `t3.medium` @ $30.37/mo, `gp3` @ $0.08/GB/mo, NLB base @ $16.43/mo; excludes NAT Gateway & egress).*

| Scenario | Server Nodes | Load Balancer | Volumes | Private Net & FW | Estimated Total Monthly Cost | Equivalent AWS EKS Cost (Ref.) |
| :--- | :--- | :--- | :--- | :---: | :---: | :---: |
| **Scenario 1: Single-Node K3s/Talos Embedded** (`k3s`/`talos`, `server_count=1`, `embedded`) | 1x `cx23` (€3.85) | 1x `lb11` (€5.35) | 1x 10GB (€0.48) | **€0.00** | **~€9.68 / month**<br>*(approx. $10.60/mo)* | **~$120.60 / month**<br>*(EKS CP + 1x `t3.medium` + NLB)* |
| **Scenario 2: Multi-Node RKE2/Talos Production HA** (`rke2`/`talos`, `server_count=3`, `embedded`) | 3x `cx23` (€11.55) | 1x `lb11` (€5.35) | 3x 10GB (€1.44) | **€0.00** | **~€18.34 / month**<br>*(approx. $20.10/mo)* | **~$182.94 / month**<br>*(EKS CP + 3x `t3.medium` + NLB)* |
| **Scenario 3: Multi-Node HA External DB** (`k3s`/`rke2`, `server_count=3`, `external`) | 3x `cx23` CP +<br>1x `cx23` DB (€15.40) | 1x `lb11` (€5.35) | 1x 10GB (€0.48) | **€0.00** | **~€21.23 / month**<br>*(approx. $23.30/mo)* | **~$232.58 / month**<br>*(EKS CP + 3x `t3.medium` + RDS `db.t3.medium` + NLB)* |
| **Scenario 4: Talos Linux + Sidero Omni Platform** (`talos`, `server_count=3`, `enable_omni=true`) | 3x `cx23` CP +<br>1x `cx23` Omni (€15.40) | 1x Floating IP (€1.19) | 3x 10GB +<br>1x 20GB (€2.40) | **€0.00** | **~€18.99 / month**<br>*(approx. $20.80/mo)* | **~$214.91 / month**<br>*(EKS CP + 4x `t3.medium` + NLB)* |
| **Scenario 5: Talos HA + Autoscaling Workers** (`talos`, `server_count=3`, `worker_groups`: 2x `cx23` baseline, `cluster-autoscaler` / `karpenter`) | 3x `cx23` CP +<br>2x `cx23` Workers (€19.25) | 1x `lb11` (€5.35) | 3x 10GB CP +<br>1x 10GB Worker (€1.92) | **€0.00** | **~€26.52 / month** baseline<br>*(+€3.85/mo per autoscaled `cx23`)* | **~$151.77 / month** baseline<br>*(EKS CP + 2x `t3.medium` + NLB; +$30.37/mo per `t3.medium`)* |
| **Scenario 6: Hybrid Cloud + Hetzner Robot GPU (vLLM)** (`talos`, 3x `cx23` CP + 1x `cx23` general + vSwitch + Robot GPU) | 4x `cx23` Cloud (€15.40) +<br>Robot GPU *(separate)* | 1x `lb11` (€5.35) | 4x 10GB (€1.92) | **€0.00** *(incl. vSwitch)* | **~€22.67 / month** Cloud<br>*(+ Hetzner Robot GPU server)* | **~$120.60 / month** base<br>*(+ EC2 GPU e.g. `g5.xlarge` ~$734/mo)* |

---

## Component Pricing Reference

1. **Server Instances (`cx23`)**: Shared x86 AMD/Intel, 2 vCPU, 4GB RAM, 40GB NVMe Disk — **€3.85 / month**
2. **Load Balancer (`lb11`)**: Hetzner Load Balancer LB11 (up to 20k connections) — **€5.35 / month**
3. **Floating IPv4 (`hcloud_floating_ip`) / Primary IPv4 (`hcloud_primary_ip`)**: Persistent Floating IPv4 (used for Omni) — **€1.19 / month**; Primary IPv4 — **€0.50 / month**
4. **Cloud Volumes**: Hetzner Cloud Block Storage — **€0.048 per GB / month**
5. **Private Networks, Firewalls & vSwitch**: Internal private networking, cloud firewall rules, and Hetzner vSwitch bridging — **€0.00 / month** (Free)
6. **CNI & Autoscalers (`Cilium`, `Cluster Autoscaler`, `Karpenter`)**: In-cluster controllers running on existing control plane capacity — **€0.00 / month** (compute-only for scaled worker nodes)

---

## Cost vs. Trade-offs Matrix

| Criteria | Scenario 1: Single-Node Embedded | Scenario 2: Multi-Node HA Embedded etcd | Scenario 3: Multi-Node External PostgreSQL | Scenario 4: Talos + Sidero Omni Platform | Scenario 5: Talos HA + Autoscaling Workers | Scenario 6: Hybrid Cloud + Robot GPU (vLLM) |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: |
| **Monthly Cost** | 🟢 **Lowest (~€9.68)** | 🟡 **Moderate (~€18.34)** | 🟠 **Higher (~€21.23)** | 🟡 **Moderate (~€18.99)** | 🟡 **Elastic (~€26.52+)** | 🔴 **Cloud ~€22.67 + Robot GPU** |
| **AWS EKS Equivalent (Ref.)** | **~$120.60/mo** | **~$182.94/mo** | **~$232.58/mo** | **~$214.91/mo** | **~$151.77+/mo** | **~$120.60/mo + EC2 GPU** |
| **High Availability (HA)** | ❌ None (Single Point of Failure) | ✅ 100% HA (1-node fault tolerance) | ✅ 100% HA (Stateless CP) | ✅ 100% HA (Quorum + Omni) | ✅ 100% HA + Elastic Workers | ✅ 100% HA + Dedicated GPU |
| **Rolling Update SLA** | ⚠️ Brief API Downtime | ⚡ Zero Downtime | ⚡ Zero Downtime | ⚡ Zero Downtime | ⚡ Zero Downtime | ⚡ Zero Downtime |
| **Security Architecture** | 🟡 Standard Linux (SSH/Bash) | 🟢 CIS Benchmark (RKE2) | 🟡 Standard Linux | 🟢 Immutable OS (No SSH/Bash) | 🟢 Immutable OS + Cilium eBPF | 🟢 Immutable OS + vSwitch Isolation |
| **Operational Complexity** | 🟢 Minimal | 🟡 Moderate | 🟠 High (DB Maintenance) | 🟢 Low (Centralized UI) | 🟡 Moderate (Automated Scaling) | 🟠 Higher (vSwitch + Bare-Metal GPU) |

---

## Detailed Scenario Breakdown & Recommendations

### Scenario 1: Single-Node K3s / Talos Embedded (`~€9.68 / month`)

- **Features**:
  - Minimal footprint using 1 control plane node and 1 Hetzner Load Balancer.
  - Embedded SQLite/kine/etcd state persisted on a 10GB Hetzner Cloud Volume.
  - Enforces static private IP (`10.0.1.10`) for 100% etcd state persistence across instance recreations.
- **Trade-offs**:
  - **No High Availability**: Single point of failure if the instance goes down.
  - **Replacement Downtime**: Instance replacement requires destroy-before-create ordering to release static IP `10.0.1.10`, causing brief temporary API downtime.
- **When to Choose**:
  - Development, testing, staging environments, homelabs, or lightweight edge clusters where budget minimization is the top priority and brief maintenance windows are acceptable.

---

### Scenario 2: Multi-Node RKE2 / Talos Production HA with Embedded etcd (`~€18.34 / month`)

- **Features**:
  - Enterprise-grade High Availability control plane with 3+ nodes forming etcd Raft quorum (2/3 majority required).
  - Hardened by default (RKE2 complies with CIS Kubernetes Benchmarks; Talos is an immutable OS).
  - Sequential zero-downtime rolling updates (`create_before_destroy = true`) with 1-node fault tolerance.
  - Dedicated 10GB Hetzner Cloud Volume per node.
- **Trade-offs**:
  - Requires minimum 3 server instances (enforced via Terraform precondition for RKE2).
  - Slightly higher monthly cost (€18.34 vs €9.68).
- **When to Choose**:
  - **Recommended for production environments**, mission-critical microservices, and enterprise workloads requiring zero API downtime and built-in etcd quorum HA.

---

### Scenario 3: Multi-Node Control Plane with External PostgreSQL Datastore (`~€21.23 / month`)

- **Features**:
  - Offloads Kubernetes state to a dedicated, persistent PostgreSQL 16 database server (`hcloud_server.datastore`).
  - Control plane nodes are 100% stateless with dynamic IP addresses.
  - Allows scaling control plane servers up or down dynamically without etcd re-clustering procedures.
- **Trade-offs**:
  - Higher cost (~€21.23/mo) due to provisioning a dedicated database server instance (`cx23`).
  - PostgreSQL database instance becomes a critical dependency requiring database backup management.
- **When to Choose**:
  - High-throughput API environments or organizations with dedicated DBA / PostgreSQL management tooling who prefer offloading cluster state management from Kubernetes control plane nodes.

---

### Scenario 4: Talos Linux Cluster with Sidero Omni Management Platform (`~€18.99 / month`)

- **Features**:
  - Maximum security via Talos Linux (immutable OS, no SSH, no bash, managed exclusively via `talosctl` and gRPC).
  - Dedicated **Sidero Omni** management server (`enable_omni = true`) with a 20GB persistent volume and Floating IPv4 (`hcloud_floating_ip`, €1.19/mo) exposing a web console (`https://<OMNI_IP>:443`).
  - Centralized, multi-cluster lifecycle management, telemetry, and automated machine registration.
- **Trade-offs**:
  - Slightly higher monthly cost (~€18.99/mo) due to provisioning the dedicated Omni management server and Floating IP.
  - Requires familiarity with `talosctl` and Omni declarative machine configs.
- **When to Choose**:
  - Organizations requiring strict security compliance (zero SSH attack surface), multi-cluster orchestration, or centralized UI-driven management over Talos Linux clusters.

---

### Scenario 5: Talos HA + Autoscaling Workers (`~€26.52 / month` baseline)

- **Features**:
  - 3x `cx23` Talos control plane nodes + `worker_groups` (`general` + `compute` pools) with **Cilium eBPF** CNI.
  - Elastic worker scaling via **Cluster Autoscaler** or **Karpenter** (`karpenter-provider-hetzner`), scaling up on pending pods and consolidating/scaling down idle nodes.
- **Trade-offs**:
  - Scales compute cost dynamically (+€3.85/mo per additional `cx23`, billed hourly on Hetzner Cloud).
- **When to Choose**:
  - Production workloads with variable traffic or bursty CI/batch/API demand where you want pay-as-you-scale worker capacity.

---

### Scenario 6: Hybrid Hetzner Cloud + Hetzner Robot GPU for vLLM (`~€22.67 / month` Cloud + Robot GPU)

- **Features**:
  - Hetzner Cloud control plane (3x `cx23`) + autoscaling general worker pool (`1x cx23` baseline) bridged over a free **Hetzner vSwitch** (`10.0.2.0/24`) to dedicated **Hetzner Robot** GPU servers.
  - GPU nodes are tainted (`nvidia.com/gpu=present:NoSchedule`) so only **vLLM** inference pods schedule on bare-metal GPUs while general services scale elastically in Cloud.
- **Trade-offs**:
  - Hetzner Robot servers are billed separately on a monthly/setup basis in Robot Console; requires vSwitch VLAN configuration.
- **When to Choose**:
  - AI/LLM inference platforms serving **vLLM** models on dedicated bare-metal GPUs while keeping Kubernetes control plane and general application tiers cost-efficient on Hetzner Cloud.

---

## Decision Matrix Summary

```text
Do you need High Availability (Zero-Downtime SLA)?
 ├── ❌ NO  ──► Scenario 1: Single-Node K3s / Talos Embedded (~€9.68/mo) [Best for Dev/Staging]
 └── ✅ YES
      ├── Do you run dedicated GPU / vLLM workloads on Hetzner Robot?
      │    └── ✅ YES ──► Scenario 6: Hybrid Cloud + Hetzner Robot GPU (~€22.67/mo Cloud + Robot GPU)
      │
      ├── Do you need elastic worker autoscaling (Cluster Autoscaler or Karpenter)?
      │    └── ✅ YES ──► Scenario 5: Talos HA + Autoscaling Workers (~€26.52/mo baseline)
      │
      ├── Do you require an Immutable OS with Centralized Management UI?
      │    └── ✅ YES ──► Scenario 4: Talos Linux + Sidero Omni Platform (~€18.99/mo)
      │
      ├── Do you prefer offloading state to a dedicated PostgreSQL database?
      │    └── ✅ YES ──► Scenario 3: Multi-Node External PostgreSQL (~€21.23/mo)
      │
      └── 🔴 Standard Enterprise HA ──► Scenario 2: Multi-Node RKE2/Talos Embedded HA etcd (~€18.34/mo) [Recommended Production]
```
