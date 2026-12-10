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

Open the shop: `kubectl -n boutique port-forward svc/frontend-external 8081:80` -> http://localhost:8081

## Exercises

1. **Change via Git.** Set `replicas: 3` in `apps/status-api/deployment.yaml` (and `minReplicas: 3` in the HPA, or the HPA wins: why?). Commit, push, watch Argo sync within ~60s.
2. **Self-heal.** `kubectl -n boutique scale deploy adservice --replicas=0`. Argo reverts it. This is drift correction, the same idea as `terraform plan` + `apply`, but continuous.
3. **Prune.** Delete `apps/status-api/hpa-pdb.yaml` from the kustomization and push. The HPA and PDB disappear from the cluster. Put them back.
4. **Rollback.** In the UI: status-api -> History and Rollback. Then notice auto-sync re-applies Git. The GitOps rollback is `git revert`.
5. **Diff before merge.** `argocd app diff status-api --local gitops/apps/status-api` (install the `argocd` CLI with winget) shows what a change would do.
6. **Break the YAML** on purpose (wrong indentation), push, and find the error in the Argo UI (`ComparisonError`).

## How Argo CD works (say this in the interview)

* Git holds the **desired state**. Argo CD's application controller continuously renders it (Helm/Kustomize/plain YAML),
  compares it with the **live state** from the API server, and reports `Synced/OutOfSync` and `Healthy/Degraded`.
* With automated sync it applies the difference; `selfHeal` reverts manual changes; `prune` deletes resources removed from Git.
* It is **pull-based**: the agent runs inside the cluster and pulls from Git. CI needs no cluster credentials and the API server needs no inbound access.
* Components: `argocd-server` (UI/API), `repo-server` (clones and renders manifests), `application-controller` (diff + sync), `applicationset-controller` (generate many apps from templates, e.g. one per cluster or per folder), Redis (cache).
* Multi-environment: one folder or overlay per env (`overlays/dev`, `overlays/prod`), promotion = PR that changes the prod overlay's image tag.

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
