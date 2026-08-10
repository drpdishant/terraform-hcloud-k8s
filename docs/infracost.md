# Estimated Infrastructure Cost (Infracost) & Trade-off Guide

This document provides estimated monthly cost breakdowns, component pricing references, and an in-depth **Cost vs. Trade-offs Decision Matrix** to help you select the optimal deployment scenario for your workload on Hetzner Cloud.

---

## Estimated Monthly Cost Summary

*Prices based on Hetzner Cloud EU locations (`nbg1` / `fsn1`) standard rates (`cx23` @ €3.85/mo, `lb11` @ €5.35/mo, Volumes @ €0.048/GB/mo).*

| Scenario | Server Nodes | Load Balancer | Volumes | Private Net & FW | Estimated Total Monthly Cost |
| :--- | :--- | :--- | :--- | :---: | :---: |
| **Scenario 1: Single-Node K3s/Talos Embedded** (`k3s`/`talos`, `server_count=1`, `embedded`) | 1x `cx23` (€3.85) | 1x `lb11` (€5.35) | 1x 10GB (€0.48) | **€0.00** | **~€9.68 / month**<br>*(approx. $10.60/mo)* |
| **Scenario 2: Multi-Node RKE2/Talos Production HA** (`rke2`/`talos`, `server_count=3`, `embedded`) | 3x `cx23` (€11.55) | 1x `lb11` (€5.35) | 3x 10GB (€1.44) | **€0.00** | **~€18.34 / month**<br>*(approx. $20.10/mo)* |
| **Scenario 3: Multi-Node HA External DB** (`k3s`/`rke2`, `server_count=3`, `external`) | 3x `cx23` CP +<br>1x `cx23` DB (€15.40) | 1x `lb11` (€5.35) | 1x 10GB (€0.48) | **€0.00** | **~€21.23 / month**<br>*(approx. $23.30/mo)* |
| **Scenario 4: Talos Linux + Sidero Omni Platform** (`talos`, `server_count=3`, `enable_omni=true`) | 3x `cx23` CP +<br>1x `cx23` Omni (€15.40) | 1x `lb11` (€5.35) | 3x 10GB +<br>1x 20GB (€2.40) | **€0.00** | **~€23.15 / month**<br>*(approx. $25.40/mo)* |

---

## Component Pricing Reference

1. **Server Instances (`cx23`)**: Shared x86 AMD/Intel, 2 vCPU, 4GB RAM, 40GB NVMe Disk — **€3.85 / month**
2. **Load Balancer (`lb11`)**: Hetzner Load Balancer LB11 (up to 20k connections) — **€5.35 / month**
3. **Cloud Volumes**: Hetzner Cloud Block Storage — **€0.048 per GB / month**
4. **Private Networks & Firewalls**: Internal private networking and cloud firewall rules — **€0.00 / month** (Free)

---

## Cost vs. Trade-offs Matrix

| Criteria | Scenario 1: Single-Node Embedded | Scenario 2: Multi-Node HA Embedded etcd | Scenario 3: Multi-Node External PostgreSQL | Scenario 4: Talos + Sidero Omni Platform |
| :--- | :---: | :---: | :---: | :---: |
| **Monthly Cost** | 🟢 **Lowest (~€9.68)** | 🟡 **Moderate (~€18.34)** | 🟠 **Higher (~€21.23)** | 🔴 **Highest (~€23.15)** |
| **High Availability (HA)** | ❌ None (Single Point of Failure) | ✅ 100% HA (1-node fault tolerance) | ✅ 100% HA (Stateless CP) | ✅ 100% HA (Quorum + Omni) |
| **Rolling Update SLA** | ⚠️ Brief API Downtime | ⚡ Zero Downtime | ⚡ Zero Downtime | ⚡ Zero Downtime |
| **Security Architecture** | 🟡 Standard Linux (SSH/Bash) | 🟢 CIS Benchmark (RKE2) | 🟡 Standard Linux | 🟢 Immutable OS (No SSH/Bash) |
| **Operational Complexity** | 🟢 Minimal | 🟡 Moderate | 🟠 High (DB Maintenance) | 🟢 Low (Centralized UI) |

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

### Scenario 4: Talos Linux Cluster with Sidero Omni Management Platform (`~€23.15 / month`)

- **Features**:
  - Maximum security via Talos Linux (immutable OS, no SSH, no bash, managed exclusively via `talosctl` and gRPC).
  - Dedicated **Sidero Omni** management server (`enable_omni = true`) with a 20GB persistent volume exposing a web console (`https://<OMNI_IP>:443`).
  - Centralized, multi-cluster lifecycle management, telemetry, and automated machine registration.
- **Trade-offs**:
  - Highest monthly cost (~€23.15/mo) due to provisioning the dedicated Omni management server.
  - Requires familiarity with `talosctl` and Omni declarative machine configs.
- **When to Choose**:
  - Organizations requiring strict security compliance (zero SSH attack surface), multi-cluster orchestration, or centralized UI-driven management over Talos Linux clusters.

---

## Decision Matrix Summary

```text
Do you need High Availability (Zero-Downtime SLA)?
 ├── ❌ NO  ──► Scenario 1: Single-Node K3s / Talos Embedded (~€9.68/mo) [Best for Dev/Staging]
 └── ✅ YES
      ├── Do you require an Immutable OS with Centralized Management UI?
      │    └── ✅ YES ──► Scenario 4: Talos Linux + Sidero Omni Platform (~€23.15/mo)
      │
      ├── Do you prefer offloading state to a dedicated PostgreSQL database?
      │    └── ✅ YES ──► Scenario 3: Multi-Node External PostgreSQL (~€21.23/mo)
      │
      └── 🔴 Standard Enterprise HA ──► Scenario 2: Multi-Node RKE2/Talos Embedded HA etcd (~€18.34/mo) [Recommended Production]
```
