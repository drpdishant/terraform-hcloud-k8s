# Optional Hetzner Robot Dedicated Server Onboarding (Talos via vSwitch or KubeSpan, standalone or Omni-managed)
module "robot_worker" {
  count  = !var.omni_only && var.enable_robot_workers && var.k8s_distro == "talos" && (!local.is_omni_talos || local.use_omni_provider) && length(var.robot_servers) > 0 ? 1 : 0
  source = "./modules/robot-worker"

  cluster_prefix                         = local.cluster_prefix
  cluster_name                           = var.cluster_name
  k8s_network_id                         = tostring(hcloud_network.k8s_net.id)
  k8s_network_cidr                       = var.network_cidr
  vswitch_id                             = var.robot_vswitch_id
  vswitch_vlan                           = var.robot_vswitch_vlan
  vswitch_subnet_cidr                    = var.robot_vswitch_subnet_cidr
  ssh_public_key                         = var.ssh_public_key != "" ? var.ssh_public_key : tls_private_key.cluster_ssh[0].public_key_openssh
  ssh_private_key                        = var.ssh_public_key == "" ? tls_private_key.cluster_ssh[0].private_key_openssh : ""
  load_balancer_ip                       = hcloud_load_balancer.k8s_lb[0].ipv4
  talos_version                          = var.talos_version
  talos_schematic_id                     = var.robot_talos_schematic_id != "" ? var.robot_talos_schematic_id : var.talos_schematic_id
  talos_machine_secrets                  = local.use_omni_provider ? null : module.talos[0].machine_secrets
  talos_client_configuration             = local.use_omni_provider ? null : module.talos[0].client_configuration
  talos_config                           = local.use_omni_provider ? "" : data.talos_client_configuration.this[0].talos_config
  use_omni                               = local.use_omni_provider
  omni_join_configs                      = local.use_omni_provider ? { for k, cfg in data.omni_machine_join_config.robot : k => cfg.config } : {}
  enable_hcloud_ccm                      = var.enable_hcloud_ccm
  use_vswitch                            = var.robot_use_vswitch && alltrue([for _, s in var.robot_servers : s.private_ip != ""])
  enable_kubespan                        = var.enable_kubespan
  kubespan_mtu                           = var.kubespan_mtu
  kubespan_advertise_kubernetes_networks = var.kubespan_advertise_kubernetes_networks
  ephemeral_min_size                     = var.robot_ephemeral_min_size
  ephemeral_max_size                     = var.robot_ephemeral_max_size
  user_volumes                           = var.robot_user_volumes
  robot_servers                          = var.robot_servers

  depends_on = [
    hcloud_network_subnet.k8s_subnet,
    talos_machine_bootstrap.this,
    null_resource.cilium
  ]
}
