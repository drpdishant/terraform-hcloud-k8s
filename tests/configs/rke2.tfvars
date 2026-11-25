# Test Configuration: RKE2 High Availability Production Cluster
# Distribution: RKE2
# Datastore: Embedded etcd HA Quorum (Enforced: server_count >= 3)
# Use case: Enterprise HA control plane with RKE2 supervisor LB (port 9345) and dedicated volumes

cluster_name         = "test-rke2"
location             = "nbg1"
server_type          = "cx23"
k8s_distro           = "rke2"
server_count         = 3
datastore_mode       = "embedded"
k8s_data_volume_size = 10
k8s_version          = "v1.30.3+rke2r1"
flannel_backend      = "wireguard-native"

# Provide Hetzner Cloud API Token via environment variable (TF_VAR_hcloud_token) or uncomment below:
# hcloud_token = "your-hetzner-cloud-api-token"
