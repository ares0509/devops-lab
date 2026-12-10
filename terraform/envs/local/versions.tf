# versions.tf: settings for Terraform itself. Which Terraform version, which providers (plugins), and where the
# state is stored. Like a .csproj: target framework + PackageReferences. The file name is a convention only:
# Terraform merges every .tf file in this folder.

terraform {
  required_version = ">= 1.6" # refuse to run with an older Terraform CLI (`terraform version` shows yours)

  # The plugins this root module needs. `terraform init` downloads them into .terraform\ and records the exact
  # versions + checksums in .terraform.lock.hcl (commit that file, like packages.lock.json).
  required_providers {
    kubernetes = {
      source  = "hashicorp/kubernetes" # <namespace>/<name> in the public Terraform Registry
      version = "~> 2.36"              # ">= 2.36 and < 3.0": minor updates yes, a breaking major no
    }
    helm = {
      source  = "hashicorp/helm"
      version = "~> 3.0" # 3.x uses attribute syntax: kubernetes = { ... }, set = [ ... ]
    }
  }

  # BACKEND = where the state (Terraform's memory of what it created) is stored and locked.
  # Remote state without a cloud: stored in a Secret in the cluster (name: tfstate-default-devops-lab,
  # "default" being the workspace), with a Lease object as the lock so two applies can't run at once.
  # In Azure this would be: backend "azurerm" { resource_group_name, storage_account_name, container_name, key }
  #   (blob lease = lock: Azure Storage's exclusive lock on one file, so a second plan/apply can't write the
  #   state at the same time. README "Why state needs a lock"). That's what an Azure repo like ShopCore uses.
  # In AWS: backend "s3" { bucket, key, region, use_lockfile = true }.
  # Backend blocks cannot use variables (the backend is needed before variables are evaluated): values are
  # written here or passed with `terraform init -backend-config=...`.
  backend "kubernetes" {
    secret_suffix  = "devops-lab"     # Secret name = tfstate-<workspace>-<suffix>
    namespace      = "default"        # where that Secret lives
    config_path    = "~/.kube/config" # the same kubeconfig kubectl uses
    config_context = "minikube"       # which cluster in it. The state is stored IN the cluster it describes:
    # fine for a lab. In real life state lives outside (if the cluster dies, you still have the state).
  }
}
