# fix-overlay-patch.ps1 -- regenerate the vtable overlay patch with PORTABLE
# relative paths (a/src/... b/src/...), verify it applies to a fresh pristine
# extract with strict git apply --check, then replace patches/ (old backed up).
# Root cause of CI failure: the old patch carried quoted absolute Windows paths
# from `git diff --no-index`, which can never apply on another machine.
$ErrorActionPreference = 'Stop'
$Project  = 'C:\Arshia\GTA VI Co-oP'
$Pristine = Join-Path $Project 'upstream\source\scripthook-vi\src\core\overlay_d3d12.cpp'
$Patched  = Join-Path $Project 'work\core-src\scripthook-vi\src\core\overlay_d3d12.cpp'
$Rel      = 'src/core/overlay_d3d12.cpp'
$PatchOut = Join-Path $Project 'patches\shvi-overlay-vtable-20261229-131709.patch'
$stamp    = Get-Date -Format 'yyyyMMdd-HHmmss'
$work     = Join-Path $env:TEMP "coop-patchfix-$stamp"

foreach ($p in @($Pristine, $Patched)) {
    if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { throw "missing: $p" }
}
if ((Get-FileHash -LiteralPath $Pristine).Hash -eq (Get-FileHash -LiteralPath $Patched).Hash) {
    throw 'pristine and patched files are identical - nothing to diff'
}

New-Item -ItemType Directory -Force -Path (Join-Path $work 'a\src\core') | Out-Null
New-Item -ItemType Directory -Force -Path (Join-Path $work 'b\src\core') | Out-Null
New-Item -ItemType Directory -Force -Path (Join-Path $work 'verify\src\core') | Out-Null
Copy-Item -LiteralPath $Pristine -Destination (Join-Path $work "a\$Rel") -Force
Copy-Item -LiteralPath $Patched  -Destination (Join-Path $work "b\$Rel") -Force
Copy-Item -LiteralPath $Pristine -Destination (Join-Path $work "verify\$Rel") -Force

$newPatch = Join-Path $work 'overlay.patch'
Push-Location $work
try {
    $prev = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    git diff --no-index --output="$newPatch" -- "a/$Rel" "b/$Rel"
    $rc = $LASTEXITCODE
    $ErrorActionPreference = $prev
    if ($rc -gt 1 -or -not (Test-Path -LiteralPath $newPatch -PathType Leaf)) { throw "git diff failed ($rc)" }

    $head = @(Get-Content -LiteralPath $newPatch | Select-Object -First 4)
    $head | ForEach-Object { Write-Host ("  " + $_) }
    if (($head -join ' ') -match 'Arshia|C:') { throw 'new patch still contains absolute paths' }

    # GATE: must apply to a fresh pristine copy, strict first, CRLF-tolerant fallback
    Push-Location (Join-Path $work 'verify')
    try {
        $ErrorActionPreference = 'Continue'
        git init -q 2>&1 | Out-Null
        git apply --check --whitespace=error-all "$newPatch" 2>&1 | ForEach-Object { Write-Host ("  strict: " + $_) }
        $strict = $LASTEXITCODE
        $mode = 'strict'
        if ($strict -ne 0) {
            git apply --check --ignore-whitespace "$newPatch" 2>&1 | ForEach-Object { Write-Host ("  tolerant: " + $_) }
            if ($LASTEXITCODE -ne 0) { throw 'new patch does not apply even with --ignore-whitespace' }
            $mode = 'ignore-whitespace (line endings only)'
        }
        Write-Host "[PASS] applies to pristine ($mode)"
        $ErrorActionPreference = $prev
    } finally { Pop-Location; $ErrorActionPreference = $prev }
} finally { Pop-Location }

$bk = Join-Path $Project "backup\patch-$stamp"
New-Item -ItemType Directory -Force -Path $bk | Out-Null
Copy-Item -LiteralPath $PatchOut -Destination $bk -Force
Copy-Item -LiteralPath $newPatch -Destination $PatchOut -Force
Remove-Item -LiteralPath $work -Recurse -Force
Write-Host "[OK] replaced: $PatchOut"
Write-Host ("[OK] old patch backed up: " + (Join-Path $bk (Split-Path $PatchOut -Leaf)))
Write-Host ("new patch sha256: " + (Get-FileHash -LiteralPath $PatchOut -Algorithm SHA256).Hash)
