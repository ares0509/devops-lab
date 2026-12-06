# Phase 2: Terraform bootstraps the platform

What Terraform owns here: **the cluster baseline** (tenant namespaces, quotas, PSA labels, RBAC) and **Argo CD + the root app**.
Everything after that is owned by Argo CD (Phase 3). This split is the common real-world pattern:
Terraform for infrastructure and bootstrap, GitOps for what runs on it.

```
terraform/
  modules/team-namespace/   reusable module (inputs: variables.tf, logic: main.tf, outputs.tf)
  envs/local/               a "root module" per environment: backend, providers, module calls, tfvars
                            (real life: envs/dev, envs/staging, envs/prod, same modules, different tfvars/backends)
```

## Run it

```powershell
cd terraform\envs\local
terraform init          # downloads providers, configures the kubernetes backend
terraform plan          # read it: count the resources per module.team["..."]
terraform apply
terraform state list
kubectl get secret -n default | Select-String tfstate    # your state lives here
```

Open Argo CD: `kubectl -n argocd port-forward svc/argocd-server 8080:80`, browse http://localhost:8080, user `admin`, password:

```powershell
kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | % { [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($_)) }
```

## Exercises

**1. Anatomy of a resource block.** In `modules/team-namespace/main.tf` identify: resource type and local name
(`kubernetes_resource_quota_v1.this`), required arguments vs optional, nested blocks (`metadata`, `spec`),
an implicit dependency (a reference), an explicit one (`depends_on` in `envs/local/main.tf`), `count` for optional resources.
Meta-arguments available on every resource: `count`, `for_each`, `depends_on`, `provider`, `lifecycle`.

**2. Near-identical resources.** Add a `payments` team to `terraform.tfvars`, run `plan`. Then rename the key `status-api` to `statusapi`
and run `plan` again: Terraform wants to destroy and recreate, because `for_each` keys are identities.
Fix it without recreation using a `moved` block:

```hcl
moved {
  from = module.team["status-api"]
  to   = module.team["statusapi"]
}
```

Revert afterwards (the namespace name changes too, so it does get replaced in this case; the point is to see how `moved` works on addresses). Question to answer: why is `for_each` over a map safer than `count` over a list? (Remove item 0 from a list and everything shifts.)

**3. Variables, all the places they come from** (later wins):
default in `variables.tf` < `terraform.tfvars` < `*.auto.tfvars` < `-var-file=` < `-var=` on the CLI.
Environment variables `TF_VAR_name` sit just above defaults (below tfvars files). Try:

```powershell
$env:TF_VAR_gitops_revision = "dev"; terraform plan    # then also pass -var gitops_revision=main: which wins?
Remove-Item Env:TF_VAR_gitops_revision
```

Secrets: never in tfvars in Git. Use `TF_VAR_` from the pipeline's secret store, or read them with a data source (Key Vault, Secrets Manager), and mark variables `sensitive = true`.

**4. Drift.** Someone "fixes" production by hand:

```powershell
kubectl -n boutique edit resourcequota boutique-quota   # change limits.cpu from "8" to "20", save
terraform plan                       # shows ~ update in-place: limits.cpu 20 -> 8. That is drift.
terraform apply -refresh-only        # option A: accept reality into state (then fix the code to match)
terraform apply                      # option B: enforce the code, revert the manual change
```

Discuss: how do you detect drift continuously? (Scheduled `terraform plan -detailed-exitcode` in CI, exit code 2 = drift, alert.)

**5. Import existing infra.**

```powershell
kubectl create namespace legacy
```

Add to `main.tf`, then `terraform plan` shows "1 to import" and `apply` adopts it without recreating:

```hcl
import {
  to = kubernetes_namespace_v1.legacy
  id = "legacy"
}
resource "kubernetes_namespace_v1" "legacy" {
  metadata { name = "legacy" }
}
```

**6. State locking.** Run `terraform apply` in two terminals at once. The second waits for or fails on the lock (a Lease object: `kubectl get lease -n default`).
Never edit state by hand; use `terraform state mv/rm`, `moved`, `import`, and `terraform force-unlock` only when a lock is really orphaned.

## Mapping to the cloud (what you would say in an interview)

| Here | Azure | AWS |
|---|---|---|
| `backend "kubernetes"` | `backend "azurerm"` (Storage Account blob, lease lock) | `backend "s3"` with `use_lockfile = true` (DynamoDB locking is deprecated) |
| kubeconfig auth | OIDC federated identity from the pipeline, no stored secret | IAM role assumed via OIDC |
| `envs/local` | `envs/dev`, `envs/prod` per subscription, or workspaces | same, per account |
