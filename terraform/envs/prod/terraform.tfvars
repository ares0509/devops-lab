# PROD values. This file is where environments really differ: sizes, strictness, IDs, pinned versions.
# All IDs below are placeholders.

subscription_id    = "00000000-0000-0000-0000-000000000000"
aks_name           = "aks-shop-prod"
aks_resource_group = "rg-shop-prod"

gitops_repo_url = "https://github.com/your-org/platform-gitops.git"
gitops_revision = "main"

# Pinned. To upgrade Argo CD in prod: change the number in a PR, review the plan in the pipeline, apply,
# after the same number ran in dev/staging first. Find versions with: helm search repo argo/argo-cd --versions
argocd_chart_version      = "10.20.7" # chart version (Argo CD app version v3.6.4). Newest as of 2026-12-10
argocd_apps_chart_version = "2.0.10"

teams = {
  boutique = {
    requests_cpu    = "12"
    requests_memory = "24Gi"
    limits_cpu      = "24"
    limits_memory   = "48Gi"
    editor_group    = "11111111-1111-1111-1111-111111111111" # Entra group OBJECT ID (the "groups" claim carries IDs)
  }
  status-api = {
    requests_cpu    = "4"
    requests_memory = "8Gi"
    limits_cpu      = "8"
    limits_memory   = "16Gi"
    editor_group    = "22222222-2222-2222-2222-222222222222"
  }
  payments = { # exists only in prod (so far): a new team = a new map entry, no new code
    requests_cpu    = "8"
    requests_memory = "16Gi"
    limits_cpu      = "16"
    limits_memory   = "32Gi"
    editor_group    = "33333333-3333-3333-3333-333333333333"
  }
  # pod_security is left out everywhere: the prod default is "restricted" (variables.tf).
}
