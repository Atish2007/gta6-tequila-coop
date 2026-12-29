# apply-coop-patch.ps1 -- v3: apply the co-op patch to a SEPARATE worktree.
# Fixes: no stderr piping into the pipeline (PS 5.1 turns native stderr into
# terminating errors under ErrorActionPreference=Stop); remove -> prune -> add
# ordering so every previous state (missing dir, stale registration, half-built
# worktree) self-heals. Upstream stays pristine; git's own red progress text is
# normal, the script's verdict comes from exit codes only.
$ErrorActionPreference = 'Stop'
$Project  = 'C:\Arshia\GTA VI Co-oP'
$Upstream = Join-Path $Project 'upstream\tequila'
$Work     = Join-Path $Project 'work\tequila-coop'
$Patch    = Join-Path $Project 'patches\tequila-0.8.2-coop.patch'
$Pin      = 'dc9231d5cbbde13a357e1c938f038ff3d7272c9a'

$head = (git -C $Upstream rev-parse HEAD).Trim()
if ($head -ne $Pin) { throw "upstream not at pinned commit: $head" }
if (git -C $Upstream status --porcelain) { throw 'upstream tree is modified; refusing (keep it pristine)' }
if (-not (Test-Path -LiteralPath $Patch)) { throw "patch missing: $Patch" }

# Self-heal in the correct order: remove leftovers first, then clear any stale
# registration, then create fresh.
if (Test-Path -LiteralPath $Work) {
    Write-Host '[info] removing leftover work dir'
    Remove-Item -LiteralPath $Work -Recurse -Force
}
git -C $Upstream worktree prune
if ($LASTEXITCODE) { throw "worktree prune failed ($LASTEXITCODE)" }

New-Item -ItemType Directory -Force -Path (Split-Path $Work) | Out-Null
Write-Host '[info] adding worktree (git progress in red is NORMAL)...'
git -C $Upstream worktree add --detach $Work $Pin
if ($LASTEXITCODE) { throw "worktree add failed ($LASTEXITCODE)" }

Write-Host '[info] checking patch...'
git -C $Work apply --check --whitespace=error-all $Patch
if ($LASTEXITCODE) { throw "patch does NOT apply cleanly (drift) - stopping ($LASTEXITCODE)" }
git -C $Work apply --whitespace=error-all $Patch
if ($LASTEXITCODE) { throw "patch apply failed ($LASTEXITCODE)" }

Write-Host "Applied OK. Work tree: $Work"
git -C $Work status --short