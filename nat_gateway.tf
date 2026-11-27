# Optional NAT Gateway Server & Default Egress Route for Private-Only Workers
resource "hcloud_server" "nat_gw" {
  count = !var.omni_only && var.enable_nat_gateway && var.nat_gateway_mode == "dedicated" ? 1 : 0

  name         = "${local.cluster_prefix}-nat-gw"
  server_type  = "cx23"
  image        = "ubuntu-24.04"
  location     = var.location
  ssh_keys     = [hcloud_ssh_key.main.id]
  firewall_ids = [hcloud_firewall.k8s_fw.id]

  public_net {
    ipv4_enabled = true
    ipv6_enabled = false
  }

  network {
    network_id = hcloud_network.k8s_net.id
    ip         = cidrhost(var.subnetwork_cidr, 254)
  }

  user_data = <<-YAML
    #cloud-config
    package_update: true
    packages:
      - iptables-persistent
    write_files:
      - path: /etc/sysctl.d/99-nat.conf
        permissions: '0644'
        content: |
          net.ipv4.ip_forward=1
    runcmd:
      - sysctl -p /etc/sysctl.d/99-nat.conf
      - |
        PUB_IF=$(ip route show default | awk '/default/ {print $5; exit}')
        iptables -t nat -C POSTROUTING -s ${var.network_cidr} -o "$PUB_IF" -j MASQUERADE 2>/dev/null || \
          iptables -t nat -A POSTROUTING -s ${var.network_cidr} -o "$PUB_IF" -j MASQUERADE
        netfilter-persistent save
  YAML

  depends_on = [
    hcloud_network_subnet.k8s_subnet
  ]

  lifecycle {
    ignore_changes = [network]
  }
}

resource "hcloud_network_route" "nat_egress" {
  count = !var.omni_only && var.enable_nat_gateway ? 1 : 0

  network_id  = hcloud_network.k8s_net.id
  destination = "0.0.0.0/0"
  gateway     = var.nat_gateway_mode == "dedicated" ? cidrhost(var.subnetwork_cidr, 254) : tolist(hcloud_server.k8s_server[0].network)[0].ip

  depends_on = [
    hcloud_server.nat_gw,
    hcloud_server.k8s_server
  ]
}

# Control Plane NAT Masquerade DaemonSet when nat_gateway_mode = "control_plane"
resource "null_resource" "control_plane_nat" {
  count = !var.omni_only && var.enable_nat_gateway && var.nat_gateway_mode == "control_plane" && !(var.k8s_distro == "talos" && var.enable_omni) ? 1 : 0

  triggers = {
    nat_tf_sha   = filesha256("${path.module}/nat_gateway.tf")
    network_cidr = var.network_cidr
    server_id    = hcloud_server.k8s_server[0].id
  }

  provisioner "local-exec" {
    interpreter = ["bash", "-c"]
    environment = {
      K8S_DISTRO     = var.k8s_distro
      CP_IP          = hcloud_server.k8s_server[0].ipv4_address
      LB_IP          = hcloud_load_balancer.k8s_lb[0].ipv4
      NETWORK_CIDR   = var.network_cidr
      KUBECONFIG_RAW = var.k8s_distro == "talos" ? talos_cluster_kubeconfig.this[0].kubeconfig_raw : ""
      SSH_PRIV_KEY   = var.ssh_public_key == "" ? tls_private_key.cluster_ssh[0].private_key_pem : ""
    }
    command = <<-EOT
      set -euo pipefail
      TMP_DIR=$(mktemp -d)
      trap 'rm -rf "$TMP_DIR"' EXIT

      KC="$TMP_DIR/kubeconfig"
      if [ "$K8S_DISTRO" = "talos" ]; then
        printf '%s\n' "$KUBECONFIG_RAW" > "$KC"
      else
        SSH_OPTS="-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null"
        if [ -n "$SSH_PRIV_KEY" ]; then
          printf '%s\n' "$SSH_PRIV_KEY" > "$TMP_DIR/id_key"
          chmod 600 "$TMP_DIR/id_key"
          SSH_OPTS="$SSH_OPTS -i $TMP_DIR/id_key"
        fi
        REMOTE_KC=$([ "$K8S_DISTRO" = "k3s" ] && echo "/etc/rancher/k3s/k3s.yaml" || echo "/etc/rancher/rke2/rke2.yaml")
        for i in $(seq 1 30); do
          if ssh $SSH_OPTS "root@$CP_IP" "test -f $REMOTE_KC" 2>/dev/null; then
            ssh $SSH_OPTS "root@$CP_IP" "cat $REMOTE_KC" | sed "s/127.0.0.1/$LB_IP/g" > "$KC"
            break
          fi
          sleep 5
        done
      fi
      chmod 600 "$KC"

      export KUBECONFIG="$KC"
      until kubectl get nodes >/dev/null 2>&1; do
        sleep 3
      done

      cat <<YAML | kubectl apply -f -
apiVersion: apps/v1
kind: DaemonSet
metadata:
  name: control-plane-nat-gateway
  namespace: kube-system
  labels:
    app: control-plane-nat-gateway
spec:
  selector:
    matchLabels:
      app: control-plane-nat-gateway
  template:
    metadata:
      labels:
        app: control-plane-nat-gateway
    spec:
      hostNetwork: true
      dnsPolicy: Default
      nodeSelector:
        node-role.kubernetes.io/control-plane: ""
      tolerations:
        - operator: Exists
      containers:
        - name: nat-masquerade
          image: alpine:3.21
          command:
            - /bin/sh
            - -ec
            - |
              apk add --no-cache iptables >/dev/null
              sysctl -w net.ipv4.ip_forward=1 >/dev/null || true
              PUB_IF=\$(ip route show default | awk '/default/ {print \$5; exit}')
              while true; do
                iptables -t nat -C POSTROUTING -s "$NETWORK_CIDR" -o "\$PUB_IF" -j MASQUERADE 2>/dev/null || \
                  iptables -t nat -A POSTROUTING -s "$NETWORK_CIDR" -o "\$PUB_IF" -j MASQUERADE
                sleep 30
              done
          securityContext:
            privileged: true
            capabilities:
              add: ["NET_ADMIN", "NET_RAW"]
          resources:
            requests:
              cpu: "10m"
              memory: "16Mi"
YAML
    EOT
  }

  depends_on = [
    hcloud_server.k8s_server,
    talos_cluster_kubeconfig.this
  ]
}
