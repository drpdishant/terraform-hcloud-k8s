# Test Configuration: Talos Linux HA Control Plane with Sidero Omni Management Platform
# Distribution: Talos Linux
# Datastore: Embedded etcd HA Quorum
# Platform: Sidero Omni Management Server with 20GB persistent volume and Dex OIDC
# Ports: Talos API (port 50000), K8s API (port 6443), Omni UI (port 443), Registration (port 8090)

cluster_name         = "test-talos-omni"
location             = "nbg1"
server_type          = "cx23"
k8s_distro           = "talos"
server_count         = 3
datastore_mode       = "embedded"
k8s_data_volume_size = 10
talos_version        = "v1.8.0"

# Sidero Omni Platform Configuration
enable_omni          = true
omni_server_type     = "cx23"
omni_volume_size     = 20
omni_auth_provider   = "dex"
omni_admin_email     = "admin@omni.internal"

# Provide Hetzner Cloud API Token via environment variable (TF_VAR_hcloud_token) or uncomment below:
# hcloud_token = "your-hetzner-cloud-api-token"
