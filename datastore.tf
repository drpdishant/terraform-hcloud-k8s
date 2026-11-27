resource "hcloud_volume" "datastore_vol" {
  count     = local.use_external_datastore ? 1 : 0
  name      = "${local.cluster_prefix}-${var.k8s_distro}-db-vol"
  size      = var.datastore_volume_size
  location  = var.location
  format    = "ext4"
  automount = false
}

resource "random_id" "datastore_id" {
  count       = local.use_external_datastore ? 1 : 0
  byte_length = 2
  keepers = {
    time       = timestamp()
    k8s_distro = var.k8s_distro
  }
}

resource "hcloud_server" "datastore" {
  count        = local.use_external_datastore ? 1 : 0
  name         = "${local.cluster_prefix}-db-${random_id.datastore_id[0].hex}"
  server_type  = var.datastore_type
  image        = var.os_image
  location     = var.location
  ssh_keys     = [hcloud_ssh_key.main.id]
  firewall_ids = [hcloud_firewall.k8s_fw.id]

  public_net {
    ipv4_enabled = true
    ipv6_enabled = false
  }

  network {
    network_id = hcloud_network.k8s_net.id
  }

  user_data = templatefile("${path.module}/templates/cloud-init-datastore.yaml.tftpl", {
    volume_id   = hcloud_volume.datastore_vol[0].id
    subnet_cidr = var.subnetwork_cidr
    db_password = local.k8s_db_password
  })

  depends_on = [
    hcloud_network_subnet.k8s_subnet
  ]
}

resource "hcloud_volume_attachment" "datastore_vol_attach" {
  count     = local.use_external_datastore ? 1 : 0
  volume_id = hcloud_volume.datastore_vol[0].id
  server_id = hcloud_server.datastore[0].id
  automount = false
}

# Dedicated Hetzner Volume for embedded Kubernetes state persistence (/var/lib/rancher)
resource "hcloud_volume" "k8s_data_vol" {
  count     = local.use_external_datastore || var.k8s_distro == "talos" || var.omni_only ? 0 : var.server_count
  name      = "${local.cluster_prefix}-${var.k8s_distro}-data-vol-${count.index + 1}"
  size      = var.k8s_data_volume_size
  location  = var.location
  format    = "ext4"
  automount = false
}

resource "hcloud_volume_attachment" "k8s_data_vol_attach" {
  count     = local.use_external_datastore || var.k8s_distro == "talos" || var.omni_only ? 0 : var.server_count
  volume_id = hcloud_volume.k8s_data_vol[count.index].id
  server_id = hcloud_server.k8s_server[count.index].id
  automount = false
}
