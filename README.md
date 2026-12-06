# DevOps Lab: from Senior SWE to Senior DevOps, on minikube, for $0

A hands-on path through everything in the job spec that does not require a cloud bill:
Kubernetes, Terraform, GitOps with Argo CD, CI/CD with GitHub Actions, full observability
(metrics, logs, traces), security, and AIOps with a local LLM and Claude Code.

Every phase ends with **"interview hooks"**: the questions from the real interview this phase lets you
answer from experience, not from memory. Full answers live in [`docs/interview-answers.md`](docs/interview-answers.md).

## The architecture you end up with

```
                 GitHub (your repo = single source of truth)
                  |  push            ^ commit new image tag
                  v                  |
          GitHub Actions: test -> build -> Trivy scan -> push to GHCR -> bump tag
                                                                  |
  Terraform (state in a k8s Secret)                               |
    -> namespaces, quotas, RBAC, Argo CD                          |
                     |                                            v
                     +--> Argo CD (app-of-apps) <---- watches gitops/ folder
                              |
      +-----------+-----------+------------+-------------+-------------+
      v           v           v            v             v             v
  boutique    status-api   kube-prom-   Loki          Tempo         Alloy (agent:
  (11 micro-  (your own    stack:       (logs)        (traces)      logs -> Loki,
  services)   app, /metrics) Prometheus,                            OTLP -> Tempo)
                             Alertmanager, Grafana
                                   |
                                   v  alerts (webhook)
                           alert-explainer --> Ollama (local LLM on Windows host)
                           k8sgpt ----------^
                           Claude Code (skill + safety hook) drives kubectl
```

## Prerequisites (Windows)

Install with `winget` (PowerShell):

```powershell
winget install Kubernetes.minikube Kubernetes.kubectl Helm.Helm Hashicorp.Terraform Git.Git GitHub.cli Ollama.Ollama
# Docker Desktop is the easiest minikube driver on Windows; Hyper-V also works.
```

Plus: a free GitHub account, Python 3.12 (for the sample app tests), and Claude Code if you want phase 7 fully.

Run shell commands in **PowerShell** unless a block is marked `bash`. Everything `kubectl`/`helm`/`terraform` is identical in both.

### Sizing: pick your cluster by RAM

| Host RAM | Main cluster (`minikube` profile) | What to skip |
|---|---|---|
| 16 GB | 1 node, 4 CPU, 8 GB | Run Tempo only when doing tracing; use a 7B or smaller LLM |
| 32 GB+ | 2 nodes, 4 CPU, 8 GB each | Nothing |

Phase 1 scheduling drills use a **separate, tiny 3-node profile** (`sched`) that you delete afterwards.

---

## Phase 0: Cluster (30 min)

Your current minikube probably uses the default CNI, which **ignores NetworkPolicies**. Recreate it with Calico:

```powershell
minikube delete
.\scripts\bootstrap.ps1            # or: .\scripts\bootstrap.ps1 -Nodes 2
```

The script starts minikube with Calico, enables `metrics-server` and `ingress`, and adds the Helm repos.

Before Phase 2 and 3, create a GitHub repo from this folder and point the manifests at it:

```powershell
git init; git add .; git commit -m "lab: initial"
gh repo create devops-lab --public --source . --push
.\scripts\set-repo.ps1 -GitHubUser <your-github-username>
git commit -am "point gitops at my repo"; git push
```

Public is simplest (Argo CD and minikube pull without credentials). Private works too; Phase 6 shows how.

---

## Phase 1: Kubernetes fundamentals (1-2 evenings) -> [`01-k8s-fundamentals/`](01-k8s-fundamentals/README.md)

Node vs pod vs container, static pods, workload types, control plane, quotas, scheduling
(taints, affinity, topology spread, PDB), RBAC, and a **debugging dojo** with 7 deliberately broken workloads.
Ends with a **cluster upgrade drill** (cordon, drain, upgrade control plane first, then nodes).

