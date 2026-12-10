# terraform.tfvars: the VALUES for the variables declared in variables.tf. Terraform loads a file with exactly
# this name automatically (also *.auto.tfvars). Other files need -var-file=prod.tfvars.
# Committed to Git because it holds no secrets. Secrets never go here (README exercise 3).

gitops_repo_url = "https://github.com/ares0509/devops-lab.git"

# Each key becomes a namespace and a module instance: module.team["boutique"], module.team["status-api"].
teams = {
  boutique = {
    requests_cpu    = "3"
    requests_memory = "3Gi"
    limits_cpu      = "8"
    limits_memory   = "6Gi"
    # pod_security not set -> "baseline" (the optional default). editor_group not set -> no role binding.
  }
  status-api = {
    requests_cpu    = "1"
    requests_memory = "1Gi"
    limits_cpu      = "2"
    limits_memory   = "2Gi"
    pod_security    = "restricted"
    editor_group    = "status-api-devs" # the group as it appears in the login token's "groups" claim.
    # With Entra ID that is the group's OBJECT ID (a GUID), not its display name (01-k8s-fundamentals section 6).
  }
  # Add a tenant: copy a block, run plan, see exactly 3-4 new resources.
}
