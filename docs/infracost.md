# Estimated Infrastructure Cost (Infracost)

This document provides estimated monthly cost breakdowns for each supported deployment scenario on Hetzner Cloud.

---

## Price Breakdown Table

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
