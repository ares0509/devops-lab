variable "kubeconfig_path" {
  type    = string
  default = "~/.kube/config"
}

variable "kube_context" {
  type    = string
  default = "minikube"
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
  description = "Pin chart versions in real life. null = latest (fine for a lab, bad for prod)."
  type        = string
  default     = null
}

variable "teams" {
  description = "One entry per tenant namespace. Add a team = add 3 lines, no new resource blocks."
  type = map(object({
    requests_cpu    = string
    requests_memory = string
    limits_cpu      = string
    limits_memory   = string
    pod_security    = optional(string, "baseline")
    editor_group    = optional(string)
  }))
}
