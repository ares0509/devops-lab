# main.tf: WHAT this root module builds. Three things:
#   1. one team namespace per entry in var.teams (by calling the child module modules/team-namespace)
#   2. Argo CD, installed from its Helm chart
#   3. the root Application ("app-of-apps"), which hands everything else over to Argo CD and Git

# locals = named values computed here, like local variables in a method. Read them as local.<name>.
locals {
  common_labels = {
    "environment" = "local"
    "owner"       = "platform"
  }
}

# --- 1. Tenants: N near-identical namespaces from one module + for_each ---------------------------
# A `module` block CALLS another folder of .tf files, passing its variables, like calling a method.
module "team" {
  source = "../../modules/team-namespace" # which folder. Could also be a Git URL or a Registry module
  # (then pin a version). After adding or changing a source, run `terraform init` again.

  # for_each: call the module once per map entry. var.teams has 2 keys, so there are 2 instances,
  # with addresses module.team["boutique"] and module.team["status-api"]. Inside the block:
  #   each.key   = the map key   ("boutique")
  #   each.value = the map value (that team's object from terraform.tfvars)
  # Keys are identities: rename a key and Terraform sees "delete the old one, create a new one" (exercise 2).
  for_each = var.teams

  # Everything below sets the module's variables (modules/team-namespace/variables.tf).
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

# --- 2. Argo CD -------------------------------------------------------------------------------------
# helm_release = "helm upgrade --install" run by Terraform. Terraform tracks the release in its state:
# change the values or version here and the next apply upgrades it; remove this block and apply uninstalls it.
# Resource syntax: resource "<type>" "<local name>". Address: helm_release.argocd.
resource "helm_release" "argocd" {
  name             = "argocd"                               # release name (helm list -A shows it)
  repository       = "https://argoproj.github.io/argo-helm" # the chart repository (a "package feed")
  chart            = "argo-cd"                              # the chart (package) in that repository
  version          = var.argocd_chart_version               # null = newest. Prod: pin, upgrade via PR
  namespace        = "argocd"
  create_namespace = true # like `helm install --create-namespace`
  wait             = true # apply waits until all Argo CD pods are Ready, so the next step can rely on it
  timeout          = 600  # seconds to wait before failing

  # Our overrides on top of the chart's defaults. file() reads a file as text; path.module = the folder of
  # this module (envs/local), so the path works no matter where you run terraform from.
  values = [file("${path.module}/values/argocd.yaml")]
}

# --- 3. The root Application (app-of-apps) ---------------------------------------------------------
# The ONE Argo CD Application Terraform creates. It points Argo CD at gitops/argocd-apps/, where every file is
# another Application. From here on, Git + Argo CD own everything that runs (Phase 3).
#
# Why a Helm chart (argocd-apps) and not resource "kubernetes_manifest" with the Application YAML?
# kubernetes_manifest checks the object type against the cluster during PLAN. On a fresh cluster the type
# "Application" doesn't exist yet (the argo-cd chart adds it, but only during APPLY), so plan fails: a classic
# chicken and egg. A helm_release isn't checked like that at plan time; Helm renders it during apply, after
# Argo CD is installed.
resource "helm_release" "root_app" {
  name       = "root-app"
  repository = "https://argoproj.github.io/argo-helm"
  chart      = "argocd-apps" # a tiny chart whose only job is to render Application objects from values
  namespace  = "argocd"

  # Explicit dependency. Nothing in this block references helm_release.argocd or module.team, so Terraform
  # would otherwise run all of them in parallel. We need Argo CD installed first (and the namespaces with their
  # quotas in place before Argo CD starts deploying into them).
  depends_on = [helm_release.argocd, module.team]

  # templatefile(path, vars): reads the file and fills in ${repo_url} and ${revision}. The result is YAML
  # values for the argocd-apps chart.
  values = [templatefile("${path.module}/values/root-app.yaml.tftpl", {
    repo_url = var.gitops_repo_url
    revision = var.gitops_revision
  })]
}
