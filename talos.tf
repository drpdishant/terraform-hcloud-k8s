# Bootstrap standalone Talos cluster and retrieve talosconfig/kubeconfig when Omni is disabled
resource "talos_machine_bootstrap" "this" {
  count = var.k8s_distro == "talos" && !var.enable_omni ? 1 : 0

  node                 = hcloud_server.k8s_server[0].ipv4_address
  endpoint             = hcloud_load_balancer.k8s_lb.ipv4
  client_configuration = module.talos[0].client_configuration

  depends_on = [
    hcloud_load_balancer_target.k8s_lb_target,
    module.talos
  ]
}

data "talos_client_configuration" "this" {
  count = var.k8s_distro == "talos" && !var.enable_omni ? 1 : 0

  cluster_name         = var.cluster_name
  client_configuration = module.talos[0].client_configuration
  endpoints            = [hcloud_load_balancer.k8s_lb.ipv4]
  nodes                = concat(hcloud_server.k8s_server[*].ipv4_address, [for w in hcloud_server.k8s_worker : w.ipv4_address])
}

resource "talos_cluster_kubeconfig" "this" {
  count = var.k8s_distro == "talos" && !var.enable_omni ? 1 : 0

  node                 = hcloud_server.k8s_server[0].ipv4_address
  endpoint             = hcloud_load_balancer.k8s_lb.ipv4
  client_configuration = module.talos[0].client_configuration

  depends_on = [talos_machine_bootstrap.this]
}
