variable "name" {
  description = "Namespace / team name"
  type        = string
  validation {
    condition     = can(regex("^[a-z0-9]([-a-z0-9]*[a-z0-9])?$", var.name)) && length(var.name) <= 63
    error_message = "Must be a valid DNS-1123 label."
  }
}

variable "quota" {
  description = "Namespace resource ceiling"
  type = object({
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
  type    = map(string)
  default = {}
}
