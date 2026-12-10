# PROD connection: no kubeconfig file (a pipeline agent doesn't have one). Instead:
#   1. the azurerm provider READS the AKS cluster (a data source: something this state doesn't manage;
#      the cluster belongs to the layer-0 root module, envs/prod-cluster or similar)
#   2. the kubernetes and helm providers use its address + CA certificate, and get an Entra token via kubelogin,
#      exactly like kubectl does after `az aks get-credentials` (01-k8s-fundamentals section 6)

provider "azurerm" {
  features {}
  subscription_id = var.subscription_id
}

data "azurerm_kubernetes_cluster" "aks" {
  name                = var.aks_name
  resource_group_name = var.aks_resource_group
}

locals {
  # kube_config[0]: the provider returns the connection info as a one-element list.
  # With Entra-enabled AKS it holds the address and CA certificate, but no credentials. The token comes from kubelogin.
  aks_host = data.azurerm_kubernetes_cluster.aks.kube_config[0].host
  aks_ca   = base64decode(data.azurerm_kubernetes_cluster.aks.kube_config[0].cluster_ca_certificate)
  kubelogin_args = [
    "get-token", "--login", "azurecli",                   # pipeline: "--login", "workloadidentity" or "azurecli" after az login --federated-token
    "--server-id", "6dae42f8-4368-4678-94ff-3960e28e3630" # fixed ID of the AKS Entra server app, the same in every tenant
  ]
}

provider "kubernetes" {
  host                   = local.aks_host
  cluster_ca_certificate = local.aks_ca
  exec {
    api_version = "client.authentication.k8s.io/v1beta1"
    command     = "kubelogin"
    args        = local.kubelogin_args
  }
}

provider "helm" {
  kubernetes = {
    host                   = local.aks_host
    cluster_ca_certificate = local.aks_ca
    exec = {
      api_version = "client.authentication.k8s.io/v1beta1"
      command     = "kubelogin"
      args        = local.kubelogin_args
    }
  }
}
