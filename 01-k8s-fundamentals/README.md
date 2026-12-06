# Phase 1: Kubernetes fundamentals

What you get out of this phase: you can explain how a cluster is built, choose the right workload type,
limit what a team can use, control where pods run, restrict who can do what, and debug a broken pod
from its symptoms. These are the core Kubernetes interview questions; the short answers are in
[`docs/interview-answers.md`](../docs/interview-answers.md).

Every YAML file in this folder has comments on every line. Read the file before you apply it.

---

## 0. kubectl in 5 minutes

Almost everything in this phase is `kubectl`, the command-line client for the Kubernetes API.
It always follows the same pattern:

```
kubectl <verb> <type> [<name>] [-n <namespace>] [-o <output format>]
```

| Verb | What it does | .NET comparison |
|---|---|---|
| `get` | List objects in a short table | `SELECT` a few columns |
| `describe` | Everything about one object, **plus its recent Events** (the most useful debugging output) | the full row plus its audit log |
| `apply -f file.yaml` | Create or update the objects in a file to match it. Safe to repeat | an upsert |
| `delete` | Remove objects (`delete -f file.yaml` removes everything the file created) | `DELETE` |
| `logs` | stdout/stderr of a container | the console output |
| `exec -it <pod> -- sh` | Open a shell inside a running container | remote desktop into the process' box |

Flags you will see everywhere:

| Flag | Meaning |
|---|---|
| `-n <namespace>` | Which namespace. Without it you get `default` |
| `-A` | All namespaces |
| `-o wide` | More columns: for pods, the **NODE** it runs on and its IP |
| `-o yaml` | The full stored object, including fields Kubernetes filled in and its `status` |
| `-l app=web` | Only objects with this label (a "label selector") |
| `-w` | Watch: keep printing changes until you press Ctrl+C |

Type names have short forms: `po` pods, `deploy` deployments, `rs` replicasets, `sts` statefulsets,
`ds` daemonsets, `svc` services, `ns` namespaces, `pvc` persistentvolumeclaims.

**Which cluster am I talking to?** kubectl can know several clusters. Your config file (`~/.kube/config`)
holds a list of **contexts** (a context = a cluster + your user there + a default namespace). Every command goes to
the *current* context. Running a command against the wrong cluster is a classic production accident,
so get used to checking:

```powershell
kubectl config get-contexts        # all contexts; the current one has a * in front
kubectl config current-context     # just the current one
```

---

## Setup: a throwaway 3-node cluster

Scheduling only gets interesting with several nodes, so this phase uses a **separate** small cluster
called `sched`, not your main `minikube` cluster. You delete it at the end.

```powershell
minikube stop                                                    # optional: pause the main cluster to free RAM
minikube start -p sched --nodes 3 --cpus 2 --memory 2g --cni=calico
minikube -p sched addons enable metrics-server                   # for `kubectl top` in the debugging section
kubectl config use-context sched
```

What each part does:

- **`minikube stop`**: stops the main cluster without deleting it (`minikube start` brings it back as it was).
  Both together need about 14 GB for Docker (8 GB main + 3 x 2 GB here); skip this if you have the RAM.
- **`-p sched`**: "profile". A minikube profile is a separate cluster with its own name. Your main cluster
  is the profile `minikube`. Every minikube command for this cluster needs `-p sched`.
- **`--nodes 3`**: three nodes (each is a Docker container pretending to be a machine). They are named
  `sched` (the control plane), `sched-m02` and `sched-m03`. The exercises use these names.
- **`--cpus 2 --memory 2g`**: per node.
- **`--cni=calico`**: the network plugin, as in the main cluster (see the STEP 1 comment in `scripts/bootstrap.ps1`).
- **`addons enable metrics-server`**: installs the component that collects current CPU/memory per pod.
- **`kubectl config use-context sched`**: makes `sched` the current context. `minikube start` already
  does this for you; running it yourself is a good habit.

**When you're done with the whole phase:**

```powershell
minikube delete -p sched                  # deletes the cluster and everything in it
kubectl config use-context minikube       # point kubectl back at the main cluster
minikube start                            # if you stopped the main cluster earlier
```

---

## 1. Anatomy: node, pod, container, control plane

