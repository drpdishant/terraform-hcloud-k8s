variable "cluster_prefix" {
  description = "Cluster prefix string for naming resources"
  type        = string
}

variable "location" {
  description = "Hetzner Cloud datacenter location"
  type        = string
}

variable "omni_server_type" {
  description = "Server type for Sidero Omni management server"
  type        = string
  default     = "cx23"
}

variable "os_image" {
  description = "Base OS image for Hetzner Cloud instances"
  type        = string
  default     = "ubuntu-24.04"
}

variable "ssh_key_id" {
  description = "SSH Key ID for server authentication"
  type        = string
}

variable "firewall_id" {
  description = "Hetzner Firewall ID"
  type        = string
}

variable "network_id" {
  description = "Hetzner Private Network ID"
  type        = string
}

variable "subnetwork_cidr" {
  description = "Private Subnetwork CIDR"
  type        = string
}

variable "omni_volume_size" {
  description = "Size of persistent Hetzner Cloud Volume (in GB) for Sidero Omni data"
  type        = number
  default     = 20
}

variable "omni_admin_email" {
  description = "Admin user email address for Dex OIDC and Sidero Omni initial user"
  type        = string
  default     = "admin@omni.internal"
}

variable "omni_admin_password" {
  description = "Admin user password for Dex OIDC login (leave empty to auto-generate)"
  type        = string
  default     = ""
  sensitive   = true
}

variable "omni_gpg_private_key" {
  description = "Optional ASCII-armored OpenPGP private key (omni.asc) for Sidero Omni etcd encryption (leave empty to auto-generate once on the persistent volume)"
  type        = string
  default     = ""
  sensitive   = true
}

variable "omni_auth_provider" {
  description = "Authentication provider mode: 'dex' (inbuilt self-hosted Dex OIDC) or 'auth0'"
  type        = string
  default     = "dex"
}

variable "omni_auth0_domain" {
  description = "Auth0 domain URL (required if omni_auth_provider = 'auth0')"
  type        = string
  default     = ""
}

variable "omni_auth0_client_id" {
  description = "Auth0 Client ID (required if omni_auth_provider = 'auth0')"
  type        = string
  default     = ""
}

variable "omni_github_client_id" {
  description = "GitHub OAuth App Client ID for Omni Dex OIDC connector (leave empty to disable)"
  type        = string
  default     = ""
}

variable "omni_github_client_secret" {
  description = "GitHub OAuth App Client Secret for Omni Dex OIDC connector (leave empty to disable)"
  type        = string
  default     = ""
  sensitive   = true
}

variable "omni_github_orgs" {
  description = "Optional GitHub organizations and teams allowed to log in via Omni Dex"
  type = list(object({
    name  = string
    teams = optional(list(string), [])
  }))
  default = []
}

variable "omni_only" {
  description = "Skip automatic SideroLink init-token extraction (tokens can be created manually from the Omni UI)"
  type        = bool
  default     = false
}

variable "omni_domain" {
  description = "Optional custom DNS domain pointing to the Omni Load Balancer IP (defaults to LB IPv4 if empty)"
  type        = string
  default     = ""
}

variable "letsencrypt_email" {
  description = "Email address for Let's Encrypt ACME registration via Caddy (falls back to omni_admin_email if non-.internal)"
  type        = string
  default     = ""
}
