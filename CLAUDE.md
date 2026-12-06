# devops-lab: instructions for Claude

Local DevOps lab on minikube (Windows host, PowerShell). The user is a senior .NET/fullstack engineer moving into DevOps:
explain the "why" briefly when you do something non-obvious, and relate it to what they would say in an interview.

## Layout
- `terraform/` : cluster baseline (team namespaces + quotas + PSA, Argo CD, root app). State in a k8s Secret (`backend "kubernetes"`).
- `gitops/argocd-apps/` : Argo CD Applications (app-of-apps). `gitops/apps/` : our manifests. `gitops/values/` : Helm values.
- `apps/status-api/` : Python service with RED metrics and failure-injection endpoints. CI in `.github/workflows/`.
- `01-k8s-fundamentals/` : exercises, incl. a debugging dojo. `docs/` : phase guides and interview answers.

## Rules
- **Change Git, not the cluster.** Everything under `gitops/` is reconciled by Argo CD with selfHeal; manual `kubectl apply/edit` gets reverted. Exceptions: Phase 1 exercises and chaos drills.
- Terraform: always `plan` and show the summary before suggesting `apply`. Never `-auto-approve`, never edit state.
- Default to read-only commands when investigating. The PreToolUse hook blocks destructive commands; do not try to work around it.
- Never print secret values. Do not commit credentials; use Sealed Secrets.
- Pin versions when adding things (images, charts, actions). Third-party GitHub Actions get pinned to a commit SHA.
- Keep manifests passing Pod Security `restricted` where possible (non-root, read-only FS, drop ALL, seccomp RuntimeDefault).
- Shell is PowerShell: use `Select-String` instead of grep, backtick for line continuation.

## Useful endpoints (port-forwards)
Argo CD `svc/argocd-server 8080:80` (ns argocd) | Grafana `svc/kube-prometheus-stack-grafana 3000:80` (ns monitoring)
Prometheus `svc/kube-prometheus-stack-prometheus 9090` | Alertmanager `svc/kube-prometheus-stack-alertmanager 9093`
Shop `svc/frontend-external 8081:80` (ns boutique) | status-api `svc/status-api 18080:80` | alert-explainer `svc/alert-explainer 8090:8080` (ns aiops)
