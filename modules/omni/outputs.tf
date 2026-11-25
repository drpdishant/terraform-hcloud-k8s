output "server_name" {
  description = "Sidero Omni Server name"
  value       = hcloud_server.omni_server.name
}

output "public_ip" {
  description = "Public IP address of Sidero Omni Server"
  value       = hcloud_server.omni_server.ipv4_address
}

output "private_ip" {
  description = "Private IP address of Sidero Omni Server"
  value       = tolist(hcloud_server.omni_server.network)[0].ip
}

output "web_ui_url" {
  description = "Web Management Console URL for Sidero Omni"
  value       = "https://${hcloud_server.omni_server.ipv4_address}"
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
  description = "Local path to the extracted Omni SideroLink join config YAML (when omni_auth_provider = 'dex')"
  value       = var.omni_auth_provider == "dex" ? "${path.root}/tests/.tmp/omni-${var.cluster_prefix}/omni-join-config.yaml" : ""
}

output "init_token_path" {
  description = "Local path to the extracted Omni SideroLink init-token (when omni_auth_provider = 'dex')"
  value       = var.omni_auth_provider == "dex" ? "${path.root}/tests/.tmp/omni-${var.cluster_prefix}/omni-init-token.txt" : ""
}
