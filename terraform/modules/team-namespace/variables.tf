# The module's INPUTS (its "constructor parameters"). The caller (envs/local/main.tf) sets them in its
# `module "team" { ... }` block. The module sees nothing else from the caller.

variable "name" {
  description = "Namespace / team name"
  type        = string
  # validation: fail at PLAN time with a readable message, instead of a cryptic API error during apply.
  # can(...) returns false instead of erroring; regex = a valid Kubernetes name (DNS-1123 label).
  validation {
    condition     = can(regex("^[a-z0-9]([-a-z0-9]*[a-z0-9])?$", var.name)) && length(var.name) <= 63
    error_message = "Must be a valid DNS-1123 label."
  }
}

variable "quota" {
  description = "Namespace resource ceiling"
  type = object({ # an object type: like a small C# record with named, typed fields
    requests_cpu    = string
    requests_memory = string
    limits_cpu      = string
    limits_memory   = string
    pods            = optional(string, "20") # optional attribute with default
  })
}

variable "pod_security_level" {
  type    = string
  default = "baseline"
  validation {
    condition     = contains(["privileged", "baseline", "restricted"], var.pod_security_level)
    error_message = "One of privileged, baseline, restricted."
  }
}

variable "editor_group" {
  description = "IdP group that gets edit rights. null = no binding."
  type        = string
  default     = null
}

variable "labels" {
  type    = map(string) # Dictionary<string, string>
  default = {}
}
