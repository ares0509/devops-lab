# bootstrap.ps1: starts the main lab cluster and registers the Helm chart repositories the lab uses.
#
# Usage:  .\scripts\bootstrap.ps1 [-Nodes 2] [-Cpus 4] [-Memory 8g] [-Driver docker]
#
# WHAT THIS SCRIPT IS (and is not)
#   It is the only imperative step of the lab: create the cluster, prepare your local Helm client.
#   It does NOT install Argo CD, Prometheus or the apps. Terraform (Phase 2) installs Argo CD, and
#   Argo CD (Phase 3) installs everything else from Git. Keeping the imperative part this small is
#   deliberate: everything after it is declarative, versioned and reproducible.
#   Interview line: "Bootstrap is the one thing you can't GitOps, so you keep it tiny and idempotent."
#
# SAFE TO RE-RUN (idempotent)
#   `minikube start` on an existing profile just starts it again, and `helm repo add --force-update`
#   overwrites an existing entry instead of failing. A half-failed run can simply be run again.

param(
  [int]$Nodes = 1,           # 1 node fits a 16 GB host. 2 nodes let you see real spreading/anti-affinity (README sizing table).
  [int]$Cpus = 4,            # per node
  [string]$Memory = "8g",    # per node
  [string]$Driver = "docker" # Docker Desktop is the most reliable minikube driver on Windows; "hyperv" also works.
)

# "Stop" makes PowerShell cmdlet errors fatal. It does NOT catch failures of native programs
# (minikube, kubectl, helm) in Windows PowerShell 5.1: they only set $LASTEXITCODE and the script
# carries on. That is how a broken step can scroll past unnoticed, so every native call below goes
# through Invoke-Checked, which turns a non-zero exit code into a real error.
$ErrorActionPreference = "Stop"

function Invoke-Checked {
  param([string]$What, [scriptblock]$Command)
  & $Command
  if ($LASTEXITCODE -ne 0) { throw "$What failed (exit code $LASTEXITCODE). Fix the error above and re-run; the script is safe to repeat." }
}

# ---------------------------------------------------------------------------------------------------
# STEP 1: start the cluster with Calico as the CNI
#
# Why Calico: a NetworkPolicy is just an API object. The API server accepts it, but enforcing it is
# the CNI plugin's job. minikube's default CNI does not enforce policies, so they would be silently
# ignored: the worst kind of failure, because you believe you are protected. Phase 6 (default-deny
# for boutique) and the `netpol-block` chaos drill only make sense on an enforcing CNI.
# Interview line: "NetworkPolicy needs a CNI that enforces it, e.g. Calico or Cilium."
#
# The CNI is chosen when the cluster is created. On an existing cluster this flag changes nothing,
# which is why the README says `minikube delete` first.
# ---------------------------------------------------------------------------------------------------
Write-Host "[1/5] Starting minikube: $Nodes node(s), $Cpus CPU and $Memory each, Calico CNI" -ForegroundColor Cyan
Invoke-Checked "minikube start" { minikube start --driver=$Driver --nodes=$Nodes --cpus=$Cpus --memory=$Memory --cni=calico }

# ---------------------------------------------------------------------------------------------------
# STEP 2: metrics-server
#
# Why: it serves the Resource Metrics API (metrics.k8s.io). `kubectl top` and the
# HorizontalPodAutoscaler read CPU/memory from it; without it an HPA shows <unknown> and never scales.
# It is not a monitoring system: it keeps only the latest value in memory. History, dashboards
# and alerts come from Prometheus (Phase 5). Knowing the difference is a common interview question.
# ---------------------------------------------------------------------------------------------------
Write-Host "[2/5] Enabling metrics-server (kubectl top, HPA)" -ForegroundColor Cyan
Invoke-Checked "metrics-server addon" { minikube addons enable metrics-server }