Interview hooks: node/pod/container/static pod, deployment types, control plane components,
ResourceQuota/LimitRange, pod placement, debugging an unhealthy pod, cluster upgrades.

## Phase 2: Terraform bootstraps the platform (1 evening) -> [`terraform/`](terraform/README.md)

Terraform (kubernetes + helm providers) creates team namespaces with quotas from **one module and `for_each`**,
installs Argo CD and the app-of-apps root. State goes into a **Kubernetes Secret with locking** (remote state, no cloud).
Exercises: drift (edit a quota by hand, detect it, fix it), `import`, `moved`, `-refresh-only`.

Interview hooks: what goes in a resource block, code organization, near-identical resources, variable sources, state and drift.

## Phase 3: GitOps with Argo CD (1 evening) -> [`gitops/`](gitops/README.md)

App-of-apps deploys Online Boutique (Google's 11-service demo), your own `status-api`, and all observability
components from Git. Exercises: change replicas in Git and watch sync; `kubectl edit` something and watch self-heal; roll back.

Interview hooks: how Argo CD works (desired state in Git, reconcile loop, pull vs push), sync waves, drift.

## Phase 4: Observability (1-2 evenings) -> [`docs/observability.md`](docs/observability.md)

Metrics (Prometheus + Grafana), logs (Loki via Alloy), traces (OpenTelemetry -> Alloy -> Tempo), alerts
(PrometheusRule -> Alertmanager). Your `status-api` exposes RED metrics and has endpoints to inject latency, errors and memory leaks so you can watch alerts fire.

Interview hooks: how observability is achieved, the three pillars, SLO style alerts, USE vs RED.

## Phase 5: CI/CD (1 evening) -> [`.github/workflows/status-api.yaml`](.github/workflows/status-api.yaml), [`docs/cicd.md`](docs/cicd.md)

Test, lint, build, Trivy scan, push to GHCR, then the pipeline **commits the new image tag** to `gitops/` and Argo CD deploys it.
Optional: a self-hosted runner **inside the cluster** (Actions Runner Controller) to show how a pipeline reaches private resources.

Interview hooks: "pipeline needs access to a cloud resource": OIDC federation vs stored secrets vs self-hosted runners in the network.

## Phase 6: Security (1 evening) -> [`docs/security.md`](docs/security.md)

NetworkPolicies (default deny + allow list, already in the boutique app), Pod Security Admission,
RBAC least privilege, Sealed Secrets, image scanning, pinning CI actions to SHAs (with a real 2026 incident as the "why").

Interview hooks: secure pod-to-pod communication, secret storage, supply chain.

## Phase 7: AIOps and AI-assisted engineering (1-2 evenings) -> [`aiops/`](aiops/README.md)

* Run an LLM locally with Ollama and **measure** what temperature, top-k and top-p do.
* `k8sgpt analyze --explain` against the broken workloads from Phase 1, fully local.
* `alert-explainer`: Alertmanager webhook -> fetch pod logs -> LLM writes a triage note.
* Claude Code wired into the repo: `CLAUDE.md` (instructions), a **skill** for incident triage, and a **hook** that blocks destructive `kubectl` commands.

Interview hooks: K and T parameters, what makes a good prompt, have you run an LLM locally, instructions/skills/hooks.

## Phase 8: Game days

Break things on purpose with [`scripts/chaos.ps1`](scripts/chaos.ps1) and debug them using only Grafana, `kubectl`, and Claude.
Write a 5-line postmortem for each in `docs/postmortems/`. These become your interview stories.

---

## How to talk about this in the interview

"I built a local platform: Terraform bootstraps the cluster baseline and Argo CD; everything else is GitOps.
CI builds, scans and pushes images and promotes them by committing a tag. Observability covers metrics, logs and traces with alerting,
and I added an AIOps loop where alerts get an LLM triage note from a model running locally, so no data leaves the machine."

Be honest that it is a lab, then show you know where it differs from production (managed control plane,
remote state in object storage, OIDC instead of tokens, HA Prometheus, object storage for Loki and Tempo).
