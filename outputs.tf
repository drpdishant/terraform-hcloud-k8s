output "k3s_load_balancer_ip" {
  description = "Public IP address of the Hetzner Load Balancer for K8s API server (port 6443)"
  value       = hcloud_load_balancer.k3s_lb.ipv4
}

output "control_plane_servers" {
  description = "Control plane server details"
  value = [
    for server in hcloud_server.k3s_server : {
      name       = server.name
      public_ip  = server.ipv4_address
      private_ip = tolist(server.network)[0].ip
    }
  ]
}

output "datastore_server" {
  description = "PostgreSQL HA datastore server details (null if using embedded SQLite datastore)"
  value = local.use_external_datastore ? {
    name       = hcloud_server.datastore[0].name
    public_ip  = hcloud_server.datastore[0].ipv4_address
    private_ip = tolist(hcloud_server.datastore[0].network)[0].ip
  } : null
}

output "k3s_data_volume" {
  description = "Persistent Hetzner Cloud Volume details for embedded Kubernetes data persistence (null if using external datastore)"
  value = local.use_external_datastore ? null : {
    name       = hcloud_volume.k3s_data_vol[0].name
    size       = hcloud_volume.k3s_data_vol[0].size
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
  value       = "ssh root@${hcloud_server.k3s_server[0].ipv4_address} 'cat /etc/rancher/${var.k8s_distro}/${var.k8s_distro}.yaml' | sed 's/127.0.0.1/${hcloud_load_balancer.k3s_lb.ipv4}/g' > ~/.kube/config-${var.k8s_distro}-hetzner"
}

output "cluster_token" {
  description = "Bootstrap / Cluster join token for adding server or agent nodes"
  value       = local.k3s_cluster_token
  sensitive   = true
}

output "k3s_agent_join_command" {
  description = "Full command to join a worker node (agent) to the cluster via Load Balancer"
  value       = var.k8s_distro == "rke2" ? "curl -sfL https://get.rke2.io | RKE2_URL=https://${hcloud_load_balancer.k3s_lb.ipv4}:9345 RKE2_TOKEN=${local.k3s_cluster_token} sh -s - agent" : "curl -sfL https://get.k3s.io | K3S_URL=https://${hcloud_load_balancer.k3s_lb.ipv4}:6443 K3S_TOKEN=${local.k3s_cluster_token} sh -s - agent"
  sensitive   = true
}

output "k3s_agent_task_command" {
  description = "Go-task command format to launch an agent node using Incus"
  value       = var.k8s_distro == "rke2" ? "RKE2_SERVER=https://${hcloud_load_balancer.k3s_lb.ipv4}:9345 RKE2_TOKEN=${local.k3s_cluster_token} task incus:rke2-agent-up" : "K3S_SERVER=https://${hcloud_load_balancer.k3s_lb.ipv4}:6443 K3S_TOKEN=${local.k3s_cluster_token} task incus:k3s-agent-up"
  sensitive   = true
}
