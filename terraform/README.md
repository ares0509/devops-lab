# Phase 2: Terraform bootstraps the platform

This guide assumes you have never used Terraform. Read sections 1 to 4 before running anything. They are the
concepts. Section 5 walks through this folder file by file (every `.tf` file also has comments on each line),
section 6 runs it, and section 7 compares it with an Azure Terraform repo like ShopCore.

---

## 0. The big picture: who creates what

**Terraform does NOT create your Kubernetes cluster here.** minikube does that (`scripts/bootstrap.ps1`, Phase 0).
Terraform connects to the cluster that already exists, using your kubeconfig like `kubectl` does, and creates
things **inside** it. Then Argo CD takes over. There are three layers, each with its own tool:

```
 Layer 0  THE CLUSTER            minikube start (bootstrap.ps1)       In the cloud: Terraform with the azurerm or aws
          (nodes, control plane)                                      provider (azurerm_kubernetes_cluster = AKS),
                                                                      usually in its OWN Terraform folder and state
            |
 Layer 1  CLUSTER BASELINE       Terraform  <-- THIS PHASE            team namespaces + quotas + default limits +
          (rarely changes)       (kubernetes + helm providers)        Pod Security labels + RBAC, and Argo CD itself
            |
 Layer 2  EVERYTHING THAT RUNS   Argo CD, reading gitops/ from Git    boutique shop, status-api, Prometheus, Loki...
          (changes daily)        (Phase 3)                            Terraform never touches these
```

Why split it like this (this is an interview answer in itself):
- **Different speed of change.** The cluster changes a few times a year, the baseline monthly, apps many times a day.
  Terraform runs are slow, need broad credentials and lock a state file; app deploys should be none of those.
- **Chicken and egg.** Terraform's kubernetes provider needs a working cluster to connect to *when it starts*. If the
  same Terraform run also created the cluster, the provider would have nothing to connect to during `plan`. That is
  why "create AKS" and "configure what's inside AKS" normally live in two separate Terraform folders and states.
- **Smaller blast radius.** A mistake in the baseline cannot delete the cluster, because it is not in the same state.

So Terraform's last act here is installing Argo CD and handing it ONE object (the "root app"). From then on, Git
plus Argo CD own everything that runs.

### In the cloud, Layer 0 is Terraform too

On AKS or EKS, minikube's job is done by Terraform: the cluster is just another Azure/AWS resource, created with the
`azurerm` (or `aws`) provider, next to its network, registry and identities. A typical layout is two root modules,
each with its own state, run in order by the pipeline:

```
infra/
  envs/prod/cluster/     root module 1 (azurerm): resource group, VNet + subnets, ACR, Key Vault, AKS
                         state key: prod-cluster.tfstate
  envs/prod/platform/    root module 2 (kubernetes + helm): what THIS folder does. Namespaces, quotas, RBAC,
                         Argo CD + root app. state key: prod-platform.tfstate
  modules/               reusable modules both of them call
```

Root module 1 creates the cluster in about 25 lines:

```hcl
resource "azurerm_kubernetes_cluster" "aks" {
  name                      = "aks-shop-prod"
  location                  = azurerm_resource_group.rg.location
  resource_group_name       = azurerm_resource_group.rg.name
  dns_prefix                = "shop-prod"
  kubernetes_version        = "1.36"          # upgrades = change this + apply (control plane), see upgrade.md
  oidc_issuer_enabled       = true            # needed for workload identity (pods get Azure identities, no secrets)
  workload_identity_enabled = true

  default_node_pool {                         # the "system" node pool; app pools are azurerm_kubernetes_cluster_node_pool
    name           = "system"
    vm_size        = "Standard_D4s_v5"
    node_count     = 3
    zones          = ["1", "2", "3"]           # spread nodes over availability zones
    vnet_subnet_id = azurerm_subnet.aks.id     # a reference: the subnet is created first
    upgrade_settings { max_surge = "33%" }     # surge upgrades: new nodes first, then drain old ones
  }

  identity { type = "SystemAssigned" }        # the cluster's own Azure identity (to create load balancers, disks)

  network_profile {
    network_plugin      = "azure"             # the CNI
    network_plugin_mode = "overlay"
  }

  azure_active_directory_role_based_access_control {     # log in with Entra ID (01-k8s-fundamentals section 6)
    admin_group_object_ids = [var.aks_admins_group_id]
  }
}
```

