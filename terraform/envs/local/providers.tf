# providers.tf: HOW to connect to the platforms. A provider block is like a connection string.
# Only the ROOT module configures providers; child modules (modules/team-namespace) inherit them.
# Note: the backend (versions.tf) and the providers connect separately. The backend stores state, the
# providers create the resources. Here both point at the same cluster.

# Talks to the Kubernetes API server, like kubectl does: same kubeconfig file, same context.
# ShopCore equivalent: provider "azurerm" { features {} subscription_id = var.subscription_id }
provider "kubernetes" {
  config_path    = var.kubeconfig_path # var.<name> reads a variable from variables.tf
  config_context = var.kube_context
}

# The helm provider installs charts. It has its own connection settings (it doesn't reuse the kubernetes
# provider's), so the same values are repeated. In helm provider 3.x `kubernetes` is an attribute: `= { }`.
provider "helm" {
  kubernetes = {
    config_path    = var.kubeconfig_path
    config_context = var.kube_context
  }
}
