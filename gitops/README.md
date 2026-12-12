# Phase 3: GitOps with Argo CD

Terraform (Phase 2) installed Argo CD and one **root** Application pointing at `gitops/argocd-apps/`.
Every file there is itself an Application (the **app-of-apps** pattern), so adding a component = adding one YAML file.

```
gitops/
  argocd-apps/   one Application per component (the "what runs")       <- root app watches this
  apps/          plain manifests / kustomize for our own workloads     <- boutique, status-api, aiops
  values/        Helm values for third-party charts                    <- kube-prometheus-stack, loki, ...
```

Sync waves (`argocd.argoproj.io/sync-wave`) order things: wave 0 = CRDs and operators (Prometheus, Sealed Secrets),
wave 1 = logging and tracing backends, wave 2 = applications.

## Watch it come up

```powershell
kubectl -n argocd port-forward svc/argocd-server 8080:80     # http://localhost:8080
kubectl get applications -n argocd -w
```

First sync takes 5-10 minutes on a laptop (image pulls). `status-api` stays `Degraded` (ImagePullBackOff) until CI has published an image in Phase 5. That is expected.

**If pods hang in `ContainerCreating` / `RunContainerError: context deadline exceeded` for many minutes**
(typically the monitoring pods, which start last), check the kernel's inotify limit before anything else:

