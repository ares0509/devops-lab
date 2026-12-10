# PROD main.tf. Compare with envs/local/main.tf: the module call is identical. Only the Helm releases are
# hardened (pinned versions, atomic upgrades, HA values, protection against accidental destroy).

locals {
  common_labels = {
    "environment" = "prod"
    "owner"       = "platform"
  }
}

# --- 1. Tenants: the SAME module as local, different values --------------------------------------
module "team" {
  source   = "../../modules/team-namespace"
  for_each = var.teams

  name               = each.key
  pod_security_level = each.value.pod_security
  editor_group       = each.value.editor_group
  labels             = local.common_labels
  quota = {
    requests_cpu    = each.value.requests_cpu
    requests_memory = each.value.requests_memory
    limits_cpu      = each.value.limits_cpu
    limits_memory   = each.value.limits_memory
  }
}
# In a bigger company the module would come from its own repo with a version tag, so each environment can run a
# different module version while a change is being rolled out:
#   source = "git::https://github.com/your-org/terraform-modules.git//team-namespace?ref=v1.4.0"
# dev moves to v1.5.0 first; prod follows when it's proven.

# --- 2. Argo CD, production settings ---------------------------------------------------------------
resource "helm_release" "argocd" {
  name             = "argocd"
  repository       = "https://argoproj.github.io/argo-helm"
  chart            = "argo-cd"
  version          = var.argocd_chart_version # pinned (required variable)
  namespace        = "argocd"
  create_namespace = true
  wait             = true
  timeout          = 900
  atomic           = true # a failed upgrade rolls back to the previous release by itself (helm --atomic)

  values = [file("${path.module}/values/argocd.yaml")] # HA + SSO + RBAC: see the file
}

# --- 3. Root app ------------------------------------------------------------------------------------
resource "helm_release" "root_app" {
  name       = "root-app"
  repository = "https://argoproj.github.io/argo-helm"
  chart      = "argocd-apps"
  version    = var.argocd_apps_chart_version
  namespace  = "argocd"
  depends_on = [helm_release.argocd, module.team]

  values = [templatefile("${path.module}/values/root-app.yaml.tftpl", {
    repo_url = var.gitops_repo_url
    revision = var.gitops_revision
  })]

  # The root app has the resources finalizer: destroying it deletes every child app, which deletes every
  # workload in prod. prevent_destroy makes any plan that would destroy (or replace) it FAIL instead.
  # To really remove it you must first delete this line in a reviewed PR.
  lifecycle {
    prevent_destroy = true
  }
}
