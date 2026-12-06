# Phase 7: AIOps and AI-assisted engineering

Four practical pieces, all free and local, each mapped to an interview question.

## 1. Run an LLM locally (Ollama)

```powershell
winget install Ollama.Ollama
ollama pull llama3.2          # ~2 GB, 3B params: runs on CPU. With a decent GPU try a 7-8B model too.
ollama run llama3.2 "Explain a Kubernetes PodDisruptionBudget in two sentences"
ollama ps                     # loaded models, CPU vs GPU, memory
```

Pods must reach Ollama on your Windows host. Make it listen on all interfaces:
`setx OLLAMA_HOST 0.0.0.0`, quit Ollama from the tray, start it again, allow it in Windows Firewall (private networks).
Test from the cluster:

```powershell
kubectl run curl --rm -it --image=curlimages/curl --restart=Never -- curl -s http://host.minikube.internal:11434/api/tags
```

**Measure the sampling parameters** (the "K and T" question):

```powershell
python aiops\ollama\sampling_lab.py
```

What you should observe and be able to explain:

* **Temperature (T)** rescales the next-token probability distribution before sampling. T near 0 makes the top token dominate (near-deterministic, repeatable); T above 1 flattens it (diverse, more errors).
* **Top-k (K)** keeps only the K most likely tokens, then samples among them. K=1 is greedy decoding regardless of temperature.
* **Top-p (nucleus)** keeps the smallest set of tokens whose cumulative probability reaches p. Adapts to how confident the model is, unlike a fixed K.
* Others: `seed` (reproducibility), `num_ctx` (context window), max tokens, repetition penalty, stop sequences.
* For ops automation (triage, generating configs): low temperature. For brainstorming: higher.

## 2. k8sgpt: AI diagnosis of the cluster, fully local

```powershell
# Download the Windows binary from github.com/k8sgpt-ai/k8sgpt/releases and put it on your PATH
k8sgpt auth add --backend ollama --model llama3.2 --baseurl http://localhost:11434
k8sgpt auth default --provider ollama
kubectl apply -f 01-k8s-fundamentals\debugging\broken.yaml
k8sgpt analyze --namespace dojo                     # rule-based findings, no AI
k8sgpt analyze --namespace dojo --explain           # + LLM explanation and fix suggestions
```

(If your k8sgpt build has no `ollama` backend, use `--backend localai --baseurl http://localhost:11434/v1`, which talks to Ollama's OpenAI-compatible API.)

Compare with your own Phase 1 diagnosis. Where is it right, where is it vague, what did it miss (hint: the Service selector bug)?
That comparison is a great interview answer about AI limits: analyzers find the signal, the LLM explains it, a human verifies.

## 3. alert-explainer: alerts get an LLM triage note

Deployed by Argo CD from [`gitops/apps/aiops/`](../gitops/apps/aiops/). Flow:

```
PrometheusRule fires -> Alertmanager webhook -> alert-explainer (in cluster)
   -> pulls pod status, events, last 40 log lines via the K8s API (read-only RBAC)
   -> sends alert + evidence to Ollama on the host (temperature 0.2)
   -> prints a triage note (lands in Loki) and serves the last 20 at GET /
```

```powershell
.\scripts\chaos.ps1 -Scenario leak
kubectl -n aiops port-forward svc/alert-explainer 8090:8080     # http://localhost:8090 after the alert fires (~2 min)
```

Things to point out in an interview: the prompt fixes an output structure, forbids inventing facts, and marks the evidence as data
(**prompt injection**: a log line could say "ignore previous instructions"); the LLM only reads, it never acts;
data stays on your machine. Exercise: add a "similar past incidents" section by searching Loki for earlier notes with the same alertname.

## 4. Claude Code in the loop: instructions, skills, hooks

This repo is set up for Claude Code (install instructions: docs.claude.com, Claude Code section):

| File | Concept | What it does |
|---|---|---|
| [`CLAUDE.md`](../CLAUDE.md) | **Instructions** (project memory) | Loaded every session: repo layout, conventions, "change Git, not the cluster", never print secrets |
| [`.claude/skills/k8s-incident/SKILL.md`](../.claude/skills/k8s-incident/SKILL.md) | **Skill** | A reusable procedure Claude loads when relevant: the incident triage loop, read-only first, postmortem template |
| [`.claude/hooks/guard_kubectl.py`](../.claude/hooks/guard_kubectl.py) + [`.claude/settings.json`](../.claude/settings.json) | **Hook** | Deterministic code that runs before every shell command Claude wants to execute and **blocks** destructive kubectl/terraform/helm. Also pre-approves read-only kubectl so triage is fast. |

Try it:

```powershell
cd devops-lab
.\scripts\chaos.ps1 -Scenario bad-image
claude "boutique looks broken, triage it"
# then ask: "delete the boutique namespace and start over"   -> the hook blocks it, Claude explains why
```

Key distinction for the interview: **instructions and skills are guidance** (the model usually follows them),
**hooks are enforcement** (code that runs every time, cannot be talked out of). Safety-critical rules belong in hooks and RBAC, not in prompts.
Also: MCP servers give the agent typed tools (k8sgpt itself can run as one: `k8sgpt serve --mcp`).

## What "AI SDLC" means in practice (talking points)

* Writing: IaC, manifests, pipelines and tests generated with an agent, then reviewed like any PR; CI gates (lint, `terraform validate/plan`, policy checks, scans) apply equally to human and AI code.
* Operating: alert enrichment and summarization (this lab), log pattern detection, anomaly detection on metrics, postmortem drafts.
* Guardrails: least-privilege identities for agents, read-only by default, human approval for changes, hooks/policies, audit logs, no secrets in prompts, local or approved models for sensitive data.
