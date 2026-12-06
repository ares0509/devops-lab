gitops_repo_url = "https://github.com/YOUR_GITHUB_USER/devops-lab.git"

teams = {
  boutique = {
    requests_cpu    = "3"
    requests_memory = "3Gi"
    limits_cpu      = "8"
    limits_memory   = "6Gi"
  }
  status-api = {
    requests_cpu    = "1"
    requests_memory = "1Gi"
    limits_cpu      = "2"
    limits_memory   = "2Gi"
    pod_security    = "restricted"
    editor_group    = "status-api-devs"
  }
  # Add a tenant: copy a block, run plan, see exactly 3-4 new resources.
}
