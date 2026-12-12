# Kustomize overlays: one app, several environments (example)

**Reading example, not deployed.** No Argo CD Application points at this folder. The live status-api
(`gitops/apps/status-api`) is used as the **base**, so you can render real output without moving a running app.

## The idea

One copy of the manifests (the **base**) plus one small folder per environment (an **overlay**) that holds only
what differs there. .NET analogy: `appsettings.json` + `appsettings.Staging.json` / `appsettings.Production.json`.

```
gitops/apps/status-api/          BASE: what local runs today (Argo CD's status-api app points here)
gitops/examples/overlays/
├── staging/                     same cluster, own namespace, small
│   ├── kustomization.yaml       base + namespace + label + tag "latest" + 3 patch styles
│   └── hpa-small.yaml           strategic merge patch: HPA 1-2
└── prod/                        own cluster, 3 zones
    ├── kustomization.yaml       base + label + PINNED tag + JSON patches (remove replicas, add zone spread)
    ├── hpa-prod.yaml            strategic merge patch: HPA 3-10
    └── resources-prod.yaml      strategic merge patch: bigger requests/limits
```

In a real repo the layout is usually `apps/status-api/base/` + `apps/status-api/overlays/<env>/`, and even local is
an overlay. It's the same mechanism; only the folder names differ.

## See it

```powershell
cd D:\devops-lab\devops-lab
kubectl kustomize gitops/examples/overlays/prod          # the full YAML prod would get
kubectl kustomize gitops/examples/overlays/staging

# What exactly does prod change compared to the base? (git diff works on any two files, not just repos)
kubectl kustomize gitops/apps/status-api        | Out-File -Encoding utf8 $env:TEMP\base.yaml
kubectl kustomize gitops/examples/overlays/prod | Out-File -Encoding utf8 $env:TEMP\prod.yaml
git diff --no-index $env:TEMP\base.yaml $env:TEMP\prod.yaml
```

| | base (local) | staging | prod |
|---|---|---|---|
| namespace | status-api | status-api-staging | status-api (own cluster) |
| image tag | latest | latest (CI updates it) | `sha-3f9c2a1` (pinned, promoted by PR) |
| replicas | 3 in Git (fights the HPA: exercise 1) | removed, HPA 1-2 | removed, HPA 3-10 |
| requests | 50m / 64Mi | 10m / 32Mi | 200m / 128Mi, limit 512Mi |
| spread | per node, soft | per node, soft | per node soft + per **zone hard** |
| dashboard + alerts | yes | deleted (hard-coded namespace, see the comment) | yes |

## The three patch styles (all used here)

| Style | Looks like | Use it for |
|---|---|---|
| Strategic merge | a partial YAML object (`hpa-prod.yaml`) | changing values; lists of containers merge **by name** |
| JSON 6902 | `op: add/replace/remove` + `path:` | removing a field, appending to a list (`/-`) |
| `$patch: delete` | a partial object with `$patch: delete` | dropping an object the base has |

## How Argo CD would deploy it

One Application per environment, each pointing at its overlay and at its own cluster:

```yaml
# gitops/argocd-apps/status-api-prod.yaml (in a real setup)
spec:
  source:
    repoURL: https://github.com/ares0509/devops-lab.git
    targetRevision: main
    path: gitops/examples/overlays/prod          # the overlay, not the base
  destination:
    server: https://prod-aks.westeurope.azmk8s.io:443   # a cluster registered in Argo CD (argocd cluster add)
    namespace: status-api
```

With many envs or clusters you don't copy that file: an **ApplicationSet** generates one Application per entry:

```yaml
apiVersion: argoproj.io/v1alpha1
kind: ApplicationSet
metadata: { name: status-api, namespace: argocd }
spec:
  generators:
    - list:
        elements:
          - { env: staging, cluster: https://kubernetes.default.svc,         ns: status-api-staging }
          - { env: prod,    cluster: https://prod-aks.westeurope.azmk8s.io,  ns: status-api }
  template:
    metadata: { name: "status-api-{{env}}" }
    spec:
      project: default
      source: { repoURL: https://github.com/ares0509/devops-lab.git, targetRevision: main,
                path: "gitops/examples/overlays/{{env}}" }
      destination: { server: "{{cluster}}", namespace: "{{ns}}" }
      syncPolicy: { automated: { prune: true, selfHeal: true } }
```

## Promotion (how a build gets to prod)

1. Merge to main → CI builds `ghcr.io/.../status-api:sha-3f9c2a1` and commits the new tag to **staging's** overlay.
   Argo CD deploys it to staging.
2. Tests pass on staging → a PR changes `newTag` in **prod's** overlay to the same `sha-...`. That one-line diff is
   the release: reviewed, approved, auditable.
3. Merge → Argo CD deploys it to prod. Rollback = `git revert` of that PR.

Same image bytes in every env (built once, promoted by tag); only configuration differs. Tools like Kargo or
Argo CD Image Updater automate step 2 by opening the PR for you.

## Interview lines

- "Kustomize base plus overlays: one source of truth, each environment only declares its differences. No templating,
  so every file is valid Kubernetes YAML."
- "Promotion is a PR that bumps the image tag in the prod overlay. Build once, deploy the same artifact everywhere."
- "Never `latest` in prod: pin a tag or digest so you know exactly what runs and a restart can't change it."
- "Watch out: Kustomize rewrites fields, not strings. A namespace inside a PromQL query or a URL isn't changed."
