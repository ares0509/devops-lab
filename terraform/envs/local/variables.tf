# variables.tf: the INPUTS of this root module, like method parameters. Only declarations here;
# the actual values come from terraform.tfvars (or -var, TF_VAR_..., see README exercise 3).
# A variable with a `default` is optional. One without a default MUST get a value, or plan asks for it.

variable "kubeconfig_path" {
  type    = string
  default = "~/.kube/config"
}

variable "kube_context" {
  type    = string
  default = "minikube" # must match `kubectl config get-contexts`
}

variable "gitops_repo_url" {
  description = "Repo Argo CD watches"
  type        = string # no default: required, set in terraform.tfvars
}

variable "gitops_revision" {
  type    = string
  default = "main" # the Git branch Argo CD follows. Must exist on GitHub (README section 4)
}

variable "argocd_chart_version" {
  description = "Pin chart versions in real life. null = latest (fine for a lab, bad for prod)."
  type        = string
  default     = null # null = "not set": helm_release then installs the newest chart version
}

# A map of objects: the key is the team name, the value is that team's settings.
# C# analogy: Dictionary<string, TeamSettings>. main.tf creates one module call per key (for_each).
variable "teams" {
  description = "One entry per tenant namespace. Add a team = add a few lines, no new resource blocks."
  type = map(object({
    requests_cpu    = string
    requests_memory = string
    limits_cpu      = string
    limits_memory   = string
    pod_security    = optional(string, "baseline") # optional(type, default): may be left out in tfvars
    editor_group    = optional(string)             # left out = null = no RBAC binding for this team
  }))
}
