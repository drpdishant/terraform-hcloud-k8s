# Test Configuration: Talos Linux HA Control Plane + Karpenter Hetzner Autoscaler
# Distribution: Talos Linux
# Datastore: Embedded etcd HA Quorum
# Ports: Talos API (port 50000), Kubernetes API (port 6443)
# Autoscaler: karpenter-provider-hetzner (HCloudNodeClass + NodePool)

cluster_name                 = "test-talos"
location                     = "fsn1"
server_type                  = "cx23"
k8s_distro                   = "talos"
server_count                 = 3
datastore_mode               = "embedded"
k8s_data_volume_size         = 10
talos_version                = "v1.14.5"
enable_omni                  = false
enable_worker_autoscaler     = true
enable_nat_gateway           = true
nat_gateway_mode             = "control_plane"
enable_hcloud_ccm            = true
enable_talos_disk_encryption = false
worker_autoscaler_provider   = "karpenter"
karpenter_version            = "v3.1.0"

worker_groups = {
  general = {
    count               = 0
    min_count           = 0
    max_count           = 3
    node_type           = "cx23"
    fallback_node_types = ["cpx22", "cx33"]
    volume_size         = 10
    labels              = { role = "general", tier = "app" }
    taints              = []
  }
  compute = {
    count       = 0
    min_count   = 0
    max_count   = 2
    node_type   = "cx23"
    volume_size = 0
    labels      = { role = "compute" }
    taints      = ["dedicated=compute:NoExecute"]
  }
}

# Provide Hetzner Cloud API Token via environment variable (TF_VAR_hcloud_token) or uncomment below:
# hcloud_token = "your-hetzner-cloud-api-token"
