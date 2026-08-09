variable "load_balancer_id" {
  description = "ID of the Hetzner Load Balancer"
  type        = string
}

variable "server_count" {
  description = "Number of control plane server nodes (requires >= 3 for RKE2 HA)"
  type        = number
}

variable "k8s_version" {
  description = "RKE2 release tag or update channel"
  type        = string
}

variable "flannel_backend" {
  description = "Flannel CNI backend overlay mode"
  type        = string
}

variable "cluster_token" {
  description = "Secret token used for cluster joining"
  type        = string
  sensitive   = true
}

variable "use_external_datastore" {
  description = "Whether an external PostgreSQL datastore is used"
  type        = bool
}

variable "datastore_server_ip" {
  description = "Private IP of external datastore server if external mode is enabled"
  type        = string
  default     = ""
}

variable "db_password" {
  description = "Password for PostgreSQL database if external mode is enabled"
  type        = string
  default     = ""
  sensitive   = true
}

variable "load_balancer_ip" {
  description = "IPv4 address of the Hetzner Load Balancer"
  type        = string
}

variable "k8s_data_volume_ids" {
  description = "List of volume IDs for embedded state persistence"
  type        = list(string)
  default     = []
}