**Goal:** see the parts of a cluster with your own eyes, including the control plane, which managed
services (AKS, EKS) hide from you.

```powershell
kubectl get nodes -o wide
```

Lists the machines. Columns to notice: `ROLES` (`control-plane` = runs the cluster's brain),
`VERSION` (the kubelet version on that node), `INTERNAL-IP`, `CONTAINER-RUNTIME`.

```powershell
kubectl get pods -n kube-system -o wide
```

`kube-system` is the namespace where Kubernetes runs its own components. You'll see:

| Pod | What it is |
|---|---|
| `etcd-sched` | The database holding the entire cluster state |
| `kube-apiserver-sched` | The API every client talks to (kubectl, the kubelets, controllers). The only thing that talks to etcd |
| `kube-scheduler-sched` | Picks a node for each new pod |
| `kube-controller-manager-sched` | The control loops that make reality match the YAML (e.g. "3 replicas wanted, 2 exist: create one") |
| `kube-proxy-...` (one per node) | Programs each node so Service IPs reach the right pods |
| `calico-node-...` (one per node) | The CNI: pod networking and NetworkPolicy |
| `coredns-...` | DNS inside the cluster: turns `db.workloads.svc` into an IP |

The first four end in `-sched` because they are **static pods** on the node `sched` (see below).
The NODE column shows they all run on the control-plane node.

```powershell
minikube -p sched ssh
```

Opens a shell **on the node itself** (the "machine"). The prompt changes; you are now in Linux (bash),
not PowerShell.

```bash
sudo ls /etc/kubernetes/manifests
```

Four files: `etcd.yaml`, `kube-apiserver.yaml`, `kube-controller-manager.yaml`, `kube-scheduler.yaml`.
The control plane is defined by plain files on disk. `sudo` = run as root (the folder is root-only).

```bash
sudo crictl ps
```

`crictl` talks directly to the container runtime, the program that actually runs containers. Below
Kubernetes, pods are just containers: you'll see the same components as containers here.

```bash
sudo cat /var/lib/kubelet/config.yaml | grep staticPodPath
```

Prints `staticPodPath: /etc/kubernetes/manifests`. The **kubelet** (the agent on every node that runs
pods) watches that folder and runs whatever pod files it finds there. These are **static pods**:
they need no API server, which is how the API server itself can be started (it can't create itself through
its own API).

**Static pod exercise.** Create your own static pod by dropping a file in that folder:

```bash
sudo cp /dev/stdin /etc/kubernetes/manifests/static-web.yaml <<'EOF'
apiVersion: v1
kind: Pod
metadata: { name: static-web, namespace: default }
spec:
  containers: [{ name: web, image: nginx:1.27-alpine }]
EOF
exit
```

- `<<'EOF' ... EOF` (a "heredoc") feeds the lines in between to the command as its input.
- `sudo cp /dev/stdin <file>` copies that input into the file **as root**. (The more obvious
  `sudo cat > file` fails: the `>` redirection runs as your normal user, who can't write there.)
- `exit` leaves the node and takes you back to PowerShell.

```powershell
kubectl get pods
```

You see `static-web-sched`: your pod name plus the node name. This is a **mirror pod**, a read-only
copy the kubelet publishes to the API so you can see it. The kubelet owns it, not the API server.
There is still only **one** running pod (one nginx container on the node). The mirror pod is just a record
in the API describing it, like a process listed in Task Manager: the listing isn't a second process.
You can tell a mirror pod by its annotations and owner, e.g. on the API server's own pod:
`kubectl get pod -n kube-system kube-apiserver-sched -o yaml` shows `kubernetes.io/config.source: file`,
a `kubernetes.io/config.mirror` annotation, and `ownerReferences` pointing to `Node/sched`.

```powershell
kubectl delete pod static-web-sched
kubectl get pods
```

It comes straight back. Deleting removed only the mirror copy; the file is still on the node, so
the kubelet publishes it again.

```powershell
minikube -p sched ssh "sudo rm /etc/kubernetes/manifests/static-web.yaml"
```

Runs one command on the node without an interactive shell. Removing the file is the only real way to
delete a static pod. Check with `kubectl get pods`: gone after a few seconds.

**Static pods are per node, not "control plane only".** Every node's kubelet has a static pod folder.
On the workers it's simply empty; check with
`minikube -p sched ssh -n sched-m02 "sudo grep staticPodPath /var/lib/kubelet/config.yaml"`. A static pod
runs on whichever node you put its file on. The control plane runs on the control-plane node only
because that's where kubeadm (the tool minikube uses to build the cluster) put those four files.

To try it on a worker, open a shell on that node instead. `minikube -p sched node list` shows the node
names, and `-n` picks one:

```powershell
minikube -p sched ssh -n sched-m02
```

Repeat the exercise there: the mirror pod is then called `static-web-sched-m02`. To clean up, run
`minikube -p sched ssh -n sched-m02 "sudo rm /etc/kubernetes/manifests/static-web.yaml"`.
How you'd reach a node outside minikube: real clusters have no `minikube ssh`. Use plain SSH (often via
a bastion host), the cloud's remote-command tool (Azure `az vmss run-command`, AWS SSM Session
Manager), or `kubectl debug node/<name> -it --image=busybox:1.37`. The last one starts a helper pod on
that node with the node's disk mounted at `/host`, so the folder would be `/host/etc/kubernetes/manifests`.

