output "server_name" {
  description = "Sidero Omni Server name"
  value       = hcloud_server.omni_server.name
}

output "public_ip" {
  description = "Stable Load Balancer IPv4 address for Sidero Omni"
  value       = hcloud_load_balancer.omni_lb.ipv4
}

output "server_public_ip" {
  description = "Persistent Primary IPv4 address of the Sidero Omni server (used for WireGuard UDP 50180)"
  value       = hcloud_primary_ip.omni_ipv4.ip_address
}

output "endpoint" {
  description = "Stable Sidero Omni endpoint (custom domain if set, otherwise Load Balancer IPv4)"
  value       = local.omni_endpoint
}

output "private_ip" {
  description = "Private IP address of Sidero Omni Server"
  value       = try(tolist(hcloud_server.omni_server.network)[0].ip, null)
}

output "web_ui_url" {
  description = "Web Management Console URL for Sidero Omni (served via Load Balancer)"
  value       = "https://${local.omni_endpoint}"
}

output "admin_credentials" {
  description = "Admin login credentials for Sidero Omni & Dex OIDC"
  value = {
    email    = var.omni_admin_email
    password = local.admin_password
  }
  sensitive = true
}

output "join_config_path" {
  description = "Local path to the extracted Omni SideroLink join config YAML (when omni_auth_provider = 'dex' and omni_only = false)"
  value       = !var.omni_only && var.omni_auth_provider == "dex" ? "${path.root}/tests/.tmp/omni-${var.cluster_prefix}/omni-join-config.yaml" : ""
}

output "init_token_path" {
  description = "Local path to the extracted Omni SideroLink init-token (when omni_auth_provider = 'dex' and omni_only = false)"
  value       = !var.omni_only && var.omni_auth_provider == "dex" ? "${path.root}/tests/.tmp/omni-${var.cluster_prefix}/omni-init-token.txt" : ""
}