Root module 2 then connects to that cluster. Either the pipeline runs `az aks get-credentials` first and the
provider uses the kubeconfig (exactly like this lab), or the provider reads the cluster's address with a **data
source** (data = read something Terraform doesn't manage in this state):

```hcl
data "azurerm_kubernetes_cluster" "aks" {
  name                = "aks-shop-prod"
  resource_group_name = "rg-shop-prod"
}

provider "kubernetes" {
  host                   = data.azurerm_kubernetes_cluster.aks.kube_config[0].host
  cluster_ca_certificate = base64decode(data.azurerm_kubernetes_cluster.aks.kube_config[0].cluster_ca_certificate)
  exec {                                     # get an Entra token via kubelogin, like kubectl does
    api_version = "client.authentication.k8s.io/v1beta1"
    command     = "kubelogin"
    args        = ["get-token", "--login", "azurecli", "--server-id", "6dae42f8-4368-4678-94ff-3960e28e3630"]
  }                                          # (that GUID is the fixed ID of AKS's Entra server app, same for everyone)
}
```

Why not put both in ONE root module? The kubernetes provider would be configured from a cluster that, on the first
`plan`, doesn't exist yet. Terraform tolerates that on a first create, but when the cluster is being replaced or
its address is unknown, every kubernetes resource in the plan breaks. Terraform's own documentation recommends
separate runs. On top of that the two have different owners and speeds (cluster: platform team, rarely; baseline:
more often), and a bad baseline change can never take the cluster down with it.

Other tools you may hear about for Layer 0: **Bicep** (Azure's own language, no state file: Azure itself is the
state), **eksctl** (CLI for EKS), **Pulumi** (the same idea as Terraform, in C#/TypeScript), and **Cluster API /
Crossplane** (clusters created by Kubernetes controllers from YAML). Terraform is the most common in job ads,
because one tool covers Azure, AWS, Kubernetes, DNS, GitHub and so on.

---

## 1. Terraform from zero

### What it is

Terraform turns **code that describes what should exist** into **API calls that make it exist**. You write
*what* you want (a namespace called `boutique` with a quota), not *how* to create it. Terraform figures out
whether that means create, change, delete or nothing.

**.NET comparison: Entity Framework migrations.**

| EF Core | Terraform |
|---|---|
| Your C# model classes | your `.tf` files (desired state) |
| The model snapshot / `__EFMigrationsHistory` | the **state** file (what Terraform believes exists) |
| `Add-Migration` generates a script you review | `terraform plan` shows the change list you review |
| `Update-Database` runs it | `terraform apply` runs it |
| SQL Server provider / PostgreSQL provider | `azurerm` provider / `kubernetes` provider |

### Providers: the plugins that talk to an API

Terraform itself knows nothing about Azure or Kubernetes. A **provider** is a plugin that translates resource blocks
into API calls for one platform:

- `azurerm` → Azure Resource Manager API (what ShopCore uses)
- `kubernetes` → the Kubernetes API server (the same API `kubectl` talks to)
- `helm` → installs Helm charts into a cluster (see section 2)

Same language, same commands, same state handling. Only the provider and the resource types change. That's why
Terraform skills carry across clouds.

### The files and building blocks

**A Terraform "module" is simply a folder of `.tf` files.** Terraform reads ALL `.tf` files in the folder and
merges them, in any order. The names `main.tf`, `variables.tf`, `outputs.tf`, `versions.tf`, `providers.tf` are a
convention so humans can find things; Terraform doesn't care. It does NOT read subfolders (our `values/` folder is
plain data that the code reads with `file()`).

The building blocks, with C# analogies:

| Block | What it is | C# analogy |
|---|---|---|
| `terraform { }` | settings: Terraform version, which providers, where state lives (backend) | the `.csproj`: target framewor k, `PackageReference`s |
| `provider "x" { }` | how to connect to that platform (which cluster, which subscription) | a connection string |
| `resource "type" "name" { }` | ONE thing that should exist and that Terraform manages: create, update, delete | an entity Terraform owns |
| `data "type" "name" { }` | READ something that exists but Terraform doesn't manage (e.g. an existing Key Vault) | a read-only query |
| `variable "x" { }` | an input | a method parameter |
| `locals { }` | named values computed inside the module | local variables |
| `output "x" { }` | a value the module returns | a return value / public property |
| `module "x" { }` | call another module (a folder), passing inputs | calling a method / `new SomeClass(...)` |

### Root module and child modules

- The **root module** is the folder you run `terraform` commands in. Here: `envs/local/`. It is the only module that
  has a backend (where state is stored) and provider settings (which cluster). **One root module = one state.**
- A **child module** is a folder that another module calls with a `module` block. Here: `modules/team-namespace/`.
  It is a reusable function: inputs in `variables.tf`, logic in `main.tf`, results in `outputs.tf`.
  A child module sees ONLY what is passed in. It cannot read the caller's variables, like a method can't read the
  caller's local variables. It inherits the provider connection from the root.

```
terraform/
  envs/local/               ROOT module: you cd here and run terraform. Backend, providers, module calls, values.
                            Real life: envs/dev, envs/staging, envs/prod = same modules, different values and a
                            separate state each (ShopCore: src/environments/test)
  envs/prod/                a second ROOT module, as a READING example for an imaginary AKS cluster (don't run it).
                            Same module call, different backend, connection, values and hardening.
                            Its README.md has the local-vs-prod table and the ways to organize environments.
  modules/team-namespace/   CHILD module: "one team's namespace with quota, defaults, PSA labels, RBAC".
                            Written once, called once per team (ShopCore: src/modules/*)
```

### Resource addresses

Every resource has an **address**. That is its identity in state, the way a primary key identifies a database row:

```
kubernetes_namespace_v1.this                                       <type>.<name>, inside a module
module.team["boutique"].kubernetes_namespace_v1.this               the same resource, for the "boutique" call of the module
module.team["status-api"].kubernetes_role_binding_v1.editors[0]    [0] because it uses count (section 5)
helm_release.argocd                                                in the root module
```

You see these in `plan` output, in `terraform state list`, and in `moved`/`import` blocks.

### References and the dependency graph

When one block uses a value from another, for example
`namespace = kubernetes_namespace_v1.this.metadata[0].name`, that **reference** tells Terraform "create the namespace
first". This is an **implicit dependency**. Terraform builds a graph from all references and runs independent
resources in parallel (10 at a time by default). When there is no reference but the order still matters, you add
**`depends_on`** (an explicit dependency). `main.tf` has one: the root app must wait for Argo CD.

### State: Terraform's memory

The state is a JSON document that maps each address to the real object it created (its ID and last known
attributes). Terraform needs it to:
- know that `module.team["boutique"].kubernetes_namespace_v1.this` *is* the namespace `boutique`, and that it created it;
- notice deletions: when you remove a block from the code, the address is still in state, so `plan` proposes to destroy it;
- detect **drift**: during `plan` it re-reads every object from the API (the "refresh") and compares.

Rules that come up in every interview:
- **Remote state, never on a laptop:** everyone and every pipeline must share one copy. That shared copy is the
  **backend**. ShopCore: a blob in an Azure Storage Account. Here: a Kubernetes Secret named
  `tfstate-default-devops-lab` in namespace `default`.
- **Locking:** two `apply`s at once would corrupt state, so the backend takes a lock (Azure: a blob lease;
  here: a Kubernetes Lease object). Details below.
- **State contains secrets in plain text** (every password you passed in, every generated key). So access to the
  backend = access to the secrets. Lock it down. The same goes for a saved plan file (`terraform plan -out=tfplan`):
  it contains the values too. **Never commit a plan or state file.** Details below.

#### Why state needs a lock

`plan` and `apply` work as read state → talk to the API → write state. If two runs overlap (you and a colleague,
or you and the pipeline, or two pipeline runs), both read the same old state:

```
run A: read state (v5) ─── create storage account X ───────────── write state v6 (has X)
run B:      read state (v5) ─── create function app Y ─────────────────────── write state v6 (has Y, NOT X)
```

Run B's write overwrites run A's. X exists in Azure, but the state no longer knows it. The next plan wants to
create X again: "already exists" errors, duplicates, or resources nobody manages (orphans). This is the classic
**lost update** problem. In .NET terms: two requests saving the same database row without a concurrency token.
Terraform's answer is pessimistic locking: take an exclusive lock before reading, release it after writing.
`plan` takes it as well, so the state can't change while you read the plan.

**What a "blob lease" is:** an Azure Storage feature, an exclusive lock on one blob (file) for a limited time or
until it is released. While Terraform holds the lease on `terraform.tfstate`, nobody else can write that blob. A
second run fails at once with `Error acquiring the state lock`, and the message shows who holds it (user, operation,
time). S3 uses a lock file next to the state (`use_lockfile`). Here it is a Kubernetes **Lease** object
(`kubectl get lease -n default`), the same kind of object the scheduler uses to elect a leader.

When a run crashes or is cancelled mid-apply, the lock can stay behind. Check that nothing is really running, then
`terraform force-unlock <LOCK_ID>` (Azure: or "Break lease" on the blob in the portal). Never as a habit: a lock
that "is in the way" usually means someone else is applying right now.

#### Why exposing state is a security problem

The state stores **every attribute of every resource**, in plain JSON, so Terraform can compare it next time.
`sensitive = true` on a variable only hides the value in the plan output. In the state it is still readable. In an
Azure state you typically find:

- the passwords and keys you passed in as variables (database admin password, VPN shared key, API credentials);
- secrets that **Azure generates and returns**: storage account access keys and connection strings, Service Bus and
  Event Hub connection strings, App Insights keys, ACR admin passwords;
- for AKS: `kube_admin_config`, a **cluster-admin certificate** for the whole cluster (unless local accounts are disabled);
- private keys from `tls_private_key`, generated passwords from `random_password`;
- a complete map of your infrastructure (names, IPs, subnets, firewall rules): ideal reconnaissance for an attacker.

So **read** access to state = read access to all those secrets. **Write** access is worse: an attacker who edits the
state can make your next `apply` change or destroy real resources.

How to protect it:
- Lock down the backend: only the pipeline's identity (and a break-glass admin group) may read it. Azure: RBAC
  (Storage Blob Data Contributor) with shared keys disabled, a private endpoint or firewall, soft delete and
  versioning to recover a damaged state.
- Keep secrets out of Terraform where you can: apps read them at runtime from Key Vault with a managed identity,
  instead of Terraform passing them through. Newer Terraform (1.11+) has **write-only arguments**: the provider sends
  the value but never stores it (e.g. `administrator_password_wo` on some Azure database resources; check the
  provider docs for `_wo` arguments).
- Never commit state or a saved plan. If one was committed, deleting the file is not enough (it stays in Git
  history): **rotate every secret in it**.
- In this lab the state is a Kubernetes Secret: anyone allowed to `get secrets` in `default` can read it. Kubernetes
  Secrets are only base64-encoded, not encrypted, unless etcd encryption is turned on. Fine here (there are no
  secrets in it), but it shows the rule: state access = secret access.
- **Never edit state by hand.** Use `terraform state mv/rm`, `moved` blocks and `import` blocks.

### The commands

| Command                       | What it does                                              |
|-------------------------------|-----------------------------------------------------------|
| `terraform init`              | downloads providers, connects the backend, writes the lock file |
| `terraform fmt`               | formats the code (like `dotnet format`)                   |
| `terraform validate`          | syntax and type check, no API calls                       |
| `terraform plan`              | shows what would change. **Changes nothing**              |
| `terraform apply`             | plans again, asks `yes`, makes the changes, writes state  |
| `terraform state list`        | what Terraform manages                                    |
| `terraform state show <addr>` | one object's recorded attributes                          |
| `terraform output`            | prints the outputs                                        |
| `terraform destroy`           | deletes everything in this state                          |

More on the three you'll use most:

- **init:** run it once per folder, and again after changing providers, modules or the backend. Providers go into
  `.terraform/`. The lock file `.terraform.lock.hcl` pins exact provider versions + checksums: **commit it**, like
  `packages.lock.json`.
- **plan:** reads state, refreshes it from the API, compares with the code, and prints the change list:
  `+` create, `~` update in place, `-/+` destroy and recreate, `-` destroy.
- **apply:** executes in graph order and writes state after each resource. `terraform apply tfplan` runs a
  **saved** plan exactly. That's what pipelines do: plan in one step, approve, apply that same file.

### Version constraints

`version = "~> 2.36"` means ">= 2.36 and < 3.0": take minor updates, never a new major version (majors may break
your code). `">= 4.27.0"` (no upper bound) would also accept 5.0 on the next `init -upgrade`. The lock file protects
you until then, but `~>` states the intent.

---

## 2. Helm in two minutes (needed for `helm_release`)

Argo CD is not one YAML file. It's about 30 Kubernetes objects (Deployments, Services, ConfigMaps, RBAC, CRDs).
Nobody writes those by hand; you install a **Helm chart**.

| Helm           | What it is                                              | NuGet analogy           |
|----------------|---------------------------------------------------------|-------------------------|
| **chart**      | a package of templated Kubernetes YAML (`argo-cd`)      | a NuGet package         |
| **repository** | a URL where charts are published                        | a package feed          |
| **values**     | the chart's settings: its defaults + your overrides     | `appsettings.json`      |
| **release**    | one installed copy of a chart, with a name (`argocd`)   | an installed instance   |

- The repository here is `https://argoproj.github.io/argo-helm` (like nuget.org).
- Values: the defaults come with the chart; you override some of them in your own YAML file.
- Release: Helm remembers what it installed under that name, so upgrades and uninstalls are clean.

`resource "helm_release"` in Terraform = Terraform runs `helm upgrade --install` for you and keeps the release in
its state. You don't need the `helm` CLI for Terraform to work; the provider has Helm built in. The CLI is useful
for looking (`helm list -A`, `helm show values argo/argo-cd`).

---

## 3. Argo CD: just enough for this phase (the full story is Phase 3)

**The problem it solves:** you keep your Kubernetes YAML in Git. Something has to apply it to the cluster, keep
applying it when Git changes, and notice when someone changes the cluster by hand. Argo CD is that something.

**What it is physically:** a few pods in the namespace `argocd` (a UI/API server, a component that clones Git and
renders the YAML, and a controller that compares and applies). It runs *inside* the cluster and *pulls* from Git.

**Its unit of work is an `Application` object.** Kubernetes can be extended with new object types, called CRDs
(Custom Resource Definitions). Installing Argo CD adds the type `Application`. One Application says:

> "Take this folder (or Helm chart) from this Git repo at this branch, put it into this cluster and namespace,
> and keep it identical to Git."

**App-of-apps:** the folder `gitops/argocd-apps/` contains one Application file per component (boutique,
status-api, Prometheus...). The **root app** is an Application whose folder is `gitops/argocd-apps/` itself. So
Argo CD applies the root app → that creates the other Applications → each of those deploys its component. Terraform
only has to create the root app; adding a new component later is just adding a file to Git.

**Why Terraform installs Argo CD:** something has to install the installer. Argo CD can't deploy itself before it
exists. That one-time step is called **bootstrapping**, and it's Terraform's job here. (Many teams later let Argo CD
manage its own upgrades from Git as well. For this lab, Terraform keeps that job.)

**What you'll notice:** the moment `terraform apply` finishes, Argo CD starts deploying everything in `gitops/`.
That takes 5-10 minutes the first time (image downloads). Watching that is Phase 3.

---

## 4. Before you run it (prerequisites)

1. **Branch name.** Argo CD (the root app and every file in `gitops/argocd-apps/`) and the CI workflow follow
   the branch **`main`**, but your GitHub repo only has **`master`**. Argo CD would fail with "unable to resolve 'main'".
   Rename the branch once:
   ```powershell
   git branch -m master main
   git push -u origin main
   gh repo edit --default-branch main
   git push origin --delete master
   ```
2. **The main cluster runs, and kubectl points at it.** The backend and provider settings name the context
   `minikube`:
   ```powershell
   minikube stop -p sched; minikube stop -p upg     # free RAM and the shared inotify pool (see upgrade.md)
   minikube start                                    # the main profile created by scripts/bootstrap.ps1
   kubectl config use-context minikube
   kubectl get nodes                                 # Ready
   ```
3. Your repo is pushed to GitHub and `terraform.tfvars` has its URL (`scripts/set-repo.ps1` did that in Phase 0).
   Argo CD reads from GitHub, not from your disk: **only pushed commits count.**

---

## 5. This folder, file by file (read in this order)

Each file has comments on every line. This is the map:

| File | Role | Key ideas |
|---|---|---|
| `envs/local/versions.tf` | which Terraform version and providers; where state lives | `required_providers`, `~>`, `backend "kubernetes"` |
| `envs/local/providers.tf` | how to connect: kubeconfig + context | provider config, why helm needs its own |
| `envs/local/variables.tf` | the inputs of the root module | types, `object`, `optional`, `default`, `null` |
| `envs/local/terraform.tfvars` | the VALUES for those inputs | loaded automatically; one entry per team |
| `envs/local/main.tf` | what to build: N team namespaces, Argo CD, the root app | `module` + `for_each`, `helm_release`, `depends_on`, `templatefile` |
| `modules/team-namespace/variables.tf` | the module's inputs | `validation` blocks |
| `modules/team-namespace/main.tf` | 4 resources per team | references, `merge`, `count` for an optional resource |
| `modules/team-namespace/outputs.tf` | what the module returns | |
| `envs/local/outputs.tf` | what the root prints after apply | `for` expression |
| `envs/local/values/argocd.yaml` | Helm values for Argo CD | not Terraform: data passed to Helm |
| `envs/local/values/root-app.yaml.tftpl` | the root Application, as values for the `argocd-apps` chart | a template: `${repo_url}` is filled in by Terraform |

How the pieces flow at run time:

```
terraform.tfvars ──values──> variables.tf (root) ──var.teams──> main.tf
                                                                  │ module "team" for_each = var.teams
                                                                  │   boutique   ─┐
                                                                  │   status-api ─┴─> modules/team-namespace (one call per key)
                                                                  │                     namespace, quota, limit range, [role binding]
                                                                  │ helm_release.argocd   (chart argo-cd + values/argocd.yaml)
                                                                  │ helm_release.root_app (chart argocd-apps + root-app.yaml.tftpl)
                                                                  v        └─> Application "root" ──> gitops/argocd-apps/ (Phase 3)
                                                              outputs.tf
```

---

## 6. Run it

```powershell
cd terraform\envs\local
terraform init          # downloads kubernetes + helm providers into .terraform\, connects the backend,
                        # creates .terraform.lock.hcl (commit it)
terraform validate
terraform plan          # expect: Plan: 9 to add, 0 to change, 0 to destroy
```

**Read the plan before applying.** Where the 9 come from:

| Address | Count |
|---|---|
| `module.team["boutique"]`: namespace, resource quota, limit range (no `editor_group` → no role binding) | 3 |
| `module.team["status-api"]`: the same 3 + `kubernetes_role_binding_v1.editors[0]` | 4 |
| `helm_release.argocd`, `helm_release.root_app` | 2 |

```powershell
terraform apply         # shows the plan again, type "yes". Argo CD install waits until its pods are Ready (a few minutes)
terraform output        # team_namespaces = { boutique = "boutique", status-api = "status-api" }
terraform state list    # the 9 addresses
terraform state show 'module.team[\"boutique\"].kubernetes_resource_quota_v1.this'
kubectl get secret -n default | Select-String tfstate     # your state lives here: tfstate-default-devops-lab
kubectl get ns --show-labels | Select-String team          # the namespaces, with PSA labels
helm list -A                                                # argocd and root-app releases
kubectl get applications -n argocd                         # root + the apps it created (Phase 3 starts here)
```

Open Argo CD: `kubectl -n argocd port-forward svc/argocd-server 8080:80`, browse http://localhost:8080, user `admin`, password: xvuFp3ZA6reQ3vgj

```powershell
kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | % { [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($_)) }
```

---

## 7. You've done this before: ShopCore vs this lab

A typical Azure repo (like `ShopCore.Infrastructure.Terraform`) uses **the same concepts**. Only the target is different:

|                 | Azure repo (ShopCore)                         | This lab                                      |
|-----------------|-----------------------------------------------|-----------------------------------------------|
| Root module     | `src/environments/test/`                      | `terraform/envs/local/`                       |
| Child modules   | `src/modules/*`, mostly one Azure resource each | `modules/team-namespace/`: 4 resources = one "tenant" |
| Provider        | `azurerm` → Azure Resource Manager            | `kubernetes` + `helm` → the cluster's API     |
| Authentication  | `az login` / service principal                | kubeconfig context `minikube`                 |
| Backend         | blob in a Storage Account made by hand first  | Secret in the cluster, which exists first     |
| What it creates | the infrastructure: RG, VNet, APIM, Container Apps, PostgreSQL | objects in a cluster: namespaces, quotas, RBAC, Argo CD |
| Similar things  | one module call per service (order, punchout, erp) | ONE module call with `for_each` over a map |
| App deployments | Terraform sets the Container Apps' image      | stops at Argo CD; Git + Argo CD deploy apps   |
| Secrets         | `sensitive` variables from the pipeline       | none in Terraform (Sealed Secrets, Phase 6)   |

The three differences worth understanding:

1. **Same language, different target.** Nothing changes in `init/plan/apply`, state, modules or variables. You swap
   the provider. The hardest part of Terraform (state, plan reading, module design) transfers 1:1.
2. **Module design.** A module that wraps a single resource (`resource_group` = one `azurerm_resource_group`) adds a
   layer without adding meaning. A good module is a **meaningful unit** ("a team's namespace with its guard rails",
   "a container app with its identity, DNS record and alerts") that you call several times. The three service calls
   in the Azure repo are a `for_each` candidate:
   ```hcl
   module "service" {
     source   = "../../modules/container_app"
     for_each = { order = {...}, punchout = {...}, erp = {...} }   # add a service = add one map entry
     name     = "${var.resource_prefix}-${each.key}-${var.environment}"
     ...
   }
   ```
   Interview question "How do you create near-identical resources?" → module + `for_each` over a map
   (`for_each` over `count`, because map keys are stable identities; see exercise 2).
3. **Who deploys the apps.** In the Azure repo, the app definitions live in Terraform. So either every release goes
   through a Terraform run, or the pipeline changes the apps behind Terraform's back (drift). In the lab, Terraform's
   job ends with the platform. App releases are Git commits that Argo CD applies, many times a day, with no
   Terraform involved. With AKS you would typically have **two Terraform root modules** (1: network + AKS + ACR with
   `azurerm`; 2: this baseline with `kubernetes`/`helm`) and **Argo CD** for the apps.

---

## 8. Exercises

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
`sensitive` only hides the value in plan output. It is still in plain text in state and in saved plan files.

**4. Drift.** Someone "fixes" production by hand:

```powershell
kubectl -n boutique edit resourcequota boutique-quota   # change limits.cpu from "8" to "20", save
terraform plan                       # shows ~ update in-place: limits.cpu 20 -> 8. That is drift.
terraform apply -refresh-only        # option A: accept reality into state (then fix the code to match)
terraform apply                      # option B: enforce the code, revert the manual change
```

Discuss: how do you detect drift continuously? (Scheduled `terraform plan -detailed-exitcode` in CI, exit code 2 = drift, alert.)
Compare with Argo CD: it does the same comparison every minute and can revert automatically (`selfHeal`).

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
| minikube creates the cluster | Terraform `azurerm_kubernetes_cluster` in its own root module | `aws_eks_cluster` (often via the `terraform-aws-modules/eks` module) |
| `backend "kubernetes"` | `backend "azurerm"` (Storage Account blob, lease lock) | `backend "s3"` with `use_lockfile = true` (DynamoDB locking is deprecated) |
| kubeconfig auth | OIDC federated identity from the pipeline, no stored secret | IAM role assumed via OIDC |
| `envs/local` | `envs/dev`, `envs/prod` per subscription, or workspaces | same, per account |
