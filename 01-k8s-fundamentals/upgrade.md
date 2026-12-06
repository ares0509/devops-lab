# Cluster upgrade drill

## Simulate it

Start an old cluster, deploy something with a PDB, then upgrade and watch:

```powershell
minikube start -p upg --nodes 2 --kubernetes-version=<one minor below current, e.g. v1.33.0>
kubectl config use-context upg
kubectl apply -f scheduling/04-topology-spread.yaml -f scheduling/05-pdb.yaml
kubectl get nodes        # note VERSION column

# In a second terminal, prove zero downtime:
kubectl get pods -w

minikube start -p upg --kubernetes-version=<current minor>
kubectl get nodes
```

minikube hides the steps. Real clusters (kubeadm, AKS, EKS) make you do them, so practise the node part by hand:

```powershell
kubectl cordon upg-m02                                         # no new pods here
kubectl drain upg-m02 --ignore-daemonsets --delete-emptydir-data   # evicts, respecting PDBs
# ... node would be upgraded or replaced here ...
kubectl uncordon upg-m02
```

## The checklist to say in the interview

**Before**
1. Read release notes and the **deprecated API removals** for the target version. Scan manifests and Helm charts:
   `kubectl get --raw /metrics | Select-String apiserver_requested_deprecated_apis` or tools like `pluto` / `kubent`.
2. Check **version skew**: control plane first; kubelets may lag the API server by up to 3 minors (since 1.28), never be newer. Upgrade **one minor at a time**.
3. Check compatibility of add-ons: CNI, CSI drivers, ingress controller, cert-manager, Argo CD, Prometheus operator.
4. Backups: etcd snapshot (self-managed) or Velero for workloads and PVs. GitOps repo is your config backup.
5. Every critical workload has **replicas >= 2, a PDB, readiness probes, anti-affinity/topology spread**. Otherwise drain causes downtime or gets stuck.
6. Do it in dev/staging first. Pick a low-traffic window, announce it.

**During**
1. Control plane first (managed services do this for you).
2. Nodes: **surge/blue-green node pools** preferred (add new nodes, cordon and drain old ones, delete them) over in-place.
3. Watch: pods pending, PDB-blocked drains, error rate and latency dashboards.

**After**
1. Upgrade node pools, add-ons, client tools (`kubectl` within one minor).
2. Verify: `kubectl get nodes`, all system pods healthy, smoke tests, alerts quiet.
3. Rollback plan: control plane downgrades are generally not supported, which is why the "before" part matters.
