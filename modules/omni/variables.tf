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

variable "omni_auth0_enabled" {
  description = "Enable Auth0 authentication provider for Sidero Omni"
  type        = bool
  default     = true
}

variable "omni_auth0_domain" {
  description = "Auth0 domain URL for Sidero Omni authentication"
  type        = string
  default     = ""
}

variable "omni_auth0_client_id" {
  description = "Auth0 Client ID for Sidero Omni authentication"
  type        = string
  default     = ""
}

variable "omni_initial_users" {
  description = "Comma-separated list of initial administrator user emails for Sidero Omni"
  type        = string
  default     = "admin@example.com"
}
