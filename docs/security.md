# Phase 6: Security

## 1. NetworkPolicies (already on)

`gitops/apps/boutique/network-policies.yaml` is default-deny ingress plus an allow-list matching the call graph.
Prove it is enforced:

```powershell
kubectl -n boutique run probe --rm -it --image=busybox:1.36 --restart=Never -- wget -qO- -T 3 http://paymentservice:50051
# times out: "probe" is not checkoutservice
kubectl -n boutique run probe --rm -it --image=busybox:1.36 --restart=Never --labels=app=checkoutservice -- wget -qO- -T 3 http://paymentservice:50051
# connects (then fails on HTTP vs gRPC, which is fine: the TCP connection was allowed)
```

Note the second command: labels are identity in NetworkPolicy, so whoever can create pods with that label inherits its access.
That is why RBAC on pod creation and admission policies matter. Exercise: add egress default-deny and fix what breaks (DNS first).
Beyond L3/L4: a service mesh (Istio, Linkerd) adds **mTLS** between pods and L7 authorization (this service may call `POST /charge` only).

## 2. Pod Security Admission

Terraform labelled `status-api` with `enforce: restricted` and `boutique` with `baseline` (+ `warn: restricted`).

```powershell
kubectl -n status-api run root-test --image=nginx:1.27-alpine      # rejected: runs as root, no seccomp, etc.
kubectl -n boutique get events | Select-String -Pattern "would violate"   # warnings
```

Read `gitops/apps/status-api/deployment.yaml` securityContext: non-root, read-only root FS, drop ALL capabilities, no privilege escalation, RuntimeDefault seccomp.

## 3. Secrets: Sealed Secrets

Kubernetes Secrets are base64, not encrypted. You cannot commit them to Git. Sealed Secrets encrypts with the controller's public key; only the controller in the cluster can decrypt.

```powershell
# Download kubeseal for Windows from github.com/bitnami/sealed-secrets/releases (project moved from bitnami-labs).
# Take the release matching the controller's appVersion (helm search repo sealed-secrets) so client and controller agree.
kubectl create secret generic db-creds -n status-api --from-literal=password=s3cr3t --dry-run=client -o yaml |
  kubeseal --format yaml > gitops/apps/status-api/db-creds-sealed.yaml
```

Add it to the kustomization, push, then `kubectl -n status-api get secret db-creds`.
Cloud answer: **External Secrets Operator** or the **Secrets Store CSI driver** syncing from Key Vault / Secrets Manager, authenticated by workload identity; plus etcd encryption at rest and RBAC that keeps `get secrets` away from humans.

## 4. Supply chain

* Image scanning in CI (Trivy gate), minimal base images, non-root `USER`, pinned versions.
* **Pin third-party CI actions to commit SHAs.** In March 2026 attackers force-pushed most version tags of `aquasecurity/trivy-action` to malware that stole CI credentials; repos pinned to SHAs were unaffected.
* `permissions:` least privilege on `GITHUB_TOKEN` (see the workflow), OIDC instead of long-lived cloud keys.
* Next steps you can mention: image signing (cosign) + admission verification (Kyverno), SBOMs, Dependabot/Renovate.

## 5. RBAC

Done in Phase 1 (`kubectl auth can-i`). Also look at what Argo CD and alert-explainer are allowed to do:
`kubectl auth can-i --list --as=system:serviceaccount:aiops:alert-explainer`.
