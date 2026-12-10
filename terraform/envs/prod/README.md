# envs/prod: a READING example (do not run it)

This folder shows what a second environment looks like. It targets an **imaginary AKS cluster**: the names, IDs
and URLs are placeholders, so `terraform init` here fails. Compare it file by file with `../local`:

```powershell
git diff --no-index terraform/envs/local/main.tf terraform/envs/prod/main.tf
```

## What is the same

- **The module call.** `module "team"` with `for_each` is identical. Both environments get exactly the same kind of
  team namespace, because both use `../../modules/team-namespace`. That's the point of a module: you fix a bug or add
  a guard rail once, and every environment gets it on its next apply.
- The Argo CD and root-app `helm_release` blocks, apart from the hardening below.

## What is different, and why

| | `envs/local` | `envs/prod` | Why |
|---|---|---|---|
| **State** | Secret in the cluster itself | Azure Storage blob, own key `prod/platform.tfstate` | state must outlive the cluster; separate key = prod and local can never touch each other's state |
| **Connect to cluster** | kubeconfig context `minikube` | `data "azurerm_kubernetes_cluster"` + kubelogin (Entra token) | no kubeconfig file on a pipeline agent; short-lived tokens |
| **Values** (`terraform.tfvars`) | small quotas, 2 teams | bigger quotas, 3 teams, all `restricted` | the environment's size and strictness are DATA, not code |
| **Versions** | Argo CD chart = newest | chart version **required**, pinned in tfvars | prod changes only through a reviewed PR that bumps the number |
| **Argo CD values** | 1 replica, no SSO, HTTP | HA (Redis HA, 2 replicas), Entra SSO, RBAC, ingress with TLS | it's production |
| **Safety** | none | `prevent_destroy` on the root app, `atomic` Helm upgrades | deleting the root app would delete EVERY app in prod (finalizer cascade) |

## Why a copied `main.tf` and not one shared folder?

Each environment is its own **root module** (own folder, own backend, own state). The price is some duplicated
glue: `main.tf` exists in both folders. The logic lives in the module, so the glue stays small. This is the most
common layout, and the easiest to read: you open `envs/prod` and see exactly what prod is.

The alternatives you may be asked about:

| Approach | How | Trade-off |
|---|---|---|
| **Folder per env** (this) | `envs/dev`, `envs/prod`, each a root module | some duplication; each env can differ when it must; very explicit |
| **One folder, a file per env** | `terraform init -backend-config=prod.backend.hcl` + `terraform plan -var-file=prod.tfvars` | no duplication, but every env must have the identical structure, and forgetting a flag hits the wrong env |
| **Workspaces** | `terraform workspace select prod`: one folder, one backend, a state per workspace | easy to run against the wrong workspace by accident; HashiCorp itself advises against workspaces for separating environments that need different credentials |
| **Terragrunt** | a wrapper tool that generates the backend/provider glue per env (DRY) | another tool to learn; popular in big estates |

Interview line: "One root module per environment, all calling the same versioned modules. Environments differ only
in tfvars, backend and provider credentials. Changes are promoted by applying the same module version to dev first,
then prod."
