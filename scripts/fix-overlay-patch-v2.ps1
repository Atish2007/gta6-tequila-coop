# fix-overlay-patch-v2.ps1 -- regenerate the vtable overlay patch with STANDARD
# portable paths: a/src/core/... b/src/core/... (single a/ b/ prefix, -p1 applies).
# v1 bug: temp dirs were named a/ and b/, so git diff --no-index added ITS OWN
# a/ b/ prefixes on top -> a/a/src/... which -p1 cannot resolve. v2 names the
# dirs old/ and new/, rewrites the four header lines, writes LF without BOM.
# Gates BEFORE replacing anything:
#   1) strict apply-check on a fresh pristine copy (CRLF-tolerant fallback)
#   2) real apply must reproduce the patched file byte-for-byte
$ErrorActionPreference = 'Stop'
$Project  = 'C:\Arshia\GTA VI Co-oP'
$Pristine = Join-Path $Project 'upstream\source\scripthook-vi\src\core\overlay_d3d12.cpp'
$Patched  = Join-Path $Project 'work\core-src\scripthook-vi\src\core\overlay_d3d12.cpp'
$Rel      = 'src/core/overlay_d3d12.cpp'
$PatchOut = Join-Path $Project 'patches\shvi-overlay-vtable-20261229-131709.patch'
$stamp    = Get-Date -Format 'yyyyMMdd-HHmmss'
$work     = Join-Path $env:TEMP "coop-patchfix2-$stamp"

foreach ($p in @($Pristine, $Patched, $PatchOut)) {
    if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { throw "missing: $p" }
}
if ((Get-FileHash -LiteralPath $Pristine).Hash -eq (Get-FileHash -LiteralPath $Patched).Hash) {
    throw 'pristine and patched files are identical - nothing to diff'
}

New-Item -ItemType Directory -Force -Path (Join-Path $work 'old\src\core') | Out-Null
New-Item -ItemType Directory -Force -Path (Join-Path $work 'new\src\core') | Out-Null
New-Item -ItemType Directory -Force -Path (Join-Path $work 'verify\src\core') | Out-Null
Copy-Item -LiteralPath $Pristine -Destination (Join-Path $work "old\$Rel") -Force
Copy-Item -LiteralPath $Patched  -Destination (Join-Path $work "new\$Rel") -Force
Copy-Item -LiteralPath $Pristine -Destination (Join-Path $work "verify\$Rel") -Force

$rawPatch = Join-Path $work 'raw.patch'
$newPatch = Join-Path $work 'overlay.patch'
Push-Location $work
try {
    $prev = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    git diff --no-index --output="$rawPatch" -- "old/$Rel" "new/$Rel"
    $rc = $LASTEXITCODE
    $ErrorActionPreference = $prev
    if ($rc -gt 1 -or -not (Test-Path -LiteralPath $rawPatch -PathType Leaf)) { throw "git diff failed ($rc)" }

    # Rewrite ONLY the four header lines: a/old/ -> a/ , b/new/ -> b/
    $lines = @(Get-Content -LiteralPath $rawPatch)
    for ($i = 0; $i -lt [Math]::Min(4, $lines.Count); $i++) {
        $lines[$i] = $lines[$i].Replace('a/old/', 'a/').Replace('b/new/', 'b/')
    }
    # LF endings, no BOM: the format git apply expects on every platform
    [IO.File]::WriteAllText($newPatch, (($lines -join "`n") + "`n"), (New-Object Text.UTF8Encoding($false)))
    $head = @($lines | Select-Object -First 4)
    $head | ForEach-Object { Write-Host ("  " + $_) }
    if (($head -join ' ') -match 'a/old/|b/new/|Arshia|C:') { throw 'headers still not portable' }
    if ($head[0] -notmatch [regex]::Escape("a/$Rel")) { throw "unexpected header: $($head[0])" }

    # GATE: apply-check on a fresh pristine copy (-p1 default), strict then CRLF-tolerant
    Push-Location (Join-Path $work 'verify')
    try {
        $ErrorActionPreference = 'Continue'
        git init -q 2>&1 | Out-Null
        git apply --check --whitespace=error-all "$newPatch" 2>&1 | ForEach-Object { Write-Host ("  strict: " + $_) }
        $tolerant = ($LASTEXITCODE -ne 0)
        if ($tolerant) {
            git apply --check --ignore-whitespace "$newPatch" 2>&1 | ForEach-Object { Write-Host ("  tolerant: " + $_) }
            if ($LASTEXITCODE -ne 0) { throw 'patch does not apply even tolerant - NOT replacing' }
        }
        if ($tolerant) { git apply --ignore-whitespace "$newPatch" } else { git apply "$newPatch" }
        if ($LASTEXITCODE -ne 0) { throw 'real apply failed on the verify copy' }
        $applied = Join-Path (Get-Location).Path $Rel
        if ((Get-FileHash -LiteralPath $applied).Hash -ne (Get-FileHash -LiteralPath $Patched).Hash) {
            throw 'applied result differs from the patched source - NOT replacing'
        }
        Write-Host "[PASS] applies to pristine and reproduces the patched file exactly"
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
