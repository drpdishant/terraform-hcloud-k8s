# HA Kubernetes Server Control Plane on Hetzner Cloud

Production-ready Terraform configuration to deploy a High Availability (HA) ready Kubernetes control plane on Hetzner Cloud (`hcloud`), supporting both **K3s** and **RKE2** distributions.

## Features

- **Kubernetes Distribution Choice**: Choose between **K3s** (`k8s_distro = "k3s"`, default) and **RKE2** (`k8s_distro = "rke2"`). Network ports, cloud-init templates, and join/task output commands dynamically adapt to the selected distribution.
- **Modular Distribution Architecture**: Distribution-specific logic (cloud-init rendering, RKE2 supervisor load balancer service, and HA etcd validation checks) is refactored into submodules (`modules/k3s` and `modules/rke2`), while generic server instances (`hcloud_server`), volumes (`hcloud_volume`), private networking, firewall rules, and load balancers remain centrally managed in the root module.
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

[![](https://mermaid.ink/img/pako:eNqFVd2K20YUfpXDXBQbLFmy5R-JUtj11olbZ6vE27g0KmYszdrC2hkzGu1Pdhea-0JLKKH0plDIOxQKfZi8QPsIPTOSnLWXUunGc36-c853vpFvSSwSRgJiWVbEY8HP01UQcYCM3ohCBcCyTcSN8zwTV_GaSgVnJzoCIC-WK0m3awiLZZbGiwlXTHKmXkXkn99--KkyQ22GT-Dza_2TZjDKUsZVHpHvSij9lDaT_PZP2BRLFqsM2pV9L_RopbNN6Lv3f__xI8yF3DBZ2uEUR8qhMeFxkWN-XbS5g2A8ifjBDE-Zes2ZXIwyUSSI_OGXNxq4MoMx4yjnkuZKFrEqJIMGX67c5l5nO7ypoMnimGaUx4g6pTdMatRf32lU7YTaCca5h6Kf6THG1-X3EqKIN2puwwC8vv2Nfpto__D97_DlMIejcAKhwF31Pa-7B_1g9v0dyvSSKrY4ZeoKyTTc_vx2N3_lhsoNDdexzdt2-81HvY_nZf77Xf44leyKZlnV41GGaoJOp1U2WBrrGqPJyQt4gG_g9wvs2h4JrqTIFiFSw7BodQZzNkqAxkxRVXFlUF3bdR73bCQYuoixGebWmlrx1nI11fF1pwsWfL0suCqg49mOt6O6m8OMyUstPWS8oYepfaPTSQBzHPtJQWWCOhxjS5zVDHBszUq3D1p61JFZ1f_ujck8zRXqfjFTQtIVK2_QX1Ad_0NeL7-auq8aHxVWCvylyIoLpqd2nSfHwK6VmfWZwNlZAlRB-5LKdpYu2xK1uDZinD2fpri2E6rwbgh9L3JknNnJElluHmrvYJjydoNlfXb39OwsnEGgSbxD-Zf-8qob_xci5fgR0UwfBE2PTcDZKNyJaCzklea9isTNVvVCFz7VwS8YTdpzqTvXAmF3hpIyaDwHy7YO7wRpkZVMExLgB4C1yAWTF1Qfya3OiohaM-SOBPgzoXITkYjfY86W8m-FuKjTpChWaxKc0yzHU7FNsMJJSnGbH0OQHyZHmnQSuG7PYJDgllyTwOv27I7jD3ue4zjDoe94LXJDgqFnD_2BP-g5vb7regP_vkVem6qO7bv93mDo-_7A6Qy6_X6LsCTFRT0rP_3mH-D-X-Dg65o?type=png)](https://mermaid.live/edit#pako:eNqFVd2K20YUfpXDXBQbLFny2rIlQmHXWyduna0Sb-LSqJixNGsLa2fMaLQ_2V1o7gstoYSQm0Ih71Ao9GHyAu0j9MxIctZeSqUbz_n5zjnf-Ua-IbFIGAmIZVkRjwU_S5dBxAEyei0KFQDL1hE3zrNMXMYrKhWcHusIgLxYLCXdrCAsFlkaz8dcMcmZehWRf3776ZfKDLUZvoCvrvRPmsEwSxlXeUR-KKH0U9pM8ts_YV0sWKwyaFf2ndDDpc42oe8-_v3HzzATcs1kaYcTHCmHxpjHRY75ddHmFoLxJOJ7Mzxh6jVncj7MRJEg8qf3bzRwZQZQZXJKJM2VLGJVSAYNvli6zZ3OtngTQZP5Ec0ojxF1Qq-Z1Kgf3mlU7YTaCca5g6KfyRHG1-V3EqKIN2puwwC6nv2dfpto__Tj7_DNIIfDcAyhwF153e7BDvS92Xd3KNMLqtj8hKlLJNNw--vb7fyVGyo3NFzHNm_b9ZoPeh_NyvyP2_xRKtklzbKqx8MM1QSdTqtssDTWNYbj4-dwD9_A7xbYtj0UXEmRzUOkhmHR6gzmbJQAjamiquLKoLq26zzs2UgwdBFjPcitFbXijeVqquOrzgFY8GJRcFVAp2s73S3VBzlMmbzQ0kPGG3qY2jc8GQcww7EfF1QmqMMRtsRZzQDH1qx0c6-lBx2ZVf3v3pjM01yh7udTJSRdsvIG_QXV8T_k9fLbifuq8VlhpcBfiqw4Z3pq13l8BOxKmVmfCpydJUAVtC-obGfpoi1RiysjxumzSYprO6YK74bQ9yJHxpmdLJDl5r729oYpbzdY1pe3T05PwykEmsRblH_pL6-68X8tUo4fEc30XtDkyAScDsOtiEZCXmreq0jcbFUvdOGRDn7OaNKeSd25Fgi7NZSUQaMZWLa1fydIiyxlmpAAPwCsRc6ZPKf6SG50VkTUiiF3JMCfCZXriET8DnM2lH8vxHmdJkWxXJHgjGY5nopNghWOU4rb_ByC_DA51KSTwOsYCBLckCsS9Pp9u-P4g17P9T1_0Pda5JoE3a498AeO0-m6Pb_n9AbeXYu8NkUd23e9Xn_g-37f6fQPPMxgSYp7elp--c0fwN2_AYbreA)

---

### Scenario 2: Multi-Node RKE2 High Availability Production Cluster with Embedded etcd (`k8s_distro = "rke2"`, `server_count = 3+`, `datastore_mode = "embedded"`)

[![](https://mermaid.ink/img/pako:eNqVVu1q21YYvpWX86PYYNn68pdYC46TLGncTqtNU1oNcyyd2MLykTmWkrhJYP1f2CijjP0ZDHoPg0IvpjewXcLecyS7UtMki_RHej-e5z3vl3RB_DhgxCGapnncj_lJOHU8DhDRdZwmDrBo7nGlPIniM39GRQKjXWkBsEonU0GXM3DTSRT640OeMMFZ8soj__759tdcDBsxPIC9c_lII-hHIePJyiM_ZVDyymTK-d1HmKcT5icRNHJ5ybQ3ld7K9P2Hf_7-BZ4d7ZlwHIs5E5kSnuK5vuAzHnj8q6gPWPKaMzHuR3EaINbn399IqFwMSozBnwi6SkTqJ6lgUOGTqVEtxbLFG8Q0GO_QiHIfUQd0zYRE_eO9RJVK2ChBKUso8hrsoP2GvuTgebyyyabrgN2qv5B3FeWff_4Ljjor6LmH4MZYnZZtW7lcZWWYLpk4DVexyPRdy26WqAu5KVdVhKc0YeOnLDnDzKps__Zum59cDbkaKoZeV3fDaFWvnW3_OPP_sPXfDwU7o1GUx9qLsL_ANGvqALUszEy1Yeof7j6DAosiKdN8KW5vvJf4ARY3XSWqEAc92FtMWBCwABiqoB_zRMQRuJhjBM8MofJjGot04YDZsK4fQ_WpayDcvLPSZlTzl5oBFYxwQcUam3XAaMCELEzFPzct0LKAjbqhV0tVwZog2wNZt1yugnrCMEYBiGlaHf2mAMxSACZUhgxnN8AQvsVs3IfZvJ3ZKjFbUBkxkYQ3EJv3IbZuIlb9eWezMrEKsYA8GQ-TWNApyxbJJ9hlQehj-wSQK26Yvuc_DIxXFY88j6N0wWQFDP37HXmCxikVjSicNAQO40y6Vq_7mgVf856-VsHX-r--27QUUpKtStC0R5cHo5E7BEcO0yVulkyf7U2lL6yFx3HIwZED903LI9zEcn-zbMkUIDPTwY4yG_XdTIdTkIPhpNxtYt5tYm3P5xrw3cOHjy5V47gM22a45j44snMKYPhwu521sbNutzNKzBigapMCSS4yC3i5aBv0_jFode3rdUpqZCrCgDj4bWE1smBiQeUruZBeHklmbME84uAjzvXcIx6_Qp8l5S_jeLFxE3E6nRHnhEYrfEuXATLshhRnYrGVCmwQJvpxyhPiGEZXgRDngpwTx7aadVPvdpq2ruudTle3a2RNnI5d73Tb3XZTb7YMw253r2rktaLV612j1Wx30drQTdto1wjOFw7Wk-w_Qv1OXP0HdNeHlw?type=png)](https://mermaid.live/edit#pako:eNo9UEFuwyAQ_Iq1Z2zhBAzsNb3mAxUXFDaOFQMRBSmp5b_XcdXednZ2ZjWzwCV5AoS2bW28pHidRrSxaWb3SrVgQ_Pdxp0EBmOePGDJlRgEysG9ISzvewvlRoEs4DZ6l-8WbFw3zcPFz5TCnyynOt4Ar27-2lB9eFfoY3JjduF_myl6yqdUYwHse7mbAC7wBBRH2R240VJwzrU2XDB4AWrRaaOMklwOfS-UWRl87295Z_pBKm2MUfygjsPAgPxUUj7_Jt8LWH8AlhRQJA)
28: ---
29: 
30: ### Scenario 3: High Availability Control Plane with External PostgreSQL Datastore (`datastore_mode = "external"`, `server_count = 1+`)
31: 
32: [![](https://mermaid.ink/img/pako:eNqdVd2K20YUfpXDXBQvrGz9-U-EwtrKZsM6qRq72dKomLE0awvLkjMa7a6zXkjuCy2hhJKbQCDvUCj0YfIC7SP0zEi2V062obVvpPN95ztnzs_omgRpyIhDNE3zkyBNzqOp4ycAMV2luXCAxXM_UeB5nF4GM8oFjFzJAMjyyZTT5Qy8fBJHwfhhIhhPmHjmk7_f_fRLaYaNGb6C-1fykcbQjyOWiMwnPxZS8lfYlPPrP2CeT1ggYmiU9gr1aCq9FfXNh79-_xnOUj5nvLDDYzzSTpoloZ_sJXzCxIuE8XE_TvMQZT7-9kqqlGZQZsz7nNNM8DwQOWdQSyZT46CSxlZvkNJw3KMxTQJUHdAV41L17RupKkHYgKDAior8DXrI34SvOPh-UtsU0nPAbtW_l_8DtH98-R5OOxkceQ_BS7ExLdu2KtK3zl5tGI8uqGDjx0xcYuVUIX99vT1_CUMJQ83Q6-rfMFoHn-R-fFb4f9j6H0ecXdI4VtQqeZvCUGCEmGXZuJ8mgqfq2MPDM5TaIlAioBAYMn7BePZJfDU7noGe806mzagWLDVDls1dJXSh6iardWpljSen981S5w4ZsyJj_l8ZqyJj_XeZvc5VSudSgXOZcuwfTjpGclkYBVi0EE6Odqjag8_m5_Z26YWToljBlWmBtm19kaWcMC_NxJSz4bcDMFplulBT89a0LXNDk2EnNGMOoDCs4buMcfX8-aN9cUKx01EmcJ3HQzwMnbLiYvgTytc7FsntjZ9-M3hW221TscxP0zhfMDnJD3oy5UdpnsiCUQGNC8obcTRpLIuTZs9jJHgP3KMRVhNHOcCIK58c7C_WXv7FPQWa9vX6ZDTyhuDIfVzjbhd4cWkpXG7sLbTABz2FjfreBsOpvhsy74asbUqeodBbPXRk09ZYpw3D_CLD-hdGwXF7cE9ynjAaNs54hAOktnhd9qNgHZ-BVtf2Lx9ySKY8ComDNy07JAvGF1S-kmvp5RMxYwscYwcfQ8rnPvGTG_RZ0uSHNF1s3HiaT2fEOadxhm_5MsQIbkRxmHYU7BXjfdl44himrTSIc02uiGNbzbqpdztNW9f1TqerI7oiTseud7rtbrupN1uGYbe7N4fkhYqq17tGq9nuItvQTdtoHxJcQhyUR8X3VH1Wb_4BfC9J2w?type=png)](https://mermaid.live/edit#pako:eNqdVd2K20YUfpXDXBQvWLb-_CdCYW1ls2GdVI3dbGlUzFiatYXlkTOSdtdZLyT3hZZQQslNIJB3KBT6MHmB9hF6ZiR7V062obVvpPN95ztnzs_oigRJyIhDNE3zeZDws2jm-Bwgpuskzxxg8cLnCjyLk4tgTkUGY1cyANJ8OhN0NQcvn8ZRMHnIMyY4y5755O93P_1SmmFrhq_g_qV8pDEM4ojxLPXJj4WU_BU25fz6D1jkUxZkMTRLe4V6OJPeivrmw1-__wyniVgwUdjhMR7pRprx0Od7CR-z7AVnYjKIkzxEmY-_vZIqpRmUGfM-EzTNRB5kuWBQ49OZcVBJY6c3TGg46dOY8gBVh3TNhFR9-0aqShC2ICiwoiJ_wz7yt-ErDr7Pa9tCeg7Y7cb38n-A9o8v38NJN4VD7yF4CTambdtWRfrW2asNE9E5zdjkMcsusHKqkL--3p2_hKGEoWboDfVvGu2DT3I_Oi38P-z8jyLBLmgcK2qVvEthlGGEmKXpZJDwTCTxxMMDM5TaIVAioBAYMXHORPpJfDU7noGei26qzakWrDRDls1dc7pUdZPVOrHS5pOT-2apc4eMWZEx_6-MVZGx_rvMXucqpXNphnOZCOwfTjpGclkYBVi0EI4Pb1C1B5_Nz-3fpBdOi2IFl6YF2q71RZZywrwkzWaCjb4dgtEu04WamreWbZlbmgw7pSlzAIVhA9-lTKjnzx_tixOKnY7SDNd5MsLD0BkrLoY_oXy9Y5Hc_uTpN8NntZttKpb5aRLnSyYn-UFfpvwoybksGM2geU5FM46mzVVx0vR5jATvgXs4xmriKAcYce2Tg_3F2su_uKdA077eHI_H3ggcuY8b3O0CLy4thcuNvYUW-LCvsPHA22I41XdD5t2QtUvJMxR6q4eObNoG67RlmF9kWP_CKDhuH-5JzhNGw-apiHCA1BZvyn4UrKNT0Bra_uVD6mQmopA4eNOyOlkysaTylVxJL59kc7bEMXbwMaRi4ROfX6PPivIfkmS5dRNJPpsT54zGKb7lqxAjuBHFYVrurAKbxcRAdp44htFTIsS5IpfEsa1Ww9R73Zat63q329PtOlkTp2s3ur1Or9PSG23DsDu96zp5ocLqjZ7RbnV6yDZ00zY6dYJbiJPyqPigqu_q9T_K4koq)

## Datastore Modes & Provisioning Matrix

| `datastore_mode` | `k8s_distro` | `server_count` | External DB Server Created? | Datastore & Volume Architecture |
| :--- | :---: | :---: | :---: | :--- |
| **`embedded`** (Default K3s) | `k3s` | **1** | ❌ **No** | Single control plane node with embedded SQLite/kine on a 10GB Hetzner Volume (`/var/lib/rancher`). Enforces static private IP (`10.0.1.10`). |
| **`embedded`** (RKE2 HA) | `rke2` | **3+ (Enforced)** | ❌ **No** | 3+ control plane nodes forming an **embedded etcd HA cluster** (Quorum: 2/3). Dedicated 10GB Hetzner Volume (`/var/lib/rancher`) attached per node. |
| **`external`** | `k3s` / `rke2` | **1+** | ✅ **Yes** | 1 dedicated PostgreSQL database server (`hcloud_server.datastore`) with a 10GB Hetzner Volume (`/var/lib/postgresql`). Control plane servers are stateless with dynamic IPs. |

> [!IMPORTANT]  
> **RKE2 Production HA Enforcement**:  
> RKE2 (`k8s_distro = "rke2"`) is an enterprise distribution intended exclusively for HA production use and **enforces `server_count >= 3`**. For single-node development or lightweight clusters (`server_count = 1`), use `k8s_distro = "k3s"`.

## Estimated Infrastructure Cost (Infracost)

*Prices based on Hetzner Cloud EU location (`nbg1` / `fsn1`) standard rates (`cx23` @ €3.85/mo, `lb11` @ €5.35/mo, Volumes @ €0.048/GB/mo).*

| Scenario | Server Nodes | Load Balancer | Volumes | Private Net / FW | Estimated Total Monthly Cost |
| :--- | :--- | :--- | :--- | :---: | :---: |
| **Scenario 1: Single-Node K3s Embedded** (`k3s`, `server_count=1`, `embedded`) | 1x `cx23` (€3.85) | 1x `lb11` (€5.35) | 1x 10GB (€0.48) | €0.00 | **~€9.68 / mo** (~$10.60) |
| **Scenario 2: Multi-Node RKE2 Production HA** (`rke2`, `server_count=3`, `embedded`) | 3x `cx23` (€11.55) | 1x `lb11` (€5.35) | 3x 10GB (€1.44) | €0.00 | **~€18.34 / mo** (~$20.10) |
| **Scenario 3a: Single-Node External DB** (`k3s`/`rke2`, `server_count=1`, `external`) | 1x `cx23` CP + 1x `cx23` DB (€7.70) | 1x `lb11` (€5.35) | 1x 10GB (€0.48) | €0.00 | **~€13.53 / mo** (~$14.80) |
| **Scenario 3b: Multi-Node HA External DB** (`k3s`/`rke2`, `server_count=3`, `external`) | 3x `cx23` CP + 1x `cx23` DB (€15.40) | 1x `lb11` (€5.35) | 1x 10GB (€0.48) | €0.00 | **~€21.23 / mo** (~$23.30) |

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

| Name | Source | Version | Description |
| ---- | ------ | ------- | ----------- |
| <a name="module_k3s"></a> [k3s](#module\_k3s) | ./modules/k3s | n/a | K3s distribution cloud-init rendering and agent join commands |
| <a name="module_rke2"></a> [rke2](#module\_rke2) | ./modules/rke2 | n/a | RKE2 distribution cloud-init rendering, supervisor LB service (port 9345), and HA etcd validation |

## Resources

| Name | Type |
| ---- | ---- |
| [hcloud_firewall.k8s_fw](https://registry.terraform.io/providers/hetznercloud/hcloud/latest/docs/resources/firewall) | resource |
| [hcloud_load_balancer.k8s_lb](https://registry.terraform.io/providers/hetznercloud/hcloud/latest/docs/resources/load_balancer) | resource |
| [hcloud_load_balancer_network.k8s_lb_net](https://registry.terraform.io/providers/hetznercloud/hcloud/latest/docs/resources/load_balancer_network) | resource |
| [hcloud_load_balancer_service.k8s_lb_api](https://registry.terraform.io/providers/hetznercloud/hcloud/latest/docs/resources/load_balancer_service) | resource |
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
