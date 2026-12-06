"""Measure what temperature, top-k and top-p actually do. Run against local Ollama.

  python aiops/ollama/sampling_lab.py               (uses llama3.2)
  python aiops/ollama/sampling_lab.py qwen3:4b

For each setting we ask the same question N times and count how many DIFFERENT answers come back.
Low diversity = deterministic (good for ops automation). High diversity = creative (good for brainstorming).
"""
import json
import sys
import urllib.request

MODEL = sys.argv[1] if len(sys.argv) > 1 else "llama3.2"
N = 5
PROMPT = "Name one Kubernetes object that is commonly misconfigured. Answer with the object name and one short reason."

SETTINGS = [
    ("greedy-ish: temperature 0", {"temperature": 0}),
    ("low temperature 0.2", {"temperature": 0.2}),
    ("default-ish temperature 0.8", {"temperature": 0.8}),
    ("hot temperature 1.5", {"temperature": 1.5}),
    ("hot but top_k 1", {"temperature": 1.5, "top_k": 1}),        # only the single most likely token is allowed
    ("hot but top_p 0.1", {"temperature": 1.5, "top_p": 0.1}),    # only tokens in the top 10% probability mass
    ("hot, top_k 100, top_p 1.0", {"temperature": 1.5, "top_k": 100, "top_p": 1.0}),
    ("temperature 0.8 + fixed seed", {"temperature": 0.8, "seed": 42}),  # reproducible randomness
]


def generate(options: dict) -> str:
    body = json.dumps({"model": MODEL, "prompt": PROMPT, "stream": False,
                       "options": {**options, "num_predict": 40}}).encode()
    req = urllib.request.Request("http://localhost:11434/api/generate", data=body,
                                 headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=120) as r:
        return json.loads(r.read())["response"].strip().replace("\n", " ")


for label, opts in SETTINGS:
    outs = [generate(opts) for _ in range(N)]
    print(f"\n=== {label}: {len(set(outs))}/{N} distinct ===")
    for o in sorted(set(outs)):
        print("  -", o[:110])
