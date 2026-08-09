output "user_data" {
  description = "Rendered cloud-init user_data scripts for each control plane node"
  value       = local.user_data
}

output "kubeconfig_command" {
  description = "Command template function string to fetch kubeconfig from primary server"
  value       = "cat /etc/rancher/k3s/k3s.yaml"
}

output "agent_join_command" {
  description = "Full command to join a worker node (agent) to the cluster via Load Balancer"
  value       = "curl -sfL https://get.k3s.io | K3S_URL=https://${var.load_balancer_ip}:6443 K3S_TOKEN=${var.cluster_token} sh -s - agent"
  sensitive   = true
}

output "agent_task_command" {
  description = "Go-task command format to launch an agent node using Incus"
  value       = "K3S_SERVER=https://${var.load_balancer_ip}:6443 K3S_TOKEN=${var.cluster_token} task incus:k3s-agent-up"
  sensitive   = true
}
