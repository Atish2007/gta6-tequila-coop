# make-and-apply-coop-patch.ps1 -- v1
# Generates patches/tequila-0.8.2-coop.patch programmatically and applies it.
# No hand-copied patch bytes: the edit is done in-memory with an exact-match
# guard, then git itself produces the patch bytes, then the worktree is reset
# and the generated patch is applied through the normal pipeline (proving the
# patch file is valid). Self-healing worktree handling; upstream stays pristine.
$ErrorActionPreference = 'Stop'
$Project  = 'C:\Arshia\GTA VI Co-oP'
$Upstream = Join-Path $Project 'upstream\tequila'
$Work     = Join-Path $Project 'work\tequila-coop'
$Patch    = Join-Path $Project 'patches\tequila-0.8.2-coop.patch'
$Pin      = 'dc9231d5cbbde13a357e1c938f038ff3d7272c9a'
$RelFile  = 'apps/larp/src/hooks.rs'

# ---- guards ----
$head = (git -C $Upstream rev-parse HEAD).Trim()
if ($head -ne $Pin) { throw "upstream not at pinned commit: $head" }
if (git -C $Upstream status --porcelain) { throw 'upstream tree is modified; refusing (keep it pristine)' }

# ---- fresh worktree ----
if (Test-Path -LiteralPath $Work) {
    Write-Host '[info] removing leftover work dir'
    Remove-Item -LiteralPath $Work -Recurse -Force
}
git -C $Upstream worktree prune
if ($LASTEXITCODE) { throw "worktree prune failed ($LASTEXITCODE)" }
New-Item -ItemType Directory -Force -Path (Split-Path $Work) | Out-Null
Write-Host '[info] adding worktree (red git progress is NORMAL)...'
git -C $Upstream worktree add --detach $Work $Pin
if ($LASTEXITCODE) { throw "worktree add failed ($LASTEXITCODE)" }

# ---- verified in-place edit ----
$hooksPath = Join-Path $Work ($RelFile -replace '/','\')
$raw = [System.IO.File]::ReadAllText($hooksPath)
if ($raw.Length -gt 0 -and $raw[0] -eq [char]0xFEFF) { throw 'unexpected BOM in hooks.rs' }
$eol = if ($raw.Contains("`r`n")) { "`r`n" } else { "`n" }
Write-Host ("[info] hooks.rs line endings: " + $(if ($eol -eq "`r`n") { 'CRLF' } else { 'LF' }))

$oldLines = @(
    '            // SAFETY: same idle, hash-identified image as the selector above.',
    '            unsafe { crate::first_person_fov::install(blake3_hex, base) };'
)
$newLines = @(
    '            // COOP (TEQUILA_COOP=1): reserve the scene-camera publication for the co-op',
    '            // core by NOT installing the host''s first-person FOV/lens override. The',
    '            // selector hook above stays; only the lens override that would redirect the',
    '            // publisher is skipped. With the flag unset this is byte-identical to stock.',
    '            if std::env::var_os("TEQUILA_COOP").as_deref() == Some(std::ffi::OsStr::new("1")) {',
    '                tracing::info!("COOP camera: scene publisher reserved for the co-op core; first-person FOV override inactive");',
    '            } else {',
    '                // SAFETY: same idle, hash-identified image as the selector above.',
    '                unsafe { crate::first_person_fov::install(blake3_hex, base) };',
    '            }'
)
$oldBlock = ($oldLines -join $eol)
$newBlock = ($newLines -join $eol)
$cnt = 0; $pos = 0
while (($pos = $raw.IndexOf($oldBlock, $pos, [StringComparison]::Ordinal)) -ge 0) { $cnt++; $pos += $oldBlock.Length }
if ($cnt -ne 1) { throw "anchor block found $cnt time(s), expected exactly 1 - stopping, will not guess" }
$mod = $raw.Replace($oldBlock, $newBlock)
[System.IO.File]::WriteAllText($hooksPath, $mod, (New-Object System.Text.UTF8Encoding($false)))
Write-Host '[info] edit applied in worktree; generating patch with git...'

# ---- let git produce the patch bytes ----
$null = New-Item -ItemType Directory -Force -Path (Split-Path $Patch)
git -C $Work diff --output="$Patch" -- $RelFile
if ($LASTEXITCODE -or -not (Test-Path -LiteralPath $Patch)) { throw 'git diff did not write the patch file' }
$pSize = (Get-Item -LiteralPath $Patch).Length
if ($pSize -lt 100) { throw "patch unexpectedly small ($pSize bytes)" }
Write-Host ("[info] patch written: {0} bytes -> {1}" -f $pSize, $Patch)

# ---- reset worktree, then apply the generated patch through the normal pipeline ----
git -C $Work checkout -- $RelFile
if ($LASTEXITCODE) { throw 'resetting the worktree edit failed' }
git -C $Work apply --check --whitespace=error-all "$Patch"
if ($LASTEXITCODE) { throw 'generated patch failed apply --check (should never happen - report it)' }
git -C $Work apply --whitespace=error-all "$Patch"
if ($LASTEXITCODE) { throw 'generated patch failed to apply (report it)' }

Write-Host "Applied OK. Work tree: $Work"
git -C $Work status --short
git -C $Work diff --stat