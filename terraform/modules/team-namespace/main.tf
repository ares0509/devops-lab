# Reusable CHILD module: one call = one team namespace with its guard rails:
#   namespace (with Pod Security labels) + ResourceQuota + LimitRange + optional RoleBinding.
# Called with for_each from envs/local/main.tf to create N near-identical tenants.
# These are the same objects you created by hand with YAML in Phase 1 (quota.yaml, rbac/): the provider
# turns each resource block into the same API call `kubectl apply` would make.
#
# Every resource here is named "this": the usual name when a module has only one resource of that type.
# Full address from the root: module.team["boutique"].kubernetes_namespace_v1.this

resource "kubernetes_namespace_v1" "this" {
  # `metadata { }` is a NESTED BLOCK (no "="). It mirrors the YAML's metadata: section.
  metadata {
    name = var.name # an ARGUMENT: name = value
    # merge(a, b): combine maps, later wins on duplicate keys. Caller's labels + ours.
    labels = merge(var.labels, {
      "team"                               = var.name
      "pod-security.kubernetes.io/enforce" = var.pod_security_level # Pod Security Admission: reject violating pods
      "pod-security.kubernetes.io/warn"    = "restricted"           # also warn about anything not "restricted"
      "app.kubernetes.io/managed-by"       = "terraform"            # tells humans: don't kubectl edit this
    })
  }
}

resource "kubernetes_resource_quota_v1" "this" {
  metadata {
    name = "${var.name}-quota" # "${...}" = string interpolation, like C# $"{name}-quota"
    # A REFERENCE to another resource's attribute. It creates an implicit dependency: Terraform creates the
    # namespace first. Why metadata[0]? In this provider every nested block is a list, so [0] = the only one.
    namespace = kubernetes_namespace_v1.this.metadata[0].name # implicit dependency via reference
  }
  spec {
    hard = { # a map argument ("="), not a block
      "requests.cpu"    = var.quota.requests_cpu
      "requests.memory" = var.quota.requests_memory
      "limits.cpu"      = var.quota.limits_cpu
      "limits.memory"   = var.quota.limits_memory
      "pods"            = var.quota.pods
    }
  }
}

# Per-container defaults for containers that don't declare requests/limits (01-k8s-fundamentals section 4).
resource "kubernetes_limit_range_v1" "this" {
  metadata {
    name      = "${var.name}-defaults"
    namespace = kubernetes_namespace_v1.this.metadata[0].name
  }
  spec {
    limit {
      type            = "Container"
      default         = { cpu = "200m", memory = "128Mi" } # default LIMITS
      default_request = { cpu = "50m", memory = "64Mi" }   # default REQUESTS (YAML: defaultRequest)
    }
  }
}

# Give the team's group "edit" inside its own namespace only.
resource "kubernetes_role_binding_v1" "editors" {
  # count = how many copies: 0 or 1 here, a common pattern for an OPTIONAL resource.
  # condition ? a : b works like C#. With count the address gets an index: ...editors[0].
  count = var.editor_group == null ? 0 : 1 # optional resource pattern
  metadata {
    name      = "${var.name}-editors"
    namespace = kubernetes_namespace_v1.this.metadata[0].name
  }
  role_ref { # which permissions: the built-in ClusterRole "edit", granted only in this namespace
    api_group = "rbac.authorization.k8s.io"
    kind      = "ClusterRole"
    name      = "edit"
  }
  subject { # to whom: a group from the login token (01-k8s-fundamentals section 6)
    kind      = "Group"
    name      = var.editor_group
    api_group = "rbac.authorization.k8s.io"
  }
}
