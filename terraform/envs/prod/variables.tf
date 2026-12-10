# PROD inputs. Compared with envs/local/variables.tf: the kubeconfig variables are replaced by "which AKS
# cluster", and the Argo CD chart version has NO default, so it can't be forgotten: prod is always pinned.

variable "subscription_id" {
  type = string
}

variable "aks_name" {
  type = string
}

variable "aks_resource_group" {
  type = string
}

variable "gitops_repo_url" {
  description = "Repo Argo CD watches"
  type        = string
}

variable "gitops_revision" {
  type    = string
  default = "main"
}

variable "argocd_chart_version" {
  description = "Exact argo-cd chart version. Required in prod: upgrades happen by changing it in a PR."
  type        = string # no default -> required
}

variable "argocd_apps_chart_version" {
  description = "Exact argocd-apps chart version."
  type        = string
}

# Same type as in envs/local: the module's contract doesn't change between environments.
variable "teams" {
  type = map(object({
    requests_cpu    = string
    requests_memory = string
    limits_cpu      = string
    limits_memory   = string
    pod_security    = optional(string, "restricted") # prod default is stricter than local's "baseline"
    editor_group    = optional(string)
  }))
}
