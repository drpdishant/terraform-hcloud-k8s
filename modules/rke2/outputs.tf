output "user_data" {
  description = "Rendered cloud-init user_data scripts for each control plane node"
  value       = local.user_data
}

output "supervisor_service_id" {
  description = "ID of RKE2 Supervisor LB service"
  value       = hcloud_load_balancer_service.k8s_lb_rke2_supervisor.id
}

output "kubeconfig_command" {
  description = "Command template function string to fetch kubeconfig from primary server"
  value       = "cat /etc/rancher/rke2/rke2.yaml"
}

output "agent_join_command" {
  description = "Full command to join a worker node (agent) to the cluster via Load Balancer"
  value       = "curl -sfL https://get.rke2.io | RKE2_URL=https://${var.load_balancer_ip}:9345 RKE2_TOKEN=${var.cluster_token} sh -s - agent"
  sensitive   = true
}

output "agent_task_command" {
  description = "Go-task command format to launch an agent node using Incus"
  value       = "RKE2_SERVER=https://${var.load_balancer_ip}:9345 RKE2_TOKEN=${var.cluster_token} task incus:rke2-agent-up"
  sensitive   = true
}
