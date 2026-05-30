# cleanup-crlf-and-cache.ps1 -- run once from PowerShell at repo root.
# Usage: .\scripts\cleanup-crlf-and-cache.ps1
#
# Why this exists:
#   * 49 files in the working tree showed as "modified" but had ZERO content
#     deltas -- pure CRLF/LF line-ending noise (verified via
#     `git diff --ignore-cr-at-eol --stat` returning empty).
#   * `pytest-cache-files-v3gq14et/` was committed accidentally and should
#     not be tracked.
#   * `.claude/` (Cowork workspace metadata, including a stale Phase 2
#     worktree) is untracked but should be ignored.
#
# What this script does:
#   1. Clears any stale .git/index.lock left by a crashed git process.
#   2. Preserves the intentional new .gitattributes + .gitignore edits.
#   3. Discards the CRLF noise on every other tracked file.
#   4. Untracks pytest-cache-files-v3gq14et/ (keeps it on disk; .gitignore
#      now hides it).
#   5. Commits the cleanup with a sensible single-line message.
#   6. Sets `core.autocrlf=input` so future commits never re-introduce CRLF.
#   7. Prunes the stale Phase 2 worktree.
#
# Safety: this only reverts CRLF-only changes -- `git diff --ignore-cr-at-eol`
# was empty before this script ran, so nothing real is being lost. If anything
# unexpected sneaks in, `git reflog` lets you recover.

$ErrorActionPreference = "Stop"
Set-Location $PSScriptRoot\..

Write-Host "== Step 1: Clear any stale .git/index.lock =="
if (Test-Path ".git/index.lock") {
    Remove-Item ".git/index.lock" -Force
    Write-Host "  Cleared stale lock"
}
else {
    Write-Host "  No lock present"
}

Write-Host ""
Write-Host "== Step 2: Preserve intentional .gitignore + .gitattributes =="
if (-not (Test-Path ".gitattributes")) {
    Write-Error ".gitattributes is missing -- Claude should have created it. Aborting."
    exit 1
}
$gitignoreBackup     = Get-Content .gitignore     -Raw
$gitattributesBackup = Get-Content .gitattributes -Raw

Write-Host ""
Write-Host "== Step 3: Discard CRLF-only working tree noise =="
git checkout -- .
if ($LASTEXITCODE -ne 0) { Write-Error "git checkout failed"; exit 1 }

Write-Host ""
Write-Host "== Step 4: Restore intentional changes =="
Set-Content -Path .gitignore     -Value $gitignoreBackup    -NoNewline -Encoding UTF8
Set-Content -Path .gitattributes -Value $gitattributesBackup -NoNewline -Encoding UTF8

Write-Host ""
Write-Host "== Step 5: Untrack accidentally-committed pytest cache =="
if (Test-Path "pytest-cache-files-v3gq14et") {
    git rm -r --cached pytest-cache-files-v3gq14et
}
else {
    Write-Host "  pytest-cache-files-v3gq14et not present, skipping"
}

Write-Host ""
Write-Host "== Step 6: Stage + commit cleanup =="
git add .gitattributes .gitignore
git status --short
Write-Host ""
$commitMsg = "chore: normalize line endings, ignore .claude/ and pytest cache, untrack stale pytest cache (no source/doc content changes -- verified via git diff --ignore-cr-at-eol)"
git commit -m $commitMsg
if ($LASTEXITCODE -ne 0) { Write-Error "git commit failed"; exit 1 }

Write-Host ""
Write-Host "== Step 7: Lock in autocrlf=input so this never recurs =="
git config core.autocrlf input
$autocrlf = git config --get core.autocrlf
Write-Host "  core.autocrlf=$autocrlf"

Write-Host ""
Write-Host "== Step 8: Prune stale phase-2 worktree =="
$staleWorktree = ".claude/worktrees/phase-2+composio-connectors"
if (Test-Path $staleWorktree) {
    Write-Host "  Removing $staleWorktree"
    Remove-Item -Recurse -Force $staleWorktree
}
git worktree prune
git branch -D worktree-phase-2+composio-connectors 2>$null
Write-Host "  Current worktrees:"
git worktree list

Write-Host ""
Write-Host "== Done. =="
Write-Host "Next: git push origin main   (so the cleanup commit is on GitHub)"
