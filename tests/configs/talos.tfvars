# Test Configuration: Talos Linux HA Control Plane (Standalone)
# Distribution: Talos Linux
# Datastore: Embedded etcd HA Quorum
# Ports: Talos API (port 50000), Kubernetes API (port 6443)
# Use case: Secure immutable Linux OS managed via talosctl

cluster_name         = "test-talos"
location             = "nbg1"
server_type          = "cx23"
k8s_distro           = "talos"
server_count         = 3
datastore_mode       = "embedded"
k8s_data_volume_size = 10
talos_version        = "v1.8.0"
enable_omni          = false

# Provide Hetzner Cloud API Token via environment variable (TF_VAR_hcloud_token) or uncomment below:
# hcloud_token = "your-hetzner-cloud-api-token"
