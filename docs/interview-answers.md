# Interview answers (non-cloud part)

Short answers you can say out loud, each pointing to where you did it in the lab. Practise saying them in English, the interview is in English.

---

## Kubernetes

**Node, pod, container, static pod?**
A **container** is a process isolated with namespaces and cgroups, started from an image by a runtime (containerd).
A **pod** is the smallest schedulable unit: one or more containers sharing a network namespace (one IP, localhost between them) and volumes, always placed together on one node.
A **node** is a machine (VM) running kubelet, a container runtime and kube-proxy (or an eBPF CNI replacement); it runs pods.
A **static pod** is defined by a file in the kubelet's manifest folder (`/etc/kubernetes/manifests`) and managed by that kubelet directly, not by the API server. The API shows a read-only "mirror pod". kubeadm runs the control plane itself this way. *Lab: Phase 1 section 1.*

**Workload types and when to use which?**
Deployment (stateless, rolling updates, most apps) -> manages ReplicaSets. StatefulSet (stable names, ordered rollout, one PVC per replica: databases, Kafka). DaemonSet (one per node: log/metrics agents, CNI). Job (run to completion: migrations, batch). CronJob (scheduled Jobs: backups, reports).
Deployment strategies: RollingUpdate (maxSurge/maxUnavailable) and Recreate; blue-green and canary via two Deployments + Service/Ingress switching or Argo Rollouts / a service mesh. *Lab: `workloads.yaml`.*

**Services: what types, and how does a Service find its pods?**
Pods get a new IP every time they're recreated; a **Service** gives them one stable name and virtual IP. It selects pods by **label**; the matching pod IPs are kept in **EndpointSlices** with a ready flag (readiness probe), and **kube-proxy** programs every node (iptables/IPVS, or the CNI with eBPF) so traffic to the Service IP goes to a ready pod. Every Service gets DNS `<name>.<namespace>.svc.cluster.local`.
Types: **ClusterIP** (internal, default), **NodePort** (a port on every node), **LoadBalancer** (a cloud LB in front of the NodePorts), **headless** (`clusterIP: None`, DNS returns pod IPs, for StatefulSets), **ExternalName** (DNS alias). For HTTP from outside: one Ingress/Gateway in front of many ClusterIP Services.
"No traffic to my pod": selector doesn't match the pod labels, or the pod isn't Ready, or a NetworkPolicy blocks it. Check `kubectl describe endpointslice`. *Lab: Phase 1 section 3, `services.yaml`.*

**Control plane vs worker nodes, main components?**
Control plane: **kube-apiserver** (the only entry point, authn/authz/admission, validates and persists), **etcd** (consistent key-value store of all cluster state), **kube-scheduler** (assigns pending pods to nodes: filter then score), **kube-controller-manager** (reconcile loops: ReplicaSet, Node, Job, EndpointSlice...), **cloud-controller-manager** (load balancers, routes, nodes in the cloud).
Worker: **kubelet** (makes the pods assigned to its node run, probes, reports status), **container runtime**, **kube-proxy** (Service virtual IPs via iptables/IPVS), the **CNI** plugin (pod networking).
Everything is declarative: you write desired state to the API server, controllers converge actual state to it. In AKS/EKS the control plane is managed.

**Limiting resources per namespace?**
**ResourceQuota** caps the namespace total (CPU/memory requests and limits, pods, PVCs, LoadBalancers). **LimitRange** sets per-container defaults and min/max so pods without resources still get admitted and no single pod takes everything. Requests drive scheduling, limits are enforced at runtime (CPU throttled, memory OOMKilled). *Lab: `quota.yaml`, Terraform module.*

**Controlling pod placement across nodes?**
nodeSelector; node affinity (required/preferred); taints and tolerations (repel, e.g. dedicated or GPU nodes; toleration alone does not attract); pod affinity/anti-affinity (relative to other pods, e.g. replicas on different nodes); **topologySpreadConstraints** (even spread across nodes/zones with maxSkew); PodDisruptionBudgets for voluntary disruptions; priority classes and preemption; resource requests themselves. *Lab: `scheduling/01..05`.*

**Secure communication between pods?**
By default every pod can reach every pod. **NetworkPolicies** (default deny, then allow by pod/namespace labels and ports, ingress and egress), which need a CNI that enforces them (Calico, Cilium). For encryption and identity: a **service mesh** with mTLS (Istio, Linkerd) or Cilium transparent encryption, plus L7 authorization. Around it: RBAC, Pod Security Admission, separate namespaces, no secrets in env vars where avoidable. *Lab: boutique network-policies, docs/security.md.*

**Debugging an unhealthy pod?**
`get pods` (status, restarts) -> `describe` (Events, last state, exit code, probe failures) -> `logs` and `logs --previous` -> `get events` -> `exec` or `kubectl debug` with an ephemeral container -> check the Service endpoints, NetworkPolicies, quotas, node conditions -> metrics/logs/traces in Grafana.
Map status to cause: Pending = scheduling; ImagePullBackOff = image/auth; CrashLoopBackOff = app exits (exit 137 = OOMKilled); Running but 0/1 = readiness; CreateContainerConfigError = missing ConfigMap/Secret. *Lab: debugging dojo (8 cases), k8s-incident skill.*

**Cluster upgrade: what matters?**
Deprecated/removed APIs, version skew (control plane first, one minor at a time, kubelet never newer than the API server), add-on compatibility (CNI, CSI, ingress, operators), backups (etcd/Velero, GitOps repo), workloads ready for drains (replicas, PDBs, probes, spread), dev/staging first, surge or blue-green node pools, monitoring during, rollback plan (control plane downgrade is usually not possible). *Lab: `upgrade.md`.*

