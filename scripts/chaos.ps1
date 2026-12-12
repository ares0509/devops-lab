# chaos.ps1: game-day chaos. Each scenario breaks something realistic. Your job:
#   1. detect it from the signals (Grafana dashboards, alerts, Argo CD status), not from this script
#   2. find the root cause (the k8s-incident skill / debugging dojo flow)
#   3. fix it the GitOps way, or explain why a manual fix is fine here
#   4. write a postmortem (docs/postmortems/TEMPLATE.md)
#
# Usage:  .\scripts\chaos.ps1                      list scenarios
#         .\scripts\chaos.ps1 -Scenario <name>     inject one
#
# WHY DO THIS AT ALL
#   Monitoring you have never seen fire is monitoring you can't trust. A game day checks three things
#   at once: does the system heal itself, do the alerts fire (and only the right ones), and do YOU know
#   where to look. In an interview, "I broke it on purpose and here is what I learned" beats theory.
#
# WHY kubectl HERE IS FINE
#   The lab rule is "change Git, not the cluster", because Argo CD reverts manual edits. Chaos is the
#   exception on purpose: you are creating drift and watching what Argo CD does about it. Some
#   scenarios get undone automatically and some do not; working out which, and why, is the lesson.
#
# Each scenario below has: SIMULATES (the real-world event), EXPECT (what you should observe),
# LEARN (the takeaway), UNDO (if it doesn't heal itself).

param([string]$Scenario = "")

$scenarios = [ordered]@{
  "kill-redis"    = "Delete the redis-cart pod repeatedly for 60s (cart breaks, does it recover?)"
  "scale-zero"    = "Scale productcatalogservice to 0 (does Argo CD self-heal undo it?)"
  "bad-image"     = "Set an image tag that does not exist on currencyservice (ImagePullBackOff)"
  "latency"       = "Make status-api slow: about 30s of 800ms requests (latency alert)"
  "errors"        = "Make status-api fail 40% of requests (error-rate alert)"
  "leak"          = "Leak memory in status-api until OOMKilled"
  "netpol-block"  = "Apply a NetworkPolicy that silently blocks checkout -> payment"
  "node-pressure" = "Drain a node and watch pods move (multi-node clusters only)"
}

if (-not $Scenario) { $scenarios.GetEnumerator() | ForEach-Object { "{0,-15} {1}" -f $_.Key, $_.Value }; exit }

function Invoke-StatusApi($calls) {
  # Sends traffic to status-api through a temporary port-forward, so the drill needs no Ingress.
  # Note: port-forward to a Service picks ONE pod and sticks to it. All traffic hits a single
  # replica, which is why only one pod misbehaves in the leak scenario while the other stays healthy.
  # If 18080 is already listening (your own port-forward from docs/observability.md), reuse it: a second
  # port-forward on the same port fails at once with "address already in use".
  if (Get-NetTCPConnection -LocalPort 18080 -State Listen -ErrorAction SilentlyContinue) {
    Write-Host "Reusing the existing listener on localhost:18080" -ForegroundColor DarkGray
    & $calls; return
  }
  $pf = Start-Process kubectl -ArgumentList "-n status-api port-forward svc/status-api 18080:80" -PassThru -WindowStyle Hidden
  Start-Sleep 3   # give the tunnel time to open before the first request
  if ($pf.HasExited) { Write-Host "port-forward to status-api failed (pods not Running?)" -ForegroundColor Red; exit 1 }
  # -ErrorAction SilentlyContinue: in the leak scenario the pod gets OOMKilled, the tunnel dies with it,
  # and there is no process left to stop.
  try { & $calls } finally { Stop-Process $pf.Id -ErrorAction SilentlyContinue }
}

