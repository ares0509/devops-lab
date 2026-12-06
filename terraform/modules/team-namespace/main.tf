# Reusable module: one call = one team namespace with quota, defaults, PSA labels and RBAC.
# Called with for_each from envs/local to create N near-identical tenants.

resource "kubernetes_namespace_v1" "this" {
  metadata {
    name = var.name
    labels = merge(var.labels, {
      "team"                               = var.name
      "pod-security.kubernetes.io/enforce" = var.pod_security_level
      "pod-security.kubernetes.io/warn"    = "restricted"
      "app.kubernetes.io/managed-by"       = "terraform"
    })
  }
}

resource "kubernetes_resource_quota_v1" "this" {
  metadata {
    name      = "${var.name}-quota"
    namespace = kubernetes_namespace_v1.this.metadata[0].name # implicit dependency via reference
  }
  spec {
    hard = {
      "requests.cpu"    = var.quota.requests_cpu
      "requests.memory" = var.quota.requests_memory
      "limits.cpu"      = var.quota.limits_cpu
      "limits.memory"   = var.quota.limits_memory
      "pods"            = var.quota.pods
    }
  }
}

resource "kubernetes_limit_range_v1" "this" {
  metadata {
    name      = "${var.name}-defaults"
    namespace = kubernetes_namespace_v1.this.metadata[0].name
  }
  spec {
    limit {
      type            = "Container"
      default         = { cpu = "200m", memory = "128Mi" }
      default_request = { cpu = "50m", memory = "64Mi" }
    }
  }
}

# Give the team's group "edit" inside its own namespace only.
resource "kubernetes_role_binding_v1" "editors" {
  count = var.editor_group == null ? 0 : 1 # optional resource pattern
  metadata {
    name      = "${var.name}-editors"
    namespace = kubernetes_namespace_v1.this.metadata[0].name
  }
  role_ref {
    api_group = "rbac.authorization.k8s.io"
    kind      = "ClusterRole"
    name      = "edit"
  }
  subject {
    kind      = "Group"
    name      = var.editor_group
    api_group = "rbac.authorization.k8s.io"
  }
}