**GitOps / Argo CD?**
Git is the source of truth for desired state. Argo CD runs in the cluster, renders manifests (Helm/Kustomize), diffs against live state, syncs automatically, self-heals manual drift and prunes removed resources. Pull-based, so CI needs no cluster credentials. App-of-apps or ApplicationSets to manage many apps/clusters. Rollback = git revert. *Lab: Phase 3.*

**How do you achieve observability?**
Instrument (metrics endpoints, structured logs, OpenTelemetry traces), collect (Prometheus + exporters, Alloy/OTel Collector), store (Prometheus/Mimir, Loki, Tempo or Datadog), visualise (Grafana), alert on SLO symptoms via Alertmanager with runbooks. RED for services, USE for resources. Correlate metrics -> logs -> traces. *Lab: Phase 4.*

---

## CI/CD

**Pipeline needs to access resources on a cloud server (GitHub/GitLab)?**
Preferred: **OIDC workload identity federation** (the job gets a short-lived token from GitHub/GitLab, the cloud trusts it for that repo/branch/environment and issues a short-lived credential; no stored secret). For private network resources: a **self-hosted runner inside the network** (VM, or ARC/GitLab runner on Kubernetes) or **pull-based deployment** (Argo CD). Fallback: secrets in the CI secret store, scoped per environment, least privilege, rotated. Plus environment protection rules and approvals for prod. *Lab: docs/cicd.md; the deploy job only commits to Git.*

---

## Terraform

**What do you declare in a resource, what is mandatory?**
`resource "<TYPE>" "<LOCAL_NAME>" { ... }`. Type and local name are mandatory; inside, the provider schema defines required and optional arguments and nested blocks. Meta-arguments available everywhere: `count`, `for_each`, `depends_on`, `provider`, `lifecycle` (`prevent_destroy`, `ignore_changes`, `create_before_destroy`, `replace_triggered_by`). Attributes are referenced as `TYPE.NAME.attr`, which also creates implicit dependencies. *Lab: team-namespace module.*

**How do you organize Terraform code?**
Reusable **modules** (variables.tf, main.tf, outputs.tf, versions.tf) and thin **root modules per environment** (`envs/dev`, `envs/prod`) with their own backend and tfvars; split by blast radius / lifecycle (network, platform, apps) so a change in one does not plan everything. Pin provider and module versions. Optionally Terragrunt or workspaces. CI runs fmt, validate, tflint, plan on PR, apply after approval. *Lab: `terraform/`.*

**Several almost identical resources?**
`for_each` over a map (stable keys as identity) rather than `count` (index shifts on removal), wrapped in a module; `dynamic` blocks for repeated nested blocks; locals for shared values; `moved` blocks to refactor without recreation. *Lab: `module.team` with `for_each = var.teams`.*

**Parameterization, where do variables come from?**
Variable defaults < `terraform.tfvars` / `terraform.tfvars.json` < `*.auto.tfvars` < `-var-file` < `-var` (later wins); `TF_VAR_name` env vars sit above defaults but below tfvars files. Plus `locals`, data sources (read existing infra, Key Vault secrets), remote state outputs. Use types and `validation`, mark secrets `sensitive`. *Lab: exercise 3.*

**Where is state stored, what is drift, how do you fix it?**
State maps config to real resource IDs and caches attributes. Store it **remotely with locking and encryption** (Azure Storage blob with lease, S3 with lockfile, Terraform Cloud), never in Git. **Drift** = real infrastructure changed outside Terraform. Detect with `terraform plan` (scheduled in CI, `-detailed-exitcode`). Resolve by either reverting reality (`apply`) or accepting it (`apply -refresh-only` and update the code), or `import` resources created by hand. Prevent with restricted portal permissions and policy. *Lab: exercises 4-6, state in a k8s Secret with a Lease lock.*

---

## AI

**What are K and T?**
Sampling parameters. **Temperature** scales the probability distribution of the next token: low = deterministic, high = diverse. **Top-k** samples only among the k most likely tokens. Related: **top-p** (nucleus, smallest set reaching cumulative probability p), seed, max tokens, context window. Low temperature for automation and code, higher for ideation. *Lab: `aiops/ollama/sampling_lab.py`, where you measured it.*

**What makes a good prompt?**
Clear role and task, the relevant context (and only that), explicit constraints, the output format (sections, JSON schema), examples of good output, what to do when unsure ("say you don't know"), separating data from instructions (delimiters/tags, which also helps against prompt injection), and asking for reasoning or verification steps for complex tasks. Iterate and evaluate on real cases. *Lab: the alert-explainer system prompt.*

**Have you run an LLM locally?**
Yes: Ollama with llama3.2 on Windows, used by k8sgpt for cluster diagnosis and by an Alertmanager webhook service that writes triage notes. Talk about: model size vs RAM/VRAM, quantization, CPU vs GPU speed, context window, why local (data never leaves the network) and the quality trade-off vs frontier models.

**Instructions, skills, hooks?**
In agentic tools like Claude Code: **instructions** (CLAUDE.md, loaded every session: conventions and rules), **skills** (packaged procedures with a description, loaded on demand when relevant), **hooks** (deterministic scripts on events such as before a tool call, which can block it), plus **MCP servers** that give the agent tools. Guidance vs enforcement: put hard safety rules in hooks and RBAC, not just in prompts. *Lab: `.claude/` folder; the hook blocks `kubectl delete ns`.*

---

The Azure section of the interview is not covered here (no free local equivalent). Ask Claude for a cheat sheet with diagrams when you get to it.
