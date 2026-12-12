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

|                    | `envs/local`                  | `envs/prod`                                         |
|--------------------|-------------------------------|-----------------------------------------------------|
| **State**          | Secret in the cluster itself  | Azure Storage blob, key `prod/platform.tfstate`     |
| **Cluster access** | kubeconfig context `minikube` | `data "azurerm_kubernetes_cluster"` + kubelogin     |
| **Values** (tfvars)| small quotas, 2 teams         | bigger quotas, 3 teams, all `restricted`            |
| **Chart versions** | newest                        | **required**, pinned in tfvars                      |
| **Argo CD values** | 1 replica, no SSO, HTTP       | HA (Redis HA, 2 replicas), Entra SSO, RBAC, TLS ingress |
| **Safety**         | none                          | `prevent_destroy` on the root app, `atomic` upgrades |

Why each difference:

- **State:** it must outlive the cluster. A separate key means prod and local can never touch each other's state.
- **Cluster access:** a pipeline agent has no kubeconfig file, and kubelogin gives short-lived Entra tokens.
- **Values:** the environment's size and strictness are DATA, not code.
- **Chart versions:** prod changes only through a reviewed PR that bumps the number.
- **Argo CD values:** it's production.
- **Safety:** deleting the root app would delete EVERY app in prod (finalizer cascade).

## Why a copied `main.tf` and not one shared folder?

Each environment is its own **root module** (own folder, own backend, own state). The price is some duplicated
glue: `main.tf` exists in both folders. The logic lives in the module, so the glue stays small. This is the most
common layout, and the easiest to read: you open `envs/prod` and see exactly what prod is.

The alternatives you may be asked about:

- **Folder per env** (this one): `envs/dev`, `envs/prod`, each a root module.
  Trade-off: some duplication, but each env can differ when it must, and it's very explicit.
- **One folder, a file per env:** `terraform init -backend-config=prod.backend.hcl` +
  `terraform plan -var-file=prod.tfvars`.
  Trade-off: no duplication, but every env must have the identical structure, and forgetting a flag hits the
  wrong env.
- **Workspaces:** `terraform workspace select prod`: one folder, one backend, a state per workspace.
  Trade-off: easy to run against the wrong workspace by accident. HashiCorp itself advises against workspaces for
  separating environments that need different credentials.
- **Terragrunt:** a wrapper tool that generates the backend/provider glue per env (DRY).
  Trade-off: another tool to learn; popular in big estates.

Interview line: "One root module per environment, all calling the same versioned modules. Environments differ only
in tfvars, backend and provider credentials. Changes are promoted by applying the same module version to dev first,
then prod."
