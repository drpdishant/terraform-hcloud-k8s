output "user_data" {
  description = "Rendered machine config user_data scripts for each Talos control plane node"
  value       = local.user_data
  sensitive   = true
}

output "machine_secrets" {
  description = "Talos machine secrets for worker node configuration"
  value       = var.enable_omni ? null : talos_machine_secrets.this[0].machine_secrets
  sensitive   = true
}

output "client_configuration" {
  description = "Talos client configuration for talosctl/bootstrap"
  value       = var.enable_omni ? null : talos_machine_secrets.this[0].client_configuration
  sensitive   = true
}

output "kubeconfig_command" {
  description = "Command template to fetch kubeconfig using talosctl"
  value       = "talosctl --endpoints ${var.load_balancer_ip} kubeconfig ~/.kube/config-talos-hetzner"
}

output "talosconfig_command" {
  description = "Command to generate/configure talosctl endpoint access"
  value       = "talosctl config endpoint ${var.load_balancer_ip}"
}

output "agent_join_command" {
  description = "Full command to join a Talos worker node to the cluster"
  value       = "talosctl apply-config --insecure --nodes <AGENT_IP> --file worker.yaml"
  sensitive   = true
}

output "agent_task_command" {
  description = "Go-task command format to launch an agent node using Incus"
  value       = "TALOS_ENDPOINT=https://${var.load_balancer_ip}:50000 task incus:talos-agent-up"
  sensitive   = true
}
