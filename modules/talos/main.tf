# Talos Linux API Load Balancer Service (Port 50000)
resource "hcloud_load_balancer_service" "k8s_lb_talos_api" {
  load_balancer_id = var.load_balancer_id
  protocol         = "tcp"
  listen_port      = 50000
  destination_port = 50000

  health_check {
    protocol = "tcp"
    port     = 50000
    interval = 10
    timeout  = 5
    retries  = 3
  }
}

locals {
  user_data = [
    for i in range(var.server_count) : templatefile("${path.module}/templates/cloud-init-talos-server.yaml.tftpl", {
      cluster_name     = var.cluster_name
      cluster_token    = var.cluster_token
      load_balancer_ip = var.load_balancer_ip
      enable_omni      = var.enable_omni
      omni_ip          = var.omni_ip
      node_index       = i
    })
  ]
}
