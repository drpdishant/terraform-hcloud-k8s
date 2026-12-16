variable "hcloud_token" {
  description = "Hetzner Cloud API token"
  type        = string
  sensitive   = true
}

variable "karpenter_hcloud_token" {
  description = "Optional separate Hetzner Cloud API token for Karpenter (falls back to hcloud_token if null)"
  type        = string
  default     = null
  sensitive   = true
}

variable "location" {
  description = "Hetzner Cloud datacenter location (e.g., nbg1, fsn1, hel1)"
  type        = string
  default     = "nbg1"
}

variable "cluster_name" {
  description = "Name prefix for all resources created in Hetzner Cloud"
  type        = string
  default     = "k8s-ha"
}

variable "server_type" {
  description = "Server type for Kubernetes control plane nodes (e.g., cx23, cpx21, cx21)"
  type        = string
  default     = "cx23"
}

variable "os_image" {
  description = "Base OS image for Hetzner Cloud instances (e.g., ubuntu-24.04, debian-12, rocky-9, almalinux-9, or a custom image ID)"
  type        = string
  default     = "ubuntu-24.04"
}

variable "datastore_type" {
  description = "Server type for the PostgreSQL HA datastore node"
  type        = string
  default     = "cx23"
}

variable "datastore_mode" {
  description = "Datastore mode when server_count = 1 ('embedded' for SQLite/etcd, 'external' for PostgreSQL server). Always 'external' for server_count > 1."
  type        = string
  default     = "embedded"
  validation {
    condition     = contains(["embedded", "external"], var.datastore_mode)
    error_message = "datastore_mode must be either 'embedded' or 'external'."
  }
}

variable "server_count" {
  description = "Number of Kubernetes control plane server nodes (K3s: 1+, RKE2: 3+ for HA production etcd)"
  type        = number
  default     = 1
  validation {
    condition     = var.server_count >= 1
    error_message = "server_count must be at least 1."
  }
}

variable "datastore_volume_size" {
  description = "Size of the Hetzner Cloud Volume (in GB) for PostgreSQL state persistence"
  type        = number
  default     = 10
}

variable "k8s_data_volume_size" {
  description = "Size of the Hetzner Cloud Volume (in GB) for embedded Kubernetes state persistence (/var/lib/rancher) when server_count = 1"
  type        = number
  default     = 10
}

variable "k8s_distro" {
  description = "Kubernetes server distribution ('k3s', 'rke2', or 'talos')"
  type        = string
  default     = "k3s"
  validation {
    condition     = contains(["k3s", "rke2", "talos"], var.k8s_distro)
    error_message = "k8s_distro must be one of 'k3s', 'rke2', or 'talos'."
  }
}

variable "k8s_version" {
  description = "Kubernetes release tag (e.g., v1.36.2+k3s1, v1.30.3+rke2r1, v1.30.0) or update channel (stable, latest)"
  type        = string
  default     = "v1.36.2+k3s1"
}

variable "talos_version" {
  description = "Talos Linux release version (e.g., v1.14.5)"
  type        = string
  default     = "v1.14.5"
}

variable "talos_schematic_id" {
  description = "Talos Image Factory schematic ID used by hcloud-talos/imager to build/upload the Hetzner snapshot"
  type        = string
  default     = "ce4c980550dd2ab1b17bbf2b08801c7eb59418eafe8f279833297925d67c7515"
}

variable "talos_image" {
  description = "Optional pre-existing Hetzner Cloud Snapshot ID or custom image for Talos Linux nodes (auto-built via hcloud-talos/imager if empty)"
  type        = string
  default     = ""
}

variable "enable_omni" {
  description = "Set to true to provision a dedicated Sidero Omni management server instance for Talos cluster management"
  type        = bool
  default     = false
}

variable "omni_only" {
  description = "Provision only the Sidero Omni management plane (LB, persistent volume, Primary IP, Omni/Dex, network, firewall) without any Kubernetes cluster nodes"
  type        = bool
  default     = false
}

variable "omni_server_type" {
  description = "Hetzner Cloud server type for the Sidero Omni management server"
  type        = string
  default     = "cx23"
}