# ---------------------------------------------------------------------------------------------------
# STEP 3: ingress controller (ingress-nginx)
#
# Why: same pattern as the CNI. An Ingress object does nothing until a controller watches it and
# configures a proxy. The lab manifests use port-forwards today; this addon is there so the Ingress
# exercises work without extra setup.
# Interview context: the ingress-nginx project was retired in 2026 and the Gateway API is the
# successor (more expressive routing, roles split between platform and app teams). Worth knowing
# which one a target company runs.
# ---------------------------------------------------------------------------------------------------
Write-Host "[3/5] Enabling the ingress controller" -ForegroundColor Cyan
Invoke-Checked "ingress addon" { minikube addons enable ingress }

# ---------------------------------------------------------------------------------------------------
# STEP 4: register Helm chart repositories on YOUR machine
#
# Why, when Argo CD installs the charts itself: the cluster never reads this list. Argo CD pulls
# from the repoURL in each Application (gitops/argocd-apps/*.yaml), and Terraform has its own
# `repository` field. These local entries are for you, to inspect a chart before deploying it:
#   helm search repo sealed-secrets --versions       which versions exist (for pinning)
#   helm show values sealed-secrets/sealed-secrets   the defaults you override in gitops/values/
#   helm template ...                                render manifests locally to see what will be applied
#
# --force-update: if a repo name is already registered with an old URL, replace it instead of failing.
# That matters when a project moves, as sealed-secrets did (below).
#
# Keep these URLs in sync with the repoURLs in gitops/argocd-apps/: when a chart moves, both change.
# ---------------------------------------------------------------------------------------------------
Write-Host "[4/5] Registering Helm repositories" -ForegroundColor Cyan
$helmRepos = [ordered]@{
  # Argo CD itself and the argocd-apps chart (root app). Installed by Terraform in Phase 2.
  "argo"                 = "https://argoproj.github.io/argo-helm"
  # kube-prometheus-stack: Prometheus, Alertmanager, Grafana, node-exporter, kube-state-metrics (Phase 5).
  "prometheus-community" = "https://prometheus-community.github.io/helm-charts"
  # Alloy, the collection agent: pod logs -> Loki, OTLP traces -> Tempo (Phase 5).
  "grafana"              = "https://grafana.github.io/helm-charts"
  # Loki (logs) and Tempo (traces). Their charts moved here from the grafana repo in 2026.
  "grafana-community"    = "https://grafana-community.github.io/helm-charts"
  # Sealed Secrets controller (Phase 6). The project moved from the bitnami-labs GitHub org to bitnami;
  # the old site https://bitnami-labs.github.io/sealed-secrets is gone (GitHub Pages 404).
  "sealed-secrets"       = "https://bitnami.github.io/sealed-secrets"
}
foreach ($repo in $helmRepos.GetEnumerator()) {
  Invoke-Checked "helm repo add $($repo.Key)" { helm repo add $repo.Key $repo.Value --force-update }
}

# ---------------------------------------------------------------------------------------------------
# STEP 5: download the repo indexes
#
# Why: `helm repo add` registers a URL; `helm repo update` downloads each repo's index.yaml (the
# list of charts and versions) into a local cache. Without it `helm search` shows stale or no versions.
# It fails if any single repo is unreachable, so a dead URL shows up here, not later.
# ---------------------------------------------------------------------------------------------------
Write-Host "[5/5] Downloading chart indexes" -ForegroundColor Cyan
Invoke-Checked "helm repo update" { helm repo update }

# ---------------------------------------------------------------------------------------------------
# CHECK: are the nodes Ready?
#
# Why this check means something: a node only turns Ready once its kubelet is healthy AND the CNI
# has set up pod networking. If Calico failed, nodes stay NotReady and pods stay Pending.
# Debug that with: kubectl -n kube-system get pods -l k8s-app=calico-node
# ---------------------------------------------------------------------------------------------------
kubectl get nodes -o wide
Write-Host "Done. Next: 01-k8s-fundamentals\README.md" -ForegroundColor Green