```powershell
minikube ssh "echo in use: `$(sudo find /proc/*/fd -lname 'anon_inode:inotify' 2>/dev/null | wc -l) of `$(cat /proc/sys/fs/inotify/max_user_instances)"
minikube ssh "sudo journalctl -u containerd --no-pager | grep -c 'too many open files'"
```

containerd keeps one inotify instance per running container (to notice OOM kills), so about 40 pods use up the
WSL2 kernel's default of 128 by themselves. New containers then can't start. Real node images ship a much higher
limit (EKS and GKE node images set 8192). Raise it (the minikube node is a privileged container, so this sets it
for the whole WSL2 kernel until `wsl --shutdown` or a reboot), then delete the stuck pods so they start again:

```powershell
minikube ssh "sudo sysctl -w fs.inotify.max_user_instances=8192"
kubectl get pods -A | Select-String "ContainerCreating|RunContainerError|CreateContainerError"   # delete those pods
```

To make it permanent, put `kernelCommandLine = sysctl.fs.inotify.max_user_instances=8192` under `[wsl2]` in
`%UserProfile%\.wslconfig` and run `wsl --shutdown` (this stops all clusters; start them again afterwards).
Deleting a pod here isn't drift: the Deployment/DaemonSet recreates it unchanged from Git.

**If the limit is already 8192 but pods still hang in `Terminating` / `ContainerCreating`** and containerd logs
`failed to get task ... context deadline exceeded` or `failed to reserve sandbox name`, look for stuck processes:

```powershell
minikube ssh "ps -eo stat,pid,cmd | awk '`$1 ~ /^D/' | head"   # runc processes in state D = stuck in the kernel
```

State `D` ("uninterruptible sleep") is a process blocked inside a kernel call. It ignores every signal, even
`kill -9`, and containerd waits on it forever. Restarting containerd doesn't help; only restarting the kernel
does. So: create the `.wslconfig` above first (otherwise the limit is back to 128 after the restart), then
`minikube stop`, `wsl --shutdown`, start Docker Desktop, `minikube start`.
Interview angle: "A node with D-state processes is broken even when it says Ready. In the cloud you don't
debug it: cordon, drain, let node auto-repair replace it (GKE/AKS auto-repair, EKS node health monitoring)."

Open the shop: `kubectl -n boutique port-forward svc/frontend-external 8081:80` -> http://localhost:8081
(keep that terminal open; Ctrl+C ends it).

Why a port-forward: upstream, `frontend-external` is `type: LoadBalancer`, but minikube has no cloud to create a
load balancer, so `apps/boutique/kustomization.yaml` patches it to ClusterIP (01-k8s-fundamentals section 3,
"Who creates that load balancer?"). A ClusterIP is only reachable inside the cluster. `port-forward` builds a
tunnel: your laptop:8081 → API server → kubelet → one frontend pod's port. It's a developer tool. It goes to a
single pod, stops when you close the terminal, and doesn't pass through NetworkPolicies or load balancing. Real
users would come in through a LoadBalancer or an Ingress/Gateway with a DNS name. To try that path locally: run
`minikube addons enable ingress`, add an Ingress for `frontend` (in Git, so Argo CD applies it), and run `minikube tunnel`.

## Exercises

1. **Change via Git.** Set `replicas: 3` in `apps/status-api/deployment.yaml` (and `minReplicas: 3` in the HPA, or the HPA wins: why?). Commit, push, watch Argo sync within ~60s.
2. **Self-heal.** `kubectl -n aiops scale deploy alert-explainer --replicas=0`. Within seconds Argo CD sets it back
   to 1 (`kubectl get deploy -n aiops -w`). This is drift correction, the same idea as `terraform plan` + `apply`,
   but continuous.
   Now try `kubectl -n boutique scale deploy adservice --replicas=0`: it is **not** reverted, and the app stays
   Synced. Why? Google's manifests don't set `replicas` for adservice (check:
   `kubectl kustomize apps/boutique | Select-String replicas` finds only loadgenerator). Argo CD only compares the
   fields that Git declares; a field Git leaves out isn't Argo CD's business, so changing it isn't drift. That's
   by design: it's how an HPA can own `replicas` without fighting Argo CD (leave `replicas` out of Git when an HPA
   manages it). Put it back with `kubectl -n boutique scale deploy adservice --replicas=1`.
   Interview line: "Self-heal only covers what's in Git. Anything you don't declare, someone else can change."
3. **Prune.** Delete `apps/status-api/hpa-pdb.yaml` from the kustomization and push. The HPA and PDB disappear from the cluster. Put them back.
4. **Rollback.** In the UI: status-api -> History and Rollback shows each sync with its commit. Try Rollback: Argo CD
   refuses while auto-sync is on. Turn auto-sync off in the UI and watch `root` turn it back on within seconds: the
   status-api Application itself is defined in Git, so a UI change to it is drift. With automated GitOps the
   rollback is `git revert <sha>`, a new commit that undoes the old one (history stays, it goes through review
   like any change). Do it for exercise 3: revert the commit that removed `hpa-pdb.yaml` and push.
   Careful: `git revert` undoes the WHOLE commit. If that commit also changed other files, restore just the one
   file instead: `git checkout <sha>~1 -- <path>`.
5. **Diff before merge.** `argocd app diff status-api --local gitops/apps/status-api` (install the `argocd` CLI with winget) shows what a change would do.
6. **Break the YAML** on purpose (wrong indentation), push, and find the error in the Argo UI (`ComparisonError`).

## How Argo CD works (say this in the interview)

* Git holds the **desired state**. Argo CD's application controller continuously renders it (Helm/Kustomize/plain YAML),
  compares it with the **live state** from the API server, and reports `Synced/OutOfSync` and `Healthy/Degraded`.
* With automated sync it applies the difference; `selfHeal` reverts manual changes; `prune` deletes resources removed from Git.
* It is **pull-based**: the agent runs inside the cluster and pulls from Git. CI needs no cluster credentials and the API server needs no inbound access.
* Components: `argocd-server` (UI/API), `repo-server` (clones and renders manifests), `application-controller` (diff + sync), `applicationset-controller` (generate many apps from templates, e.g. one per cluster or per folder), Redis (cache).
* Multi-environment: one folder or overlay per env (`overlays/dev`, `overlays/prod`), promotion = PR that changes the prod overlay's image tag.
  Worked example with staging + prod overlays on top of status-api: [examples/overlays/](examples/overlays/README.md).

## The alternative: push-based deploys (no GitOps)

Still very common, especially with Azure DevOps. The pipeline itself deploys: after building and pushing
the image, a deploy step logs in to the cluster and runs the deploy command from the agent.

```
push-based:  CI agent ──(kube credentials)──> API server        "pipeline pushes into the cluster"
pull-based:  CI agent ──(git commit)──> Git <──(pulls)── Argo CD in the cluster
```

A typical push deploy step:

```bash
az aks get-credentials -g rg-prod -n aks-prod     # or EKS: aws eks update-kubeconfig. Login via OIDC (no stored password)
helm upgrade --install web ./chart -n web \
  --set image.tag=sha-1a2b3c4 --atomic --wait --timeout 5m   # --atomic: roll back automatically if it fails
# or with plain YAML:
kustomize edit set image web=myacr.azurecr.io/web:sha-1a2b3c4 && kubectl apply -k .
kubectl rollout status deploy/web -n web --timeout=5m       # make the pipeline fail if pods never get Ready
```

People usually use Helm here rather than bare `kubectl apply`. `apply` never deletes objects you removed from
your files, but Helm tracks what each release installed and removes the leftovers.

| | Push (pipeline deploys) | Pull (GitOps, this lab) |
|---|---|---|
| Who talks to the cluster | the CI agent | Argo CD, from inside |
| Cluster credentials | stored in CI (a high-value secret) | none in CI |
| Private cluster | needs a self-hosted agent inside the network | works as is (Argo pulls outward) |
| Drift (`kubectl edit` by hand) | stays until the next deploy, unnoticed | shown and reverted within ~60s |
| Deleted files | `kubectl apply` leaves orphans (Helm doesn't) | `prune` deletes them |
| Rollback | re-run an older pipeline / `helm rollback` | `git revert` |
| Many clusters | one deploy step per cluster | each cluster's Argo pulls |
| Simplicity | one tool (the pipeline), easy to follow | another system to run and learn |

Interview line: "Both work. Push is simpler and fine for a few clusters. Pull/GitOps keeps cluster credentials
out of CI, works with private clusters, and corrects drift continuously, which matters more as the number
of clusters and teams grows."
