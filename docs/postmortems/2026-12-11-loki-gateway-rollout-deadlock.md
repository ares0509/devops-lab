# 2026-12-11: loki-gateway rollout deadlocked on a single node

- **Impact:** None for users; the old loki-gateway pod kept serving logs the whole time. The gateway was stuck
  mid-rollout for ~31h (2026-12-11 08:06 UTC until the fix synced on 2026-12-12), and the new sidecar image never shipped.
- **Detection:** `KubePodNotReady` and `KubeDeploymentRolloutStuck` (namespace `monitoring`) fired at 11:32 UTC,
  but nobody looked: Alertmanager routes only to the `null` receiver and alert-explainer. Found by chance on
  2026-12-12 while debugging something else (an empty alert-explainer page), so time to detect was about a day.
- **Root cause:** `targetRevision: "*"` picked up Loki chart 22.0.1, which bumped the gateway's
  `access-log-exporter` sidecar (1.0.4 → 1.0.5) and started a rollout. With 1 replica, RollingUpdate 25%/25%
  rounds to maxSurge 1 / maxUnavailable 0: the new pod must be Ready before the old one is removed. The chart's
  default HARD pod anti-affinity (`topologyKey: kubernetes.io/hostname`) forbids two gateway pods on one node,
  and minikube has one node. Evidence: `FailedScheduling: 0/1 nodes are available: 1 node(s) didn't match pod
  anti-affinity rules`; ReplicaSet `loki-gateway-d4d4685d4` (rev 2) stayed at 0 Ready while `loki-gateway-796c757cf` (rev 1) stayed at 1.
- **Fix:** `gitops/values/loki.yaml`: gateway anti-affinity switched from `required` to `preferred`. Because Helm
  deep-merges values, the default `required...` key is set to `null` to delete it. Verified with `helm template` before pushing.
  That alone did NOT unstick it: anti-affinity is checked both ways, and the OLD pod still carried the hard rule
  (`didn't satisfy existing pods anti-affinity rules`). The old pod had to be deleted once by hand so the new
  pod could take the node; after that no hard rule is left and future rollouts surge normally.
- **Follow-ups:**
  - Pin chart versions in `gitops/argocd-apps/*.yaml` instead of `"*"` (second surprise from an
    automatic chart upgrade, after the removed `minio` key).
  - Route `KubeDeploymentRolloutStuck` and `KubePodNotReady` to a receiver a person reads (Slack/email), not only `null`.
  - Review: anywhere else using required anti-affinity with replicas >= node count deadlocks the same way.
    In prod: keep a spare node, or use `maxSurge: 0 / maxUnavailable: 1` for single-replica components.
