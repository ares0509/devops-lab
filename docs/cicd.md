# Phase 5: CI/CD

Pipeline: [`.github/workflows/status-api.yaml`](../.github/workflows/status-api.yaml)

```
PR:    test (ruff, pytest)
main:  test -> build image -> Trivy scan (gate) -> push ghcr.io/<you>/status-api:sha-xxxxxxx
            -> commit new tag into gitops/apps/status-api/kustomization.yaml -> Argo CD syncs
```

## First run

1. Push the repo to GitHub (Phase 0). Make any change under `apps/status-api/` and push: the workflow runs.
2. The image is private by default. GitHub -> your profile -> Packages -> status-api -> Package settings -> **Change visibility -> Public**
   (or keep private and give the cluster a pull secret: `kubectl -n status-api create secret docker-registry ghcr --docker-server=ghcr.io --docker-username=<you> --docker-password=<PAT with read:packages>` and add `imagePullSecrets` to the Deployment, ideally as a SealedSecret).
3. Settings -> Actions -> General -> Workflow permissions: allow read and write (needed for the tag-bump commit).
4. Watch Argo CD roll it out. `git pull` locally to get the bot's commit.

## Exercises

1. Break a test, open a PR: CI blocks it. Add branch protection on `main` requiring the `test` check.
2. Add a vulnerable dependency (an old version of a popular package with a known CVE) and watch Trivy fail the build.
3. Make the deploy a **promotion**: add `gitops/apps/status-api/overlays/{dev,prod}`, CI bumps dev automatically, prod changes only through a PR (with required reviewers = manual approval gate).
4. Optional: **self-hosted runner inside the cluster** with Actions Runner Controller (ARC). Install the controller and a runner scale set with Helm, then add a job with `runs-on: <your-scale-set-name>` that runs `kubectl get pods -A` using an in-cluster ServiceAccount. That job reaches the cluster without the API server being exposed to the internet.

## "The pipeline needs to reach a resource in the cloud. How?"

From best to worst:

1. **Workload identity federation (OIDC), no stored secret.** The CI job requests a short-lived OIDC token from GitHub/GitLab (`permissions: id-token: write`). The cloud trusts that issuer for a specific repo/branch/environment (a federated credential on an Entra app registration or user-assigned managed identity in Azure; an IAM role trust policy in AWS) and exchanges it for a short-lived access token. Nothing to rotate or leak. Scope the trust tightly (`repo:org/repo:environment:prod`).
2. **Network reachability for private resources** (private endpoints, databases without public IPs): run a **self-hosted runner inside the network** (VM scale set, ARC on AKS/EKS, GitLab runner in the VNet), or use **pull-based deploys** (GitOps agent in the cluster, like this lab), so nothing needs inbound access.
3. **Stored secrets as a fallback**: service principal secret or access keys in the CI secret store / protected environment, least privilege, rotation, never echoed in logs. For app secrets at deploy time, read them from Key Vault / Secrets Manager using identity (1).
4. Bastion/VPN from hosted runners or IP allow-listing hosted runner ranges: fragile, last resort.

Plus: separate identities per environment, environment protection rules (approvals) for prod, least-privilege RBAC on the target.