switch ($Scenario) {

  # SIMULATES: a crashing cache or a node losing a pod.
  # EXPECT: the Deployment's ReplicaSet recreates the pod each time (that is Kubernetes self-healing,
  #   not Argo CD). But redis-cart stores data in an emptyDir, so every restart wipes ALL carts.
  #   cartservice errors show up in logs (Loki) and traces (Tempo) while Redis is down.
  # LEARN: "the pod came back" is not "the service is fine". State needs persistence (PVC +
  #   StatefulSet, or a managed Redis), and you must know which components are stateful.
  # UNDO: nothing, it recovers. The lost carts stay lost.
  "kill-redis" { 1..6 | ForEach-Object { kubectl -n boutique delete pod -l app=redis-cart --wait=false; Start-Sleep 10 } }

  # SIMULATES: someone (or a bad script) runs `kubectl scale` by hand during an incident.
  # EXPECT (without a replicas patch): NOT undone. selfHeal only reverts fields that are in the desired
  #   state, and the upstream boutique Deployments don't set `replicas`. Argo CD sees no drift, the app
  #   stays Synced and Healthy (a 0-replica Deployment counts as healthy), and product pages fail.
  # EXPECT (with the replicas patch in gitops/apps/boutique/kustomization.yaml): the app goes OutOfSync
  #   within seconds (the controller WATCHES the cluster, no Git poll or webhook involved) and selfHeal
  #   scales back to 2. Run the scenario twice in a few minutes and the second revert is SLOW: Argo CD
  #   backs off repeated self-heals to the same Git revision (exponential: 2s, x3 each time, capped at
  #   about 5 min). The controller log says it plainly:
  #     "Skipping auto-sync: already attempted sync to [<sha>] ... (retrying in 2m25s)"
  #   The backoff exists so Argo CD doesn't hot-loop against another controller that keeps changing the
  #   same field (an HPA, a mutating webhook, an operator). Health stays "Healthy" at 0 replicas meanwhile.
  # LEARN: GitOps only protects what you declared. Declare replicas (or an HPA) for anything you want
  #   enforced, and alert on user-facing symptoms (frontend errors), never on "Argo says green".
  #   selfHeal is a safety net with backoff, not an instant guarantee.
  # UNDO: nothing if the patch is in Git (wait for the backoff, or press SYNC in the UI to skip it).
  #   Without the patch: kubectl -n boutique scale deploy productcatalogservice --replicas=1
  "scale-zero" { kubectl -n boutique scale deploy productcatalogservice --replicas=0 }

  # SIMULATES: a deploy with a typo'd or never-pushed image tag.
  # EXPECT: two safety nets. (1) The rolling update starts ONE new pod, which hits ImagePullBackOff,
  #   while the old pod keeps serving (with 1 replica, maxUnavailable 25% rounds down to 0), so no
  #   outage, just a stuck rollout. (2) The image IS in the manifest, so Argo CD sees drift and
  #   selfHeal puts the real tag back, usually within seconds.
  # LEARN: compare with scale-zero (declared vs undeclared fields). In CI/CD, gate on
  #   `kubectl rollout status` / Argo CD health so a stuck rollout fails the pipeline.
  # UNDO: nothing, Argo CD reverts it. If it doesn't, check the app's syncPolicy.
  "bad-image"  { kubectl -n boutique set image deploy/currencyservice server=us-central1-docker.pkg.dev/google-samples/microservices-demo/currencyservice:does-not-exist }

  # SIMULATES: a slow dependency or a slow DB query.
  # EXPECT: 150 requests x 800ms = about 2 minutes of slow traffic. StatusApiHighLatency fires when
  #   p95 > 500ms (2m window) for 1m: Pending after ~30s, Firing after ~1.5 min, resolved ~2 min after the
  #   script ends. Watch Inactive -> Pending -> Firing in Prometheus/Alertmanager WHILE it runs: those pages
  #   show only the current state. Missed it? `ALERTS{alertname="StatusApiHighLatency"}` in Prometheus
  #   Graph shows the alert's history (that's how you build a postmortem timeline).
  # LEARN: RED metrics (Rate, Errors, Duration); latency must come from a histogram (p95) because
  #   an average hides the slow tail; `for:` stops a single slow request from paging anyone.
  "latency"    { Invoke-StatusApi { 1..150 | ForEach-Object { try { Invoke-RestMethod "http://localhost:18080/work?ms=800" | Out-Null } catch {} } } }

  # SIMULATES: a bad release or a failing downstream returning 5xx.
  # EXPECT: StatusApiHighErrorRate fires (error ratio > 5% over 2m, for 1m). The 2m rate window keeps
  #   the ratio high for a while after the burst ends, so the alert also resolves with a delay.
  # LEARN: alert on the error RATIO (an SLO-style signal), not on raw error counts that grow with traffic.
  #   The runbook annotation on the rule tells on-call where to look first.
  "errors"     { Invoke-StatusApi { 1..300 | ForEach-Object { try { Invoke-RestMethod "http://localhost:18080/fail?rate=0.4" | Out-Null } catch {} } } }

  # SIMULATES: a memory leak.
  # EXPECT: up to 40 x 10 MB against a 256Mi limit, all on one pod (see Invoke-StatusApi). The kernel
  #   OOM-kills the container: Last State Terminated, Reason OOMKilled, exit code 137, restart count +1.
  #   StatusApiMemoryNearLimit (> 80% for 1m) may NOT fire: a fast leak hits the limit before `for: 1m`
  #   passes. The port-forward dies with the pod, so the remaining calls fail silently.
  # LEARN: fast failures beat slow alerts. Also alert on restarts / OOMKilled
  #   (kube_pod_container_status_last_terminated_reason). The memory limit is what makes the damage
  #   one restarted pod instead of a starved node.
  "leak"       { Invoke-StatusApi { 1..40 | ForEach-Object { try { Invoke-RestMethod "http://localhost:18080/leak?mb=10" | Out-Null } catch {} } } }

  # SIMULATES: someone "tightens security" with an egress policy and forgets one dependency.
  # HOW: NetworkPolicies only ever ALLOW, and allows from all policies add up. A deny-all INGRESS policy
  #   on paymentservice would change nothing, because payment-email-from-checkout already allows checkout
  #   in. So this blocks on the other side: an EGRESS policy on checkoutservice that allows DNS, Alloy
  #   (traces) and every downstream except paymentservice.
  # EXPECT: the shop works, place-order hangs then fails. Nothing crashes, every pod is Ready, so no
  #   pod-level alert fires. In Tempo the checkout trace shows the Charge call to paymentservice timing out.
  # LEARN: NetworkPolicy semantics (allow-lists, union; a pod selected by an Egress policy loses all
  #   other egress; DNS must be allowed explicitly). Traces find "who can't talk to whom" quickly.
  #   It is also NOT reverted by Argo CD: prune/selfHeal only touch resources Argo CD manages, and this
  #   one is not in Git.
  # UNDO: kubectl -n boutique delete netpol chaos-deny-payment
  "netpol-block" {
@"
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: { name: chaos-deny-payment, namespace: boutique }
spec:
  podSelector: { matchLabels: { app: checkoutservice } }
  policyTypes: [Egress]
  egress:
    - to:   # DNS, or nothing resolves
        - namespaceSelector: { matchLabels: { kubernetes.io/metadata.name: kube-system } }
          podSelector: { matchLabels: { k8s-app: kube-dns } }
      ports: [{ port: 53, protocol: UDP }, { port: 53, protocol: TCP }]
    - to:   # Alloy, so traces still arrive and you can see the failure
        - namespaceSelector: { matchLabels: { kubernetes.io/metadata.name: monitoring } }
    - to:   # every checkout dependency EXCEPT paymentservice
        - podSelector:
            matchExpressions:
              - { key: app, operator: In, values: [cartservice, currencyservice, productcatalogservice, shippingservice, emailservice] }
"@ | kubectl apply -f -
  }

  # SIMULATES: node maintenance, a cluster upgrade, or a node being replaced.
  # EXPECT: drain = cordon (no new pods) + evict pods. Evictions respect PodDisruptionBudgets
  #   (status-api allows 1 unavailable), and evicted pods are rescheduled on the remaining node.
  #   DaemonSet pods stay (they belong on every node).
  # LEARN: this is exactly what a node-pool upgrade does node by node. Replicas, PDBs and topology
  #   spread decide whether users notice. Single-replica boutique services will blip.
  # UNDO: kubectl uncordon <node>  (pods do NOT move back on their own; the scheduler only places new pods)
  "node-pressure" {
    $nodes = @(kubectl get nodes -o jsonpath='{.items[*].metadata.name}' | ForEach-Object { $_ -split ' ' })
    # On a single-node cluster draining evicts everything and nothing can reschedule: an outage, not a drill.
    if ($nodes.Count -lt 2) { Write-Host "node-pressure needs 2+ nodes (bootstrap.ps1 -Nodes 2). Skipped." -ForegroundColor Red; exit 1 }
    $node = $nodes[-1]   # last node, i.e. a worker, never the first (control-plane) node
    kubectl drain $node --ignore-daemonsets --delete-emptydir-data
    Write-Host "Undo with: kubectl uncordon $node"
  }

  default { Write-Host "Unknown scenario. Run without -Scenario to list them."; exit 1 }
}
Write-Host "Chaos '$Scenario' injected. Go find it." -ForegroundColor Yellow
