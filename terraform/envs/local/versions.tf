terraform {
  required_version = ">= 1.6"

  required_providers {
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "~> 2.36"
    }
    helm = {
      source  = "hashicorp/helm"
      version = "~> 3.0" # 3.x uses attribute syntax: kubernetes = { ... }, set = [ ... ]
    }
  }

  # Remote state without a cloud: stored in a Secret in the cluster, with a Lease for locking.
  # In Azure this would be: backend "azurerm" { storage_account_name, container_name, key } (blob lease = lock).
  # In AWS: backend "s3" { bucket, key, region, use_lockfile = true }.
  # Backend blocks cannot use variables: values are fixed or passed with -backend-config at init.
  backend "kubernetes" {
    secret_suffix  = "devops-lab"
    namespace      = "default"
    config_path    = "~/.kube/config"
    config_context = "minikube"
  }
}
