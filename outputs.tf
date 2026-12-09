output "k8s_load_balancer_ip" {
  description = "Public IP address of the Hetzner Load Balancer for K8s API server (port 6443; null if omni_only = true)"
  value       = var.omni_only ? null : hcloud_load_balancer.k8s_lb[0].ipv4
}

output "control_plane_servers" {
  description = "Control plane server details"
  value = [
    for server in hcloud_server.k8s_server : {
      name       = server.name
      public_ip  = server.ipv4_address
      private_ip = try(tolist(server.network)[0].ip, null)
    }
  ]
}

output "datastore_server" {
  description = "PostgreSQL HA datastore server details (null if using embedded SQLite/etcd datastore)"
  value = local.use_external_datastore ? {
    name       = hcloud_server.datastore[0].name
    public_ip  = hcloud_server.datastore[0].ipv4_address
    private_ip = try(tolist(hcloud_server.datastore[0].network)[0].ip, null)
  } : null
}

output "k8s_data_volume" {
  description = "Persistent Hetzner Cloud Volume details for embedded Kubernetes data persistence (null if using external datastore, Talos, or omni_only)"
  value = local.use_external_datastore || var.k8s_distro == "talos" || var.omni_only ? null : {
    name       = hcloud_volume.k8s_data_vol[0].name
    size       = hcloud_volume.k8s_data_vol[0].size
    mount_path = "/var/lib/rancher"
  }
}

output "ssh_private_key" {
  description = "Auto-generated private SSH key (if no external public key was provided)"
  value       = var.ssh_public_key == "" ? tls_private_key.cluster_ssh[0].private_key_pem : "Using custom provided SSH public key."
  sensitive   = true
}

output "kubeconfig_command" {
  description = "Command to fetch kubeconfig from a control plane node and configure access via Load Balancer IP"
  value       = var.omni_only ? "N/A (omni_only = true)" : (var.k8s_distro == "talos" ? module.talos[0].kubeconfig_command : "ssh root@${hcloud_server.k8s_server[0].ipv4_address} '${var.k8s_distro == "k3s" ? module.k3s[0].kubeconfig_command : module.rke2[0].kubeconfig_command}' | sed 's/127.0.0.1/${hcloud_load_balancer.k8s_lb[0].ipv4}/g' > ~/.kube/config-${var.k8s_distro}-hetzner")
}

output "talosconfig_command" {
  description = "Command to generate and fetch talosctl configuration when using Talos Linux distribution"
  value       = var.omni_only ? "N/A (omni_only = true)" : (var.k8s_distro == "talos" ? module.talos[0].talosconfig_command : "N/A (Active distribution is ${var.k8s_distro})")
}

output "omni_server" {
  description = "Sidero Omni Management Server & Load Balancer details (null if enable_omni = false and omni_only = false)"
  value = var.enable_omni || var.omni_only ? {
    name              = module.omni[0].server_name
    public_ip         = module.omni[0].public_ip
    server_public_ip  = module.omni[0].server_public_ip
    endpoint          = module.omni[0].endpoint
    web_ui_url        = module.omni[0].web_ui_url
    admin_credentials = module.omni[0].admin_credentials
  } : null
  sensitive = true
}

output "cluster_token" {
  description = "Bootstrap / Cluster join token for adding server or agent nodes"
  value       = var.omni_only ? null : local.k8s_cluster_token
  sensitive   = true
}

output "agent_join_command" {
  description = "Full command to join a worker node (agent) to the cluster via Load Balancer"
  value       = var.omni_only ? "N/A (omni_only = true)" : (var.k8s_distro == "k3s" ? module.k3s[0].agent_join_command : (var.k8s_distro == "rke2" ? module.rke2[0].agent_join_command : module.talos[0].agent_join_command))
  sensitive   = true
}

output "agent_task_command" {
  description = "Go-task command format to launch an agent node using Incus"
  value       = var.omni_only ? "N/A (omni_only = true)" : (var.k8s_distro == "k3s" ? module.k3s[0].agent_task_command : (var.k8s_distro == "rke2" ? module.rke2[0].agent_task_command : module.talos[0].agent_task_command))
  sensitive   = true
}

output "worker_servers" {
  description = "Provisioned worker server details grouped by '<group>-<index>'"
  value = {
    for k, server in hcloud_server.k8s_worker : k => {
      name        = server.name
      group       = module.worker.workers[k].group
      node_type   = module.worker.workers[k].node_type
      volume_size = module.worker.workers[k].volume_size
      labels      = module.worker.workers[k].labels
      taints      = module.worker.workers[k].taints
      public_ip   = server.ipv4_address
      private_ip  = try(tolist(server.network)[0].ip, null)
    }
  }
}

output "talosconfig" {
  description = "Generated talosctl client configuration (for standalone Talos clusters)"
  value       = !var.omni_only && var.k8s_distro == "talos" && !local.is_omni_talos ? data.talos_client_configuration.this[0].talos_config : null
  sensitive   = true
}

output "kubeconfig" {
  description = "Generated Kubernetes kubeconfig (for standalone Talos clusters)"
  value       = !var.omni_only && var.k8s_distro == "talos" && !local.is_omni_talos ? talos_cluster_kubeconfig.this[0].kubeconfig_raw : null
  sensitive   = true
}

output "nat_gateway" {
  description = "NAT gateway details (null if enable_nat_gateway = false or omni_only = true)"
  value = !var.omni_only && var.enable_nat_gateway ? (
    var.nat_gateway_mode == "dedicated" ? {
      mode       = "dedicated"
      name       = hcloud_server.nat_gw[0].name
      public_ip  = hcloud_server.nat_gw[0].ipv4_address
      private_ip = try(tolist(hcloud_server.nat_gw[0].network)[0].ip, null)
      } : {
      mode       = "control_plane"
      name       = hcloud_server.k8s_server[0].name
      public_ip  = hcloud_server.k8s_server[0].ipv4_address
      private_ip = try(tolist(hcloud_server.k8s_server[0].network)[0].ip, null)
    }
  ) : null
}

output "robot_workers" {
  description = "Hetzner Robot vSwitch and onboarded dedicated worker node details (null if enable_robot_workers = false or omni_only = true)"
  value = !var.omni_only && var.enable_robot_workers && var.k8s_distro == "talos" && (!local.is_omni_talos || local.use_omni_provider) && length(var.robot_servers) > 0 ? {
    vswitch_id = module.robot_worker[0].vswitch_id
    nodes      = module.robot_worker[0].robot_nodes
  } : null
}

output "talos_snapshot_id" {
  description = "Hetzner Cloud snapshot/image ID for Talos Linux (either var.talos_image or auto-built imager_image.talos[0].image_id)"
  value       = !var.omni_only && var.k8s_distro == "talos" ? (var.talos_image != "" ? var.talos_image : try(imager_image.talos[0].image_id, null)) : null
}

output "hcloud_csi_encrypted_storage_class" {
  description = "Name of the LUKS-encrypted StorageClass created for hcloud-csi (null if enable_hcloud_csi_encryption = false)"
  value       = !var.omni_only && var.k8s_distro == "talos" && var.enable_hcloud_ccm && var.enable_hcloud_csi_encryption ? var.hcloud_csi_encrypted_storage_class_name : null
}

output "hcloud_csi_encryption_passphrase" {
  description = "Effective LUKS encryption passphrase for hcloud-csi (null if enable_hcloud_csi_encryption = false)"
  value       = !var.omni_only && var.k8s_distro == "talos" && var.enable_hcloud_ccm && var.enable_hcloud_csi_encryption ? local.effective_hcloud_csi_passphrase : null
  sensitive   = true
}
