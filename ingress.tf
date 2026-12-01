# Register HTTP (80) and HTTPS (443) on the control plane Load Balancer (k8s_lb)
# forwarding to ingress controller NodePorts with Proxy Protocol enabled.

resource "hcloud_load_balancer_service" "k8s_lb_http" {
  count = !var.omni_only && var.enable_ingress ? 1 : 0

  load_balancer_id = hcloud_load_balancer.k8s_lb[0].id
  protocol         = "tcp"
  listen_port      = 80
  destination_port = var.ingress_http_nodeport
  proxyprotocol    = true

  health_check {
    protocol = "tcp"
    port     = var.ingress_http_nodeport
    interval = 10
    timeout  = 5
    retries  = 3
  }
}

resource "hcloud_load_balancer_service" "k8s_lb_https" {
  count = !var.omni_only && var.enable_ingress ? 1 : 0

  load_balancer_id = hcloud_load_balancer.k8s_lb[0].id
  protocol         = "tcp"
  listen_port      = 443
  destination_port = var.ingress_https_nodeport
  proxyprotocol    = true

  health_check {
    protocol = "tcp"
    port     = var.ingress_https_nodeport
    interval = 10
    timeout  = 5
    retries  = 3
  }
}