variable "omni_volume_size" {
  description = "Size of the Hetzner Cloud Volume (in GB) for Sidero Omni data persistence"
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

variable "omni_domain" {
  description = "Optional custom DNS domain pointing to the Omni Load Balancer IP (defaults to LB IPv4 if empty)"
  type        = string
  default     = ""
}

variable "letsencrypt_email" {
  description = "Email address for Let's Encrypt ACME registration via Caddy when omni_domain is set"
  type        = string
  default     = ""
}

variable "omni_endpoint" {
  description = "Existing Sidero Omni SideroLink endpoint IP/hostname or URL (e.g., 'https://<OMNI_LB_IP>:8090' or '<OMNI_LB_IP>') when joining an external Omni control plane"
  type        = string
  default     = ""
}

variable "omni_join_token" {
  description = "SideroLink join token for registering Talos nodes with an existing external Omni control plane"
  type        = string
  default     = ""
  sensitive   = true
}

variable "omni_ca_cert" {
  description = "Optional PEM-encoded CA certificate for an existing external Omni server using a self-signed certificate"
  type        = string
  default     = ""
  sensitive   = true
}

variable "omni_service_account_key" {
  description = "Service account key for siderolabs/omni provider to declaratively join machines and create the Talos cluster in an existing Omni instance"
  type        = string
  default     = ""
  sensitive   = true
}

variable "omni_use_grpc_tunnel" {
  description = "Tunnel SideroLink WireGuard traffic over gRPC (useful behind HTTPS-only proxies such as Cloudflare)"
  type        = bool
  default     = false
}

variable "omni_insecure_skip_tls_verify" {
  description = "Skip TLS certificate verification when connecting the siderolabs/omni provider to Omni"
  type        = bool
  default     = false
}

variable "flannel_backend" {
  description = "Flannel CNI backend overlay mode (wireguard-native for NAT bypass & encryption, vxlan, or none)"
  type        = string
  default     = "wireguard-native"
}

variable "network_cidr" {
  description = "CIDR range for the private network"
  type        = string
  default     = "10.0.0.0/16"
}

variable "subnetwork_cidr" {
  description = "CIDR range for the private subnetwork"
  type        = string
  default     = "10.0.1.0/24"
}

variable "ssh_public_key" {
  description = "Public SSH key for node access. If left empty, a keypair will be generated dynamically."
  type        = string
  default     = ""
}

variable "cluster_token" {
  description = "Custom secret token used for Kubernetes node joining. If empty, a random token is generated."
  type        = string
  default     = ""
  sensitive   = true
}

variable "worker_groups" {
  description = "Map of worker node groups with configurable count, min_count, max_count, node_type, fallback_node_types, fallback_locations, volume_size (GB), Kubernetes labels, and taints"
  type = map(object({
    count                          = optional(number, 1)
    min_count                      = optional(number)
    max_count                      = optional(number)
    node_type                      = optional(string, "cx23")
    fallback_node_types            = optional(list(string), [])
    fallback_locations             = optional(list(string), [])
    volume_size                    = optional(number, 0)
    encrypt_volume                 = optional(bool, false)
    volume_name                    = optional(string, "data")
    volume_filesystem_type         = optional(string, "xfs")
    volume_encryption_key_provider = optional(string, "nodeID")
    volume_encryption_kms_endpoint = optional(string, "")
    volume_encryption_passphrase   = optional(string, "")
    volume_encryption_cipher       = optional(string, "")
    labels                         = optional(map(string), {})
    taints                         = optional(list(string), [])
  }))
  default = {}
}

variable "enable_worker_autoscaler" {
  description = "Deploy Kubernetes Cluster Autoscaler (Hetzner provider) to autoscale worker_groups between min_count and max_count"
  type        = bool
  default     = false
}

variable "cluster_autoscaler_version" {
  description = "Container image tag for registry.k8s.io/autoscaling/cluster-autoscaler"
  type        = string
  default     = "v1.36.2"
}

variable "worker_autoscaler_provider" {
  description = "Autoscaler implementation when enable_worker_autoscaler = true ('cluster-autoscaler' or 'karpenter')"
  type        = string
  default     = "cluster-autoscaler"
  validation {
    condition     = contains(["cluster-autoscaler", "karpenter"], var.worker_autoscaler_provider)
    error_message = "worker_autoscaler_provider must be 'cluster-autoscaler' or 'karpenter'."
  }
}

variable "karpenter_version" {
  description = "karpenter-provider-hetzner Helm chart version when worker_autoscaler_provider = 'karpenter'"
  type        = string
  default     = "v3.1.0"
}

variable "cilium_version" {
  description = "Cilium Helm chart version installed on Talos and K3s clusters"
  type        = string
  default     = "1.20.5"
}

variable "enable_flux_operator" {
  description = "Deploy controlplaneio-fluxcd/flux-operator as an omni_kubernetes_manifest on Omni-managed Talos clusters"
  type        = bool
  default     = false
}

variable "flux_operator_version" {
  description = "Optional Helm chart version for oci://ghcr.io/controlplaneio-fluxcd/charts/flux-operator (latest if empty)"
  type        = string
  default     = ""
}

variable "flux_operator_namespace" {
  description = "Kubernetes namespace where flux-operator is deployed"
  type        = string
  default     = "flux-system"
}

variable "omni_talos_cni" {
  description = "CNI used for Omni-managed Talos clusters ('flannel' or 'cilium')"
  type        = string
  default     = "flannel"
  validation {
    condition     = contains(["flannel", "cilium"], var.omni_talos_cni)
    error_message = "omni_talos_cni must be 'flannel' or 'cilium'."
  }
}

variable "enable_nat_gateway" {
  description = "Enable NAT gateway egress routing (0.0.0.0/0) so worker nodes can run without public IPv4 addresses"
  type        = bool
  default     = false
}

variable "nat_gateway_mode" {
  description = "NAT gateway architecture when enable_nat_gateway = true ('dedicated' for a dedicated NAT VM, or 'control_plane' to route worker egress through control plane nodes)"
  type        = string
  default     = "dedicated"
  validation {
    condition     = contains(["dedicated", "control_plane"], var.nat_gateway_mode)
    error_message = "nat_gateway_mode must be 'dedicated' or 'control_plane'."
  }
}

variable "enable_hcloud_ccm" {
  description = "Deploy Hetzner Cloud Controller Manager (hcloud-ccm) and CSI Driver (hcloud-csi) on standalone Talos clusters"
  type        = bool
  default     = true
}

variable "enable_hcloud_csi_encryption" {
  description = "Deploy a LUKS-encrypted StorageClass backed by a Secret (hcloud-csi-encryption) for hcloud-csi PVCs on Talos clusters"
  type        = bool
  default     = false
}

variable "hcloud_csi_encryption_passphrase" {
  description = "Passphrase for hcloud-csi LUKS encryption Secret (auto-generated if empty when enable_hcloud_csi_encryption = true)"
  type        = string
  default     = ""
  sensitive   = true
}

variable "hcloud_csi_encrypted_storage_class_name" {
  description = "Name of the LUKS-encrypted StorageClass created when enable_hcloud_csi_encryption = true"
  type        = string
  default     = "hcloud-volumes-encrypted"
}

variable "hcloud_csi_encrypted_storage_class_default" {
  description = "Mark the hcloud-csi LUKS-encrypted StorageClass as the default cluster StorageClass"
  type        = bool
  default     = false
}

variable "hcloud_ccm_args" {
  description = <<-EOT
    Extra command-line arguments for hcloud-cloud-controller-manager, merged into the Helm chart's `args` map.
    When null, the module disables the `cloud-node` and `cloud-node-lifecycle` controllers for Omni-managed
    Hetzner Robot workers when Robot API credentials are not available to HCCM: without them HCCM cannot
    match the bare-metal server and deletes its Kubernetes Node ("does not exist in the cloud provider").
    Set to {} to restore the chart defaults.
  EOT
  type        = map(string)
  default     = null
}

variable "enable_ingress" {
  description = "Register HTTP (80) and HTTPS (443) services on the control-plane Load Balancer"
  type        = bool
  default     = false
}

variable "ingress_http_nodeport" {
  description = "NodePort exposed by the ingress controller for HTTP traffic (targeted by LB port 80)"
  type        = number
  default     = 30080
}

variable "ingress_https_nodeport" {
  description = "NodePort exposed by the ingress controller for HTTPS traffic (targeted by LB port 443)"
  type        = number
  default     = 30443
}

variable "enable_talos_disk_encryption" {
  description = "Enable Talos LUKS2 system disk encryption (STATE and EPHEMERAL using nodeID key; only supported on fresh ISO/PXE installs, not pre-formatted hcloud snapshots)"
  type        = bool
  default     = false
}

variable "enable_talos_worker_ephemeral_encryption" {
  description = "Enable LUKS2 encryption via VolumeConfig for Talos worker EPHEMERAL (/var) partition only (compatible with hcloud-*.raw.xz snapshots where EPHEMERAL is unformatted)"
  type        = bool
  default     = false
}

variable "talos_worker_ephemeral_encryption_key_provider" {
  description = "Key provider for Talos worker EPHEMERAL LUKS2 encryption ('nodeID', 'kms', 'tpm', or 'static')"
  type        = string
  default     = "nodeID"
  validation {
    condition     = contains(["nodeID", "kms", "tpm", "static"], var.talos_worker_ephemeral_encryption_key_provider)
    error_message = "talos_worker_ephemeral_encryption_key_provider must be one of 'nodeID', 'kms', 'tpm', or 'static'."
  }
}

variable "talos_worker_ephemeral_encryption_kms_endpoint" {
  description = "KMS endpoint URL (e.g., https://kms.example.com:4443) when talos_worker_ephemeral_encryption_key_provider = 'kms'"
  type        = string
  default     = ""
}

variable "talos_worker_ephemeral_encryption_passphrase" {
  description = "Static passphrase when talos_worker_ephemeral_encryption_key_provider = 'static'"
  type        = string
  default     = ""
  sensitive   = true
}

variable "enable_talos_kube_audit" {
  description = "Enable Kubernetes API server audit logging (/var/log/audit/kube/kube-apiserver.log) on Talos control-plane nodes"
  type        = bool
  default     = false
}

variable "talos_logging_destinations" {
  description = "Optional Talos machine.logging.destinations entries (e.g., [{ endpoint = \"tcp://wazuh-forwarder.monitoring.svc.cluster.local:5044\", format = \"json_lines\" }])"
  type = list(object({
    endpoint = string
    format   = optional(string, "json_lines")
  }))
  default = []
}

variable "enable_kubespan" {
  description = "Enable Talos KubeSpan WireGuard mesh (UDP 51820) and cluster discovery across nodes"
  type        = bool
  default     = false
}

variable "kubespan_mtu" {
  description = "MTU for the Talos KubeSpan WireGuard interface (1370 = 1450 Hetzner Cloud MTU - 80, or 1320 when combined with vSwitch 1400)"
  type        = number
  default     = 1370
}

variable "kubespan_advertise_kubernetes_networks" {
  description = "Advertise Kubernetes pod/service networks over KubeSpan (useful when nodes span NAT or non-vSwitch bare-metal)"
  type        = bool
  default     = false
}

variable "karpenter_placement_group_strategy" {
  description = "Hetzner placement group strategy for Karpenter HCloudNodeClass ('none' or 'spread'; note karpenter-provider-hetzner v3.1.0 has a label bug with 'spread')"
  type        = string
  default     = "none"
  validation {
    condition     = contains(["spread", "none"], var.karpenter_placement_group_strategy)
    error_message = "karpenter_placement_group_strategy must be 'spread' or 'none'."
  }
}

variable "karpenter_fallback_locations" {
  description = "Default fallback Hetzner Cloud locations (e.g., ['nbg1', 'hel1']) for Karpenter HCloudNodeClass when the primary location lacks capacity"
  type        = list(string)
  default     = []
}

variable "db_password" {
  description = "Custom password for PostgreSQL database. If empty, a random password is generated."
  type        = string
  default     = ""
  sensitive   = true
}

variable "enable_robot_workers" {
  description = "Enable onboarding Hetzner Robot dedicated servers onto the Talos cluster"
  type        = bool
  default     = false
}

variable "robot_use_vswitch" {
  description = "Bridge Hetzner Robot servers into hcloud_network via vSwitch (10.0.2.0/24). Set false to join via public IP + KubeSpan (requires enable_kubespan = true)."
  type        = bool
  default     = true
}

variable "robot_username" {
  description = "Hetzner Robot Webservice username (or set HETZNER_ROBOT_USER)"
  type        = string
  default     = ""
  sensitive   = true
}

variable "robot_password" {
  description = "Hetzner Robot Webservice password (or set HETZNER_ROBOT_PASSWORD)"
  type        = string
  default     = ""
  sensitive   = true
}

variable "robot_vswitch_id" {
  description = "Existing Hetzner Robot vSwitch ID (0 to create a new vSwitch)"
  type        = number
  default     = 0
}

variable "robot_vswitch_vlan" {
  description = "VLAN ID for the Robot vSwitch (4000-4091)"
  type        = number
  default     = 4000
}

variable "robot_vswitch_subnet_cidr" {
  description = "Private subnet CIDR dedicated to the Robot vSwitch inside network_cidr"
  type        = string
  default     = "10.0.2.0/24"
}

variable "robot_talos_schematic_id" {
  description = "Talos Image Factory schematic ID for Robot bare-metal servers (defaults to var.talos_schematic_id if empty)"
  type        = string
  default     = ""
}

variable "robot_ephemeral_max_size" {
  description = "Default maximum size for the Talos EPHEMERAL partition on target_disk across Robot servers (empty leaves EPHEMERAL uncapped)"
  type        = string
  default     = ""
}

variable "robot_ephemeral_min_size" {
  description = "Default minimum size for the Talos EPHEMERAL partition on target_disk when robot_ephemeral_max_size or per-server ephemeral_max_size is set"
  type        = string
  default     = "20GiB"
}

variable "robot_user_volumes" {
  description = "Default list of Talos UserVolumeConfig definitions applied to Robot servers unless overridden per server in robot_servers"
  type = list(object({
    name            = string
    disk_selector   = string
    min_size        = optional(string, "")
    max_size        = optional(string, "")
    grow            = optional(bool, true)
    filesystem_type = optional(string, "xfs")
    encryption = optional(object({
      provider   = optional(string, "luks2")
      cipher     = optional(string, "")
      block_size = optional(number, null)
      options    = optional(list(string), [])
      keys = optional(list(object({
        slot                        = optional(number, 0)
        node_id                     = optional(bool, false)
        tpm                         = optional(bool, false)
        tpm_check_secureboot_status = optional(bool, null)
        static_passphrase           = optional(string, "")
        kms_endpoint                = optional(string, "")
      })), [])
    }), null)
  }))
  default = []
}

variable "robot_servers" {
  description = "Map of Hetzner Robot dedicated servers to flash with Talos and join the cluster"
  type = map(object({
    server_number      = number
    public_ip          = string
    private_ip         = optional(string, "")
    interface          = optional(string, "eth0")
    target_disk        = optional(string, "/dev/nvme0n1")
    wipe_disks         = optional(list(string), [])
    labels             = optional(map(string), { workload = "llm", accelerator = "nvidia" })
    taints             = optional(list(string), ["nvidia.com/gpu=present:NoSchedule"])
    ephemeral_min_size = optional(string, "")
    ephemeral_max_size = optional(string, "")
    user_volumes = optional(list(object({
      name            = string
      disk_selector   = string
      min_size        = optional(string, "")
      max_size        = optional(string, "")
      grow            = optional(bool, true)
      filesystem_type = optional(string, "xfs")
      encryption = optional(object({
        provider   = optional(string, "luks2")
        cipher     = optional(string, "")
        block_size = optional(number, null)
        options    = optional(list(string), [])
        keys = optional(list(object({
          slot                        = optional(number, 0)
          node_id                     = optional(bool, false)
          tpm                         = optional(bool, false)
          tpm_check_secureboot_status = optional(bool, null)
          static_passphrase           = optional(string, "")
          kms_endpoint                = optional(string, "")
        })), [])
      }), null)
    })), [])
  }))
  default = {}
}
