---
name: k8s-incident
description: Triage a broken or degraded workload in this lab cluster (pods crashing, pending, not ready, alerts firing, errors or latency up). Use when the user reports something broken, an alert, or asks to debug/triage/investigate a namespace, pod or service.
---

# Kubernetes incident triage

Work read-only until the cause is confirmed. Never fix by hand what Argo CD manages; propose a Git change instead.

## 1. Scope (1 minute)
- What is the symptom and since when? Which namespace/app?
- `kubectl get applications -n argocd` : did something just sync? Check the app's history for the last deploy.
- `kubectl get pods -n <ns> -o wide` : status, restarts, node, age.

## 2. Narrow down with the standard loop
For each unhealthy pod, in this order, stop when the cause is clear:
1. `kubectl describe pod <p> -n <ns>` : read **Events**, `Last State`, exit code (137 = OOMKilled/SIGKILL, 1 = app error), probe failures.
2. `kubectl logs <p> -n <ns> --previous --tail=50` for crashed containers, without `--previous` for running ones.
3. `kubectl get events -n <ns> --sort-by=.lastTimestamp | Select-Object -Last 20`
4. Service path: `kubectl get svc,endpointslices -n <ns>` : no endpoints means selector mismatch or no ready pods.
5. Resources: `kubectl top pod -n <ns>`, `kubectl describe quota -n <ns>`, node pressure in `kubectl describe node`.
6. Network: NetworkPolicies in the namespace (`kubectl get netpol -n <ns>`) when calls time out but pods look healthy.

Status cheat sheet: `Pending` = scheduling (resources, affinity, taints, quota, PVC). `ImagePullBackOff` = image name/tag/registry auth.
`CreateContainerConfigError` = missing ConfigMap/Secret. `CrashLoopBackOff` = app exits; read previous logs. `Running 0/1` = readiness.

## 3. Use the telemetry
- Metrics: PromQL in Prometheus (port-forward 9090), e.g. `status_api:error_ratio:rate2m`, `kube_pod_container_status_restarts_total`.
- Logs: LogQL in Grafana Explore, e.g. `{namespace="<ns>"} |= "error"`.
- Traces: Tempo, search by service, look for error spans.
- `k8sgpt analyze --namespace <ns>` as a second opinion (it can be wrong: verify).

## 4. Report back in this format
```
Summary:      one sentence
Root cause:   what and the evidence (quote the event or log line)
Fix:          the Git change (file + diff), or the one-off command for the human to run, and why
Prevention:   probe/limit/alert/policy that would have caught it earlier
```

## 5. After the fix
Offer to write a 5-line postmortem to `docs/postmortems/YYYY-MM-DD-<slug>.md`: impact, timeline, root cause, fix, follow-ups.
