# setup-worktrees.ps1 -- run AFTER Phase 2a foundation commits land on main.
# Usage:   .\scripts\setup-worktrees.ps1
#
# Creates the 4 isolated worktrees for parallel connector development per
# docs/superpowers/plans/2026-05-25-phase-2-cloud-connectors-plan.md.
#
# Each worktree branches from the current tip of `main` (which by then
# includes Task 2a-1 watermark CRUD and Task 2a-2 ComposioClient).

$ErrorActionPreference = "Stop"
Set-Location $PSScriptRoot\..

# Sanity: must be on main with clean tree
$currentBranch = git rev-parse --abbrev-ref HEAD
if ($currentBranch -ne "main") {
    Write-Error "Not on main (currently on '$currentBranch'). Switch first."
    exit 1
}
if (git status --porcelain) {
    Write-Error "Working tree is dirty. Commit or stash before forking worktrees."
    git status --short
    exit 1
}

# Sanity: Phase 2a must be merged (these files should exist)
$mustExist = @(
    "src/rag/composio_client.py",
    "tests/unit/test_composio_client.py",
    "tests/unit/test_metadata_watermark.py"
)
foreach ($f in $mustExist) {
    if (-not (Test-Path $f)) {
        Write-Error "Phase 2a foundation file missing: $f. Land Tasks 2a-1 and 2a-2 before forking."
        exit 1
    }
}

New-Item -ItemType Directory -Force -Path "trees" | Out-Null

$worktrees = @(
    @{ name = "connector-gdrive";   branch = "feat/connector-gdrive"   },
    @{ name = "connector-onedrive"; branch = "feat/connector-onedrive" },
    @{ name = "connector-gmail";    branch = "feat/connector-gmail"    },
    @{ name = "connector-outlook";  branch = "feat/connector-outlook"  }
)

foreach ($wt in $worktrees) {
    $path = "trees/$($wt.name)"
    if (Test-Path $path) {
        Write-Host "Skipping $path -- already exists"
        continue
    }
    Write-Host "Creating $path on branch $($wt.branch)..."
    git worktree add -b $wt.branch $path
}

Write-Host ""
Write-Host "Worktrees ready:"
git worktree list
Write-Host ""
Write-Host "Each worktree is a full repo checkout. The agent assigned to it will:"
Write-Host "  1. cd into trees/connector-<vendor>"
Write-Host "  2. Implement Task 2b-N per the plan"
Write-Host "  3. Run unit tests + ruff inside the worktree"
Write-Host "  4. Commit on its branch"
Write-Host "  5. Write RESULTS.md at the worktree root"
