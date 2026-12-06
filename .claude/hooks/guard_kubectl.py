"""Claude Code PreToolUse hook: block destructive infrastructure commands.

Claude Code sends the pending tool call as JSON on stdin. Exit code 2 = block the call;
whatever we print to stderr is shown to Claude as the reason, so it can adapt.
Exit 0 = allow (normal permission rules still apply).
"""
import json
import re
import sys

BLOCKED = [
    (r"\bkubectl\b.*\bdelete\b.*\b(namespace|ns|node|nodes|crd|customresourcedefinition|pv|pvc)\b",
     "Deleting namespaces, nodes, CRDs or volumes is irreversible."),
    (r"\bkubectl\b.*\bdelete\b.*(--all\b|-A\b|--all-namespaces\b)", "Bulk delete."),
    (r"\bkubectl\b.*\bdrain\b", "Draining nodes evicts workloads; a human should do this."),
    (r"\bkubectl\b.*\bget\b.*\bsecrets?\b.*-o\s*(yaml|json|jsonpath)", "Would print secret values into the transcript."),
    (r"\bterraform\b.*\b(apply|destroy)\b.*-auto-approve", "terraform apply/destroy without review."),
    (r"\bterraform\b\s+destroy\b", "terraform destroy."),
    (r"\bterraform\b\s+state\s+(rm|push)\b", "Manual state surgery."),
    (r"\bhelm\b\s+(uninstall|delete)\b", "Removing a Helm release. Argo CD manages these: change Git instead."),
    (r"\bminikube\b\s+delete\b", "Deletes the whole cluster."),
    (r"\bgit\b\s+push\b.*(--force|-f\b)", "Force push rewrites shared history."),
]

payload = json.load(sys.stdin)
if payload.get("tool_name") != "Bash":
    sys.exit(0)
command = payload.get("tool_input", {}).get("command", "")

for pattern, reason in BLOCKED:
    if re.search(pattern, command, re.IGNORECASE):
        print(
            f"BLOCKED by guard_kubectl hook: {reason}\n"
            "This lab is GitOps-managed. Propose the change as a Git diff, or give the exact command "
            "for the human to run themselves after review.",
            file=sys.stderr,
        )
        sys.exit(2)
sys.exit(0)
