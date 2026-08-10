# Dedicated Hetzner Volume for Sidero Omni Data & State Persistence
resource "hcloud_volume" "omni_data_vol" {
  name      = "${var.cluster_prefix}-omni-data-vol"
  size      = var.omni_volume_size
  location  = var.location
  format    = "ext4"
  automount = false
}

resource "random_id" "omni_id" {
  byte_length = 2
  keepers = {
    cluster_prefix = var.cluster_prefix
  }
}

# Sidero Omni Management Server Instance
resource "hcloud_server" "omni_server" {
  name         = "${var.cluster_prefix}-omni-${random_id.omni_id.hex}"
  server_type  = var.omni_server_type
  image        = var.os_image
  location     = var.location
  ssh_keys     = [var.ssh_key_id]
  firewall_ids = [var.firewall_id]

  network {
    network_id = var.network_id
  }

  user_data = templatefile("${path.module}/templates/cloud-init-omni.yaml.tftpl", {
    omni_volume_id = hcloud_volume.omni_data_vol.id
    cluster_prefix = var.cluster_prefix
    subnet_cidr    = var.subnetwork_cidr
  })
}

resource "hcloud_volume_attachment" "omni_data_vol_attach" {
  volume_id = hcloud_volume.omni_data_vol.id
  server_id = hcloud_server.omni_server.id
  automount = false
}
