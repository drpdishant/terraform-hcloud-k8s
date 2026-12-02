resource "random_password" "cluster_token" {
  length  = 32
  special = false
  keepers = {
    k8s_distro = var.k8s_distro
  }
}

resource "random_password" "db_password" {
  length  = 24
  special = false
  keepers = {
    k8s_distro = var.k8s_distro
  }
}

resource "random_id" "cluster_id" {
  byte_length = 3
}

locals {
  cluster_prefix         = "${var.cluster_name}-${random_id.cluster_id.hex}"
  k8s_cluster_token      = var.cluster_token != "" ? var.cluster_token : random_password.cluster_token.result
  k8s_db_password        = var.db_password != "" ? var.db_password : random_password.db_password.result
  use_external_datastore = var.datastore_mode == "external" && !var.omni_only
  use_static_ip          = var.server_count == 1 && !local.use_external_datastore
}

# SSH Key Management
resource "tls_private_key" "cluster_ssh" {
  count     = var.ssh_public_key == "" ? 1 : 0
  algorithm = "ED25519"
}

resource "hcloud_ssh_key" "main" {
  name       = "${local.cluster_prefix}-ssh-key"
  public_key = var.ssh_public_key != "" ? var.ssh_public_key : tls_private_key.cluster_ssh[0].public_key_openssh
}

# Private Network & Subnet
resource "hcloud_network" "k8s_net" {
  name     = "${local.cluster_prefix}-net"
  ip_range = var.network_cidr
}

resource "hcloud_network_subnet" "k8s_subnet" {
  network_id   = hcloud_network.k8s_net.id
  type         = "cloud"
  network_zone = "eu-central"
  ip_range     = var.subnetwork_cidr
}

# Firewall Security Rules
resource "hcloud_firewall" "k8s_fw" {
  name = "${local.cluster_prefix}-fw"

  # SSH Access
  rule {
    direction  = "in"
    protocol   = "tcp"
    port       = "22"
    source_ips = ["0.0.0.0/0", "::/0"]
  }

  # Kubernetes API Access (Port 6443)
  rule {
    direction  = "in"
    protocol   = "tcp"
    port       = "6443"
    source_ips = ["0.0.0.0/0", "::/0"]
  }

  # RKE2 Supervisor Access (Port 9345)
  rule {
    direction  = "in"
    protocol   = "tcp"
    port       = "9345"
    source_ips = ["0.0.0.0/0", "::/0"]
  }

  # Talos Linux API Access (Port 50000 & 50001)
  rule {
    direction  = "in"
    protocol   = "tcp"
    port       = "50000"
    source_ips = ["0.0.0.0/0", "::/0"]
  }

  rule {
    direction  = "in"
    protocol   = "tcp"
    port       = "50001"
    source_ips = ["0.0.0.0/0", "::/0"]
  }

  # Sidero Omni Web UI & API (Port 80 & 443)
  rule {
    direction  = "in"
    protocol   = "tcp"
    port       = "80"
    source_ips = ["0.0.0.0/0", "::/0"]
  }

  rule {
    direction  = "in"
    protocol   = "tcp"
    port       = "443"
    source_ips = ["0.0.0.0/0", "::/0"]
  }

  # Sidero Omni Machine Registration & WireGuard Tunnels (Port 8090, 8091 & 8100)
  rule {
    direction  = "in"
    protocol   = "tcp"
    port       = "8090"
    source_ips = ["0.0.0.0/0", "::/0"]
  }

  rule {
    direction  = "in"
    protocol   = "tcp"
    port       = "8091"
    source_ips = ["0.0.0.0/0", "::/0"]
  }

  rule {
    direction  = "in"
    protocol   = "tcp"
    port       = "8100"
    source_ips = ["0.0.0.0/0", "::/0"]
  }

  # Dex OIDC Identity Provider (Port 8443 - Cloudflare-compatible HTTPS port)
  rule {
    direction  = "in"
    protocol   = "tcp"
    port       = "8443"
    source_ips = ["0.0.0.0/0", "::/0"]
  }

  # SideroLink WireGuard Tunnel (UDP Port 50180)
  rule {
    direction  = "in"
    protocol   = "udp"
    port       = "50180"
    source_ips = ["0.0.0.0/0", "::/0"]
  }

  # Talos KubeSpan WireGuard Mesh (UDP Port 51820)
  dynamic "rule" {
    for_each = var.enable_kubespan ? [1] : []
    content {
      direction  = "in"
      protocol   = "udp"
      port       = "51820"
      source_ips = ["0.0.0.0/0", "::/0"]
    }
  }

  # Allow all internal traffic within the private network CIDR
  rule {
    direction  = "in"
    protocol   = "tcp"
    port       = "any"
    source_ips = [var.network_cidr]
  }

  rule {
    direction  = "in"
    protocol   = "udp"
    port       = "any"
    source_ips = [var.network_cidr]
  }

  rule {
    direction  = "in"
    protocol   = "icmp"
    source_ips = [var.network_cidr]
  }
}
