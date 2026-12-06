# set-repo.ps1: replaces the YOUR_GITHUB_USER placeholder in every manifest, Terraform file and doc
# with your GitHub username, so the lab points at YOUR fork.
#
# Usage:  .\scripts\set-repo.ps1 -GitHubUser lazar-x
#
# WHY THIS IS NEEDED
#   In GitOps the Git repo is the source of truth, so the cluster has to know which repo to watch.
#   That URL is written in several places:
#     - terraform/envs/local/terraform.tfvars        repo URL for the root app (app-of-apps), which
#                                                    points Argo CD at gitops/argocd-apps/
#     - gitops/argocd-apps/*.yaml                    repoURL: Argo CD clones this repo to read manifests and values
#     - gitops/apps/status-api/kustomization.yaml    image ghcr.io/<user>/status-api, the image CI pushes
#   Until the placeholder is replaced, Argo CD tries to clone a repo that doesn't exist and every app
#   shows a "repository not found" error in its status.
#
# WHY FIND-AND-REPLACE ONCE, INSTEAD OF A PLACEHOLDER FILLED IN AT DEPLOY TIME ("TEMPLATING")
#   Two ways to get your username into the files:
#     A. Replace it once and commit (this script). Git then contains the real value, like doing
#        "Replace in Files" in Visual Studio and committing.
#     B. Keep a placeholder in Git ({{ .Values.githubUser }}) plus a separate file with the value, and let a
#        tool combine them just before deploying, like token replacement in an Azure DevOps release.
#   A is better here: what you read in Git is exactly what Argo CD applies, with no "render" step in
#   between to debug. The value is set once and never changes, so a variable would buy nothing.
#   B wins when many teams or environments (dev/staging/prod) share the same YAML with small differences:
#   one template instead of N copies that drift apart. Tools for that:
#     - Helm values         placeholders in a chart, filled in from a values file (gitops/values/)
#     - Kustomize overlays  plain YAML plus per-environment patches, no placeholders (gitops/apps/boutique/)
#     - Argo CD ApplicationSet  one template that generates many Argo CD Applications (per team, per cluster)
#   Interview line: "Templating removes duplication but adds a render step between Git and the cluster."
#
# AFTER RUNNING: review with `git diff`, then commit and push. Argo CD only sees what is pushed.
# Safe to re-run: once the placeholder is gone, nothing matches and no file changes.

param([Parameter(Mandatory = $true)][string]$GitHubUser)

# GHCR (GitHub Container Registry) rejects image names with uppercase letters, and the username is
# part of the image name (ghcr.io/<user>/status-api). GitHub usernames are case-insensitive, so
# lowercasing is always safe.
$user = $GitHubUser.ToLower()

# Only text formats that can contain the URL. The excluded folders are not ours:
#   .git        Git's internal database; editing it would corrupt the repo
#   .terraform  downloaded providers and modules (Terraform's cache)
Get-ChildItem -Recurse -File -Include *.yaml, *.yml, *.tf, *.tfvars, *.md |
  Where-Object { $_.FullName -notmatch '\\\.git\\' -and $_.FullName -notmatch '\\\.terraform\\' } |
  ForEach-Object {
    # Read and write the whole file as UTF-8 WITHOUT a BOM, through .NET, because in Windows
    # PowerShell 5.1 Get-Content/Set-Content default to the ANSI code page (any non-ASCII character,
    # e.g. an arrow in a doc, would be corrupted) and -Encoding UTF8 adds a BOM some tools dislike.
    # Reading the whole file as one string also keeps line endings as they are, so the only change
    # `git diff` shows is the username itself.
    $c = [System.IO.File]::ReadAllText($_.FullName)
    if ($c -match 'YOUR_GITHUB_USER') {
      [System.IO.File]::WriteAllText($_.FullName, ($c -replace 'YOUR_GITHUB_USER', $user), (New-Object System.Text.UTF8Encoding $false))
      Write-Host "updated $($_.FullName)"
    }
  }
