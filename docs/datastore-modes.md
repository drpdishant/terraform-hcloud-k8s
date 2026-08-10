# Datastore Modes & Persistence

This document explains the datastore options, state persistence architecture, static IP enforcement, and etcd quorum behavior across all supported Kubernetes distributions.

---

## Provisioning Matrix

| `datastore_mode` | `k8s_distro` | `server_count` | External DB Server Created? | Datastore & Volume Architecture |
| :--- | :---: | :---: | :---: | :--- |
| **`embedded`** (Default K3s/Talos) | `k3s` / `talos` | **1** | ❌ **No** | Single control plane node with embedded SQLite/kine/etcd on a 10GB Hetzner Volume (`/var/lib/rancher`). Enforces static private IP (`10.0.1.10`). |
| **`embedded`** (RKE2 / Talos HA) | `rke2` / `talos` | **3+ (Enforced)** | ❌ **No** | 3+ control plane nodes forming an **embedded etcd HA cluster** (Quorum: 2/3). Dedicated 10GB Hetzner Volume (`/var/lib/rancher`) attached per node. |
| **`external`** | `k3s` / `rke2` / `talos` | **1+** | ✅ **Yes** | 1 dedicated PostgreSQL database server (`hcloud_server.datastore`) with a 10GB Hetzner Volume (`/var/lib/postgresql`). Control plane servers are stateless with dynamic IPs. |

---

## 1. Embedded Datastore (`datastore_mode = "embedded"`)

### Single-Node Mode (`server_count = 1`)
- **Storage**: A dedicated 10GB ext4 Hetzner Cloud Volume is created (`k8s_data_vol`) and attached to `/var/lib/rancher`.
- **Static Private IP Enforcement**: Enforces private IP `10.0.1.10` on `hcloud_network.k8s_net`.
- **etcd State Persistence**: Because the replacement server node inherits the exact same IP (`10.0.1.10`), on-disk `etcd`/SQLite peer URLs stored on `/var/lib/rancher` match 100%, preventing `etcd` member URL mismatch crashes (`this server is not a member of the etcd cluster`).

### Multi-Node Embedded etcd (`server_count >= 3`)
- **Quorum**: etcd uses the Raft consensus algorithm where quorum is $\lfloor N / 2 \rfloor + 1$.
- **Storage**: Each control plane node receives a dedicated 10GB Hetzner Cloud Volume mounted at `/var/lib/rancher`.
- **Fault Tolerance**: A 3-node cluster maintains a quorum of 2 and tolerates 1 node failure during rolling upgrades without any API downtime.

---

## 2. External PostgreSQL Datastore (`datastore_mode = "external"`)

- **Dedicated Server**: Terraform provisions a dedicated PostgreSQL database server (`hcloud_server.datastore`) running PostgreSQL 16.
- **Storage**: A 10GB Hetzner Cloud Volume is attached to `/var/lib/postgresql`.
- **Stateless Control Plane**: Control plane nodes offload state via `datastore-endpoint: "postgres://k8s:<password>@<db_ip>:5432/k8s"`.
- **Dynamic IP Allocation**: Control plane servers use dynamic private IPs (`10.0.1.X`), enabling zero-downtime rolling replacements.
