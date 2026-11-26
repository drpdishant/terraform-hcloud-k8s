variable "cluster_name" {
  description = "Unique cluster name used by Karpenter to scope managed Hetzner servers"
  type        = string
}

variable "hcloud_token" {
  description = "Hetzner Cloud API token"
  type        = string
  sensitive   = true
}

variable "k8s_distro" {
  description = "Kubernetes distribution ('k3s', 'rke2', or 'talos')"
  type        = string
}

variable "talos_version" {
  description = "Talos Linux version for HCloudNodeClass imageSelector"
  type        = string
  default     = "v1.14.5"
}

variable "os_image" {
  description = "Base OS image name for Ubuntu-based distros (k3s/rke2)"
  type        = string
  default     = "ubuntu-24.04"
}

variable "location" {
  description = "Hetzner Cloud location (e.g., fsn1, nbg1, hel1)"
  type        = string
}

variable "network_id" {
  description = "Hetzner Cloud private network ID"
  type        = string
}

variable "firewall_id" {
  description = "Hetzner Cloud firewall ID"
  type        = string
}

variable "ssh_key_id" {
  description = "Hetzner Cloud SSH key ID"
  type        = string
}

variable "karpenter_version" {
  description = "karpenter-provider-hetzner Helm chart version (e.g., v3.1.0)"
  type        = string
  default     = "v3.1.0"
}

variable "cp_ip" {
  description = "Public IP of the first control plane node (for K3s/RKE2 kubeconfig fetch)"
  type        = string
}

variable "lb_ip" {
  description = "Public IP of the Kubernetes API Load Balancer"
  type        = string
}

variable "kubeconfig_raw" {
  description = "Raw kubeconfig content (for Talos clusters)"
  type        = string
  default     = ""
  sensitive   = true
}

variable "ssh_private_key" {
  description = "SSH private key PEM for fetching kubeconfig on K3s/RKE2"
  type        = string
  default     = ""
  sensitive   = true
}

variable "group_metadata" {
  description = "Per-group worker metadata from module.worker.group_metadata"
  type = map(object({
    node_type = string
    min_count = number
    max_count = number
    labels    = map(string)
    taints    = list(string)
    taint_objects = list(object({
      key    = string
      value  = string
      effect = string
    }))
  }))
}

variable "group_user_data" {
  description = "Per-group rendered user_data from module.worker.group_user_data"
  type        = map(string)
  sensitive   = true
}