What you give up compared with a normal pod (all because the API server doesn't own it):

- **No scheduler.** It never moves. If the node dies, the pod is gone; nothing recreates it elsewhere.
- **No Deployment features.** No replicas, no rolling update, no rollback. You change it by editing the
  file on each node, which means SSH or config-management tools, not kubectl or Git.
- **It can't use other API objects.** No ConfigMaps, Secrets or ServiceAccounts; the kubelet can't look
  them up without the API.
- **It bypasses the API's control.** The kubelet runs it even if the API would have rejected the pod.
  Write access to a node's manifest folder is therefore as powerful as cluster-admin on that node:
  protect it.

**When to use them:** only for things that must run **before the API server exists, or keep running when
it's down**:

- **The control plane itself**: etcd, kube-apiserver, controller-manager, scheduler. kubeadm, minikube,
  RKE2 and OpenShift all work this way.
- **The load balancer in front of several API servers** in a self-managed high-availability cluster,
  e.g. kube-vip or haproxy+keepalived. Clients reach the API through it, so it can't depend on the API.
- **Standalone kubelet** on edge or IoT devices: a kubelet with no cluster at all, used as a process
  supervisor that runs pods from local files.

**For everything else ("one copy on every node", e.g. log or monitoring agents) use a DaemonSet**. It's
managed through the API, so you get rolling updates, RBAC, GitOps and visibility. Alloy, kube-proxy and
Calico in this lab are all DaemonSets or Deployments, not static pods.

**Managed clusters (AKS/EKS/GKE):** the provider runs the control plane on its own machines, outside
your nodes. You won't find kube-apiserver pods in `kube-system`, and you would almost never create a
static pod there.

**Interview:** "What's a static pod?", "What are the control-plane components?", "Static pod vs DaemonSet?"
("Static pods are for things that must start without the API server, mainly the control plane and its
load balancer. For anything else that runs on every node I use a DaemonSet, because it's managed
through the API.")

---

## 2. Workload types

**Goal:** see how each workload type behaves differently. Read [`workloads.yaml`](workloads.yaml) first:
it explains every field.

| Type | For | Pod names | What makes it special |
|---|---|---|---|
| Deployment | Stateless apps (APIs, frontends) | random: `web-7d9f...-x2k4p` | interchangeable replicas, rolling updates |
| StatefulSet | Databases, queues | stable: `db-0`, `db-1` | fixed identity, a disk per pod, ordered start |
| DaemonSet | Per-node agents (logs, metrics) | random, one per node | runs on every node automatically |
| Job | Run once to completion | random | finished = success, not restarted |
| CronJob | Run a Job on a schedule | `report-<time>-...` | creates Jobs, which create pods |

```powershell
kubectl apply -f workloads.yaml
```

Creates the namespace `workloads` and one object of each type. `apply` prints one line per object
(`created`, or `unchanged`/`configured` if you run it again).

```powershell
kubectl get deploy,sts,ds,job,cronjob -n workloads
```

Several types at once, separated by commas. Compare READY/DESIRED columns: the DaemonSet's desired count
is 3 because there are 3 nodes; you never set it.

```powershell
kubectl get pods -n workloads -o wide
```

What to observe:
- `web-...` pods: random suffixes. They are interchangeable, so their names don't matter.
- `db-0`, `db-1`: fixed names. `db-1` was only created after `db-0` was Ready (ordered start).
- `node-agent-...`: exactly one on each node (NODE column).
- `migrate-...`: status `Completed`. The Job ran once and stopped.
- `report-...`: a new one appears every minute (the CronJob).

More to look at:

```powershell
kubectl get pvc -n workloads                       # data-db-0 and data-db-1: one disk per StatefulSet pod
kubectl logs -n workloads -l app=node-agent        # each agent prints the node it runs on
kubectl get jobs -n workloads -w                   # watch the CronJob create a Job every minute; Ctrl+C to stop
```

**Rolling update and rollback.** Change the image and watch Kubernetes replace pods without downtime:

```powershell
kubectl -n workloads set image deploy/web web=nginx:1.27
kubectl -n workloads rollout status deploy/web
kubectl -n workloads get rs
kubectl -n workloads rollout history deploy/web
kubectl -n workloads rollout undo deploy/web
```

- **`set image deploy/web web=nginx:1.27`**: in Deployment `web`, set container `web`'s image to
  `nginx:1.27` (it was `nginx:1.27-alpine`). Any change to the pod template starts a rollout.
- **`rollout status`**: waits and reports progress until the rollout finishes. With `maxSurge: 1,
  maxUnavailable: 0` it adds one new pod, waits until it is Ready, removes one old pod, and repeats.
  CI/CD pipelines run this command to fail the deployment if the rollout gets stuck.
- **`get rs`**: two ReplicaSets now, one per version. The old one is scaled to 0 but kept, which is
  what makes rollback instant.
- **`rollout history`**: the list of revisions. CHANGE-CAUSE is empty unless you annotate it; in a
  GitOps setup your Git history is the real record.
- **`rollout undo`**: go back to the previous revision (it scales the old ReplicaSet up again).

`set image` is an **imperative** change: a command, not a file. Fine for learning. In the GitOps phases
you change the image in Git instead, and Argo CD would undo a manual `set image`.

**Clean up:** `kubectl delete namespace workloads` (deletes everything inside, including the disks).

**Interview:** "Which workload types do you know, and when do you use each?", "How does a rolling update work?"

---

## 3. Limit what a namespace can consume

**Goal:** stop one team from using up the whole cluster. Read [`quota.yaml`](quota.yaml) and
[`quota-test.yaml`](quota-test.yaml) first.

- A **ResourceQuota** caps the **namespace total** (all pods together).
- A **LimitRange** sets rules and **defaults per container**.
- Both are checked at **admission**: when a pod is created, before it is stored. A pod that breaks a rule
  is rejected with an error immediately. It doesn't go Pending; it never exists.

```powershell
kubectl apply -f quota.yaml
kubectl describe quota -n team-a
kubectl describe limitrange -n team-a
```

`describe quota` shows `Used` vs `Hard` for every limit (all 0 now). `describe limitrange` shows the
default, default request and max values per container.

```powershell
kubectl apply -f quota-test.yaml
```

Two pods; one is accepted, one is rejected:

- **`modest`** (no resources at all) is **accepted**. The LimitRange wrote defaults into it. See them:

  ```powershell
  kubectl -n team-a get pod modest -o jsonpath='{.spec.containers[0].resources}'
  ```

  `-o jsonpath=` prints just one field of the stored object, here the resources of the first container
  (`[0]`). You'll see the defaults it got: requests 50m CPU / 64Mi, limits 200m CPU / 128Mi.

- **`greedy`** is **rejected** with:
  `must be less than or equal to memory limit of 128Mi`.
  It asks for 3Gi but sets **no limit**, so the LimitRange gave it the **default limit of 128Mi**. A request
  can never be larger than the limit, so the pod is invalid. It is rejected before the 512Mi max or the
  quota is even checked.
  **Lesson:** when a LimitRange has defaults, a pod that sets requests but no limits can break in confusing
  ways. Set both.

Try the other rules:
1. Add `limits: { memory: 3Gi }` to greedy and apply again: now the **LimitRange max** rejects it
   ("maximum memory usage per Container is 512Mi").
2. Hit the **quota**: `kubectl -n team-a create deployment many --image=nginx:1.27-alpine --replicas=11`.
   `kubectl -n team-a get deploy many` shows fewer than 11 ready, but no pod is Pending: the rejected pods
   were never created. The reason is only in the ReplicaSet's events:
   `kubectl -n team-a describe rs` (look for "exceeded quota"). In real life this is how "my deployment
   is stuck at 9/11 and there's no error anywhere" happens.

**Clean up:** `kubectl delete namespace team-a` (but do section 5 first, it uses team-a).

**Interview:** "How do you limit resources per namespace?"

---

## 4. Pod placement

**Goal:** control which node each pod runs on. The **scheduler** places every new pod in two steps:
**filter** (remove nodes where it can't run: not enough free CPU/memory, a taint it doesn't tolerate,
a hard rule that doesn't match) then **score** (rank the remaining nodes: preferences, spreading, balance).
A pod no node passes the filter for stays **Pending**, and `kubectl describe pod` says why.

Work through the files in order. **Each file starts with numbered steps**, including the extra commands
(taint, label, cordon, drain) and how to clean up.

| File | Rule | Direction | Use case |
|---|---|---|---|
| [`01-taint-toleration.yaml`](scheduling/01-taint-toleration.yaml) | Taint on a node, toleration on a pod | node repels pods | dedicated nodes (GPU, system) |
| [`02-node-affinity.yaml`](scheduling/02-node-affinity.yaml) | nodeSelector / nodeAffinity | pod is pulled to nodes with labels | SSD, VM size, zone |
| [`03-pod-anti-affinity.yaml`](scheduling/03-pod-anti-affinity.yaml) | podAntiAffinity / podAffinity | pods relative to other pods | replicas on different nodes |
| [`04-topology-spread.yaml`](scheduling/04-topology-spread.yaml) | topologySpreadConstraints | even spread over nodes or zones | high availability across zones |
| [`05-pdb.yaml`](scheduling/05-pdb.yaml) | PodDisruptionBudget | limits voluntary evictions | safe node drains and upgrades |

```powershell
kubectl apply -f scheduling/01-taint-toleration.yaml      # do the taint from the file's steps first
kubectl apply -f scheduling/02-node-affinity.yaml
kubectl apply -f scheduling/03-pod-anti-affinity.yaml
kubectl apply -f scheduling/04-topology-spread.yaml
kubectl apply -f scheduling/05-pdb.yaml
```

The command you will use most here: `kubectl get pods -o wide`, to see the NODE column.
For a Pending pod: `kubectl describe pod <name>` and read the **Events** at the bottom.

**Interview:** "How do you control where pods run?", "What's a PodDisruptionBudget for?"

---

## 5. RBAC: who may do what

**Goal:** give an identity read-only access to one namespace, then prove what it can and can't do.
Read [`rbac/readonly.yaml`](rbac/readonly.yaml) first (it needs the `team-a` namespace from section 3).

```powershell
kubectl apply -f rbac/readonly.yaml
```

Creates a ServiceAccount `viewer` (an identity), a Role `pod-reader` (read pods, logs, services,
configmaps, events, deployments) and a RoleBinding that gives the Role to `viewer`.

```powershell
kubectl auth can-i list pods -n team-a --as=system:serviceaccount:team-a:viewer      # yes
kubectl auth can-i delete pods -n team-a --as=system:serviceaccount:team-a:viewer    # no
kubectl auth can-i list secrets -n team-a --as=system:serviceaccount:team-a:viewer   # no
```

- **`kubectl auth can-i <verb> <resource>`** asks the API server "would this be allowed?" and answers
  yes or no, without doing anything.
- **`--as=...`** means "ask as if I were this identity" (impersonation). You may do this because you are
  the cluster admin. A ServiceAccount's full name is `system:serviceaccount:<namespace>:<name>`.
- **list pods: yes**, because the Role allows `list` on pods.
- **delete pods: no**, because only read verbs (get, list, watch) were granted.
- **list secrets: no**, because the Role deliberately leaves Secrets out. RBAC only allows: whatever
  isn't granted is forbidden.

See everything the identity may do at once:

```powershell
kubectl auth can-i --list -n team-a --as=system:serviceaccount:team-a:viewer
```

**Interview:** "How does RBAC work?", "How do you give developers read-only access?"

---

## 6. Debugging dojo

**Goal:** practise finding the root cause of a broken pod from its symptoms. This is the most valuable
section for interviews and for real on-call.

```powershell
kubectl apply -f debugging/broken.yaml
kubectl get pods -n dojo
```

Eight workloads, eight different failures. **Don't read the YAML first.** For each one, use only the
loop below and write down the root cause before you check the answers.

**The loop:**

1. **`kubectl get pods -n dojo -o wide`**: the overview. STATUS (see the table below), READY (`0/1` = the
   container runs but isn't ready for traffic), RESTARTS (climbing = it keeps crashing or being killed),
   NODE (empty = never scheduled).
2. **`kubectl describe pod <name> -n dojo`**: the most useful command. Read three places:
   - **Events** at the bottom: what Kubernetes tried and what went wrong (scheduling, image pull, probes).
   - **Last State**: if the container died: `Reason` (e.g. `OOMKilled`, `Error`) and `Exit Code`.
   - **Liveness / Readiness** lines: what is checked, on which port and path.
3. **`kubectl logs <name> -n dojo`** shows the app's own output. Add **`--previous`** for the output of
   the *last crashed* attempt: after a crash, plain `logs` shows the new attempt, which may not have
   printed anything yet.
4. **`kubectl get events -n dojo --sort-by=.lastTimestamp`**: all Events in the namespace, oldest first.
   Events are kept for about an hour only.
5. **Look inside:** `kubectl exec -it <name> -n dojo -- sh` opens a shell in the container (`-it` =
   interactive terminal, everything after `--` is the command to run). Many production images have no
   shell at all ("distroless"); then attach a temporary debug container that can see the target's
   processes:
   `kubectl debug -it <name> -n dojo --image=busybox:1.36 --target=<container>`
6. **Resources and Services:**
   - `kubectl top pod -n dojo`: current CPU/memory per pod (from metrics-server).
   - `kubectl get endpointslices -n dojo`: for each Service, the pod IPs it currently sends traffic to.
     A Service with **no endpoints** sends traffic nowhere, even when everything looks green.

**What the STATUS column usually means:**

| STATUS | Usually means | Look at |
|---|---|---|
| `Pending` | No node was chosen: not enough resources, or a placement rule doesn't match | `describe` → Events (scheduler message) |
| `ErrImagePull` / `ImagePullBackOff` | The image can't be downloaded: wrong name/tag, or no access to the registry | `describe` → Events |
| `CreateContainerConfigError` | Something the container needs doesn't exist: a ConfigMap or Secret | `describe` → Events |
| `CrashLoopBackOff` | The app starts and exits, over and over (Kubernetes waits longer between each retry) | `logs --previous`, Last State, exit code |
| `OOMKilled` (in Last State) | Used more memory than its limit; exit code 137 | `describe` → Last State, `top` |
| `Running`, READY `0/1` | Running but the readiness probe fails: gets no traffic | `describe` → Readiness, Events |
| `Running`, RESTARTS climbing | The liveness probe fails, so the kubelet keeps restarting it | `describe` → Liveness, Events |
| `Running`, `1/1`, but requests fail | Nothing is wrong with the pod; look at the Service | `get endpointslices` |

The answers are at the bottom of [`debugging/broken.yaml`](debugging/broken.yaml). The top of that file
also has a glossary explaining every field it uses. In Phase 7 you do the same with `k8sgpt` and compare.

**Clean up:** `kubectl delete namespace dojo`

**Interview:** "A pod is unhealthy. How do you debug it?"

---

## 7. Cluster upgrade drill

See [`upgrade.md`](upgrade.md): simulate an upgrade on minikube, practise draining nodes, and learn the
checklist to talk through in an interview.
