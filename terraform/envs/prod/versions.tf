# PROD root module: same idea as envs/local/versions.tf. What changes: the backend (Azure Storage instead of a
# Secret in the cluster) and one extra provider (azurerm, only to READ the AKS cluster's address).

terraform {
  required_version = ">= 1.6"

  required_providers {
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "~> 2.36"
    }
    helm = {
      source  = "hashicorp/helm"
      version = "~> 3.0"
    }
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 4.0" # with an upper bound, unlike ">= 4.27.0", which would also accept a breaking 5.0
    }
  }

  # State OUTSIDE the cluster: if the cluster is lost, the state that describes it is not.
  # The storage account itself is created once by hand or by a tiny separate "bootstrap" Terraform (chicken and
  # egg: Terraform can't store its state in a storage account it hasn't created yet).
  backend "azurerm" {
    resource_group_name  = "rg-shop-tfstate" # placeholder
    storage_account_name = "stshoptfstate"   # placeholder
    container_name       = "tfstate"
    key                  = "prod/platform.tfstate" # one blob per root module: prod/cluster.tfstate would be layer 0
    use_azuread_auth     = true                    # log in to storage with Entra ID (RBAC), not storage account keys
    # In the pipeline add use_oidc = true (or env ARM_USE_OIDC=true): the pipeline gets a short-lived token from
    # Entra via OIDC federation, so no client secret is stored anywhere.
  }
}
