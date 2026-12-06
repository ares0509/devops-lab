locals {
  common_labels = {
    "environment" = "local"
    "owner"       = "platform"
  }
}

# --- Tenants: N near-identical namespaces from one module + for_each ----------------------------
module "team" {
  source   = "../../modules/team-namespace"
  for_each = var.teams # keys become addresses: module.team["boutique"]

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

# --- Argo CD --------------------------------------------------------------------------------------
resource "helm_release" "argocd" {
  name             = "argocd"
  repository       = "https://argoproj.github.io/argo-helm"
  chart            = "argo-cd"
  version          = var.argocd_chart_version
  namespace        = "argocd"
  create_namespace = true
  wait             = true
  timeout          = 600

  values = [file("${path.module}/values/argocd.yaml")]
}

# The app-of-apps root. Why a Helm chart and not kubernetes_manifest?
# kubernetes_manifest needs the Application CRD to exist at PLAN time, which fails on a fresh cluster
# (classic chicken-and-egg). The argocd-apps chart renders it at apply time, after argocd is installed.
resource "helm_release" "root_app" {
  name       = "root-app"
  repository = "https://argoproj.github.io/argo-helm"
  chart      = "argocd-apps"
  namespace  = "argocd"
  depends_on = [helm_release.argocd, module.team] # explicit dependency: no reference links them

  values = [templatefile("${path.module}/values/root-app.yaml.tftpl", {
    repo_url = var.gitops_repo_url
    revision = var.gitops_revision
  })]
}
