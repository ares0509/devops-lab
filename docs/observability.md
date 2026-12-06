# Phase 4: Observability

Argo CD already deployed the stack in Phase 3. This phase is about **using** it.

| Signal | Collected by | Stored in | Query language | Look at it in |
|---|---|---|---|---|
| Metrics | Prometheus scraping `/metrics` (ServiceMonitors), node-exporter, kube-state-metrics, cAdvisor | Prometheus TSDB | PromQL | Grafana, Prometheus UI |
| Logs | Alloy tailing pod logs via the API | Loki | LogQL | Grafana Explore |
| Traces | Apps send OTLP -> Alloy -> | Tempo | TraceQL | Grafana Explore |
| Alerts | PrometheusRule evaluated by Prometheus | Alertmanager (routing, grouping, silencing) | | Alertmanager UI, webhook |

## Open everything

```powershell
kubectl -n monitoring port-forward svc/kube-prometheus-stack-grafana 3000:80          # admin / admin
kubectl -n monitoring port-forward svc/kube-prometheus-stack-prometheus 9090:9090
kubectl -n monitoring port-forward svc/kube-prometheus-stack-alertmanager 9093:9093
```

If a service name differs, `kubectl -n monitoring get svc` (names derive from the Argo app name).

## Exercises

**1. Metrics: know the built-ins.** Grafana -> Dashboards: open "Kubernetes / Compute Resources / Namespace (Pods)" for `boutique`.
In Prometheus -> Status -> Targets, confirm `status-api` is UP. Write these queries yourself:

```promql
sum by (namespace) (rate(container_cpu_usage_seconds_total{container!=""}[5m]))     # CPU per namespace
sum by (pod) (container_memory_working_set_bytes{namespace="boutique",container!=""}) # memory per pod (what OOMKill uses)
kube_pod_container_status_restarts_total > 0                                         # who is restarting
sum(rate(http_requests_total{job="status-api"}[1m])) by (status)                     # RED: rate by status
```

**2. Your own dashboard.** Open "status-api (RED)" (shipped as a ConfigMap, i.e. dashboards as code). Generate traffic:

```powershell
kubectl -n status-api port-forward svc/status-api 18080:80
1..500 | % { Invoke-RestMethod "http://localhost:18080/work?ms=$(Get-Random -Max 200)" | Out-Null }
```

**3. Fire alerts.** `.\scripts\chaos.ps1 -Scenario errors`, then `latency`, then `leak`. Watch:
Prometheus -> Alerts (pending -> firing after `for: 1m`), Alertmanager UI, and in Phase 7 the LLM triage note.
Why `for: 1m`? To avoid paging on a single bad scrape. Why alert on error ratio instead of CPU? Users feel errors, not CPU.

**4. Logs.** Grafana -> Explore -> Loki:

```logql
{namespace="status-api"} | json | status >= 500
sum by (pod) (count_over_time({namespace="boutique"} |= "error" [5m]))
{namespace="boutique", app="frontend"} | json | line_format "{{.http_req_method}} {{.http_req_path}} {{.http_resp_status}}"
```

**5. Traces.** Browse the shop and add to cart. Grafana -> Explore -> Tempo -> Search, service `frontend`.
Open a trace of `/cart/checkout`: see checkout -> payment, email, shipping, currency spans and where time goes.
Then `.\scripts\chaos.ps1 -Scenario netpol-block` and find the failing span. Remove it with
`kubectl -n boutique delete netpol chaos-deny-payment`.
If no traces arrive: check Alloy logs (`kubectl -n monitoring logs deploy/alloy`) and that boutique pods have `ENABLE_TRACING=1`.

**6. Correlate.** From a Tempo span jump to logs ("Logs for this span"). Metrics -> logs -> traces in one tool is the whole point.

## Interview summary

* Observability = being able to answer **new** questions about the system from its outputs, not just pre-defined dashboards.
* Three pillars: metrics (cheap, aggregated, alerting), logs (detail, events), traces (request path across services). Plus profiles as a fourth.
* Methods: **RED** for services (Rate, Errors, Duration), **USE** for resources (Utilization, Saturation, Errors). **Golden signals**: latency, traffic, errors, saturation.
* Alert on symptoms tied to SLOs; route by severity; every alert has a runbook; avoid alert fatigue.
* Prod differences: Prometheus HA or remote write to Thanos/Mimir/managed Prometheus; Loki and Tempo on object storage; OpenTelemetry Collector as the vendor-neutral pipeline; Datadog/Azure Monitor as SaaS alternatives.
