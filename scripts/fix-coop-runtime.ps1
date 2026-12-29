# fix-coop-runtime.ps1 -- rebuild coop-runtime\shvi with REAL directories.
# Fixes: previous copy created FILES named 'natives' and 'plugins' because the
# destination folders did not exist and Test-Path does not check the item type.
# Verifies every file by SHA256 against its source. Writes only inside coop-runtime.
$ErrorActionPreference = 'Stop'
$Project = 'C:\Arshia\GTA VI Co-oP'
$HostDir = Join-Path $Project 'work\tequila-coop\target\release'
$Shvi    = Join-Path $HostDir 'coop-runtime\shvi'
$Src     = Join-Path $env:TEMP '4PlayersCoop\runtime\shvi'

$map = @(
    @{ rel = 'shvi_core.dll';           src = 'shvi_core.dll' },
    @{ rel = 'coop.ini';                src = 'coop.ini' },
    @{ rel = 'natives\1794606036.json'; src = 'natives\1794606036.json' },
    @{ rel = 'plugins\story_probe.asi'; src = 'plugins\story_probe.asi' }
)

$pass = 0; $fail = 0
function Ensure-Dir([string]$p) {
    if (Test-Path -LiteralPath $p -PathType Leaf) {
        Write-Host "[fix ] removing bogus FILE at a directory path: $p"
        Remove-Item -LiteralPath $p -Force
    }
    if (-not (Test-Path -LiteralPath $p -PathType Container)) {
        New-Item -ItemType Directory -Force -Path $p | Out-Null
    }
}

if (-not (Test-Path -LiteralPath $Src -PathType Container)) {
    throw "source not found: $Src  (re-extract the release zip first)"
}
Ensure-Dir $Shvi

foreach ($e in $map) {
    $from = Join-Path $Src  $e.src
    $to   = Join-Path $Shvi $e.rel
    if (-not (Test-Path -LiteralPath $from -PathType Leaf)) {
        Write-Host "[FAIL] source missing: $from"; $fail++; continue
    }
    Ensure-Dir (Split-Path $to)
    if (Test-Path -LiteralPath $to -PathType Container) {
        Write-Host "[fix ] removing directory where a file belongs: $to"
        Remove-Item -LiteralPath $to -Recurse -Force
    }
    Copy-Item -LiteralPath $from -Destination $to -Force
    $h1 = (Get-FileHash -LiteralPath $from -Algorithm SHA256).Hash
    $h2 = (Get-FileHash -LiteralPath $to   -Algorithm SHA256).Hash
    if ($h1 -eq $h2) {
        Write-Host ("[PASS] {0,-28} {1,9} bytes  {2}" -f $e.rel, (Get-Item -LiteralPath $to).Length, $h2)
        $pass++
    } else {
        Write-Host "[FAIL] hash mismatch: $($e.rel)"; $fail++
    }
}

Write-Host ''
Write-Host '==== FINAL TREE (d----- = folder, -a---- = file) ===='
Get-ChildItem -LiteralPath $Shvi -Recurse | Select-Object Mode, Length, FullName | Format-Table -AutoSize | Out-String -Width 200 | Write-Host
Write-Host "PASS=$pass  FAIL=$fail"
if ($fail -eq 0) { Write-Host 'RESULT: RUNTIME LAYOUT OK' } else { Write-Host 'RESULT: FIX NEEDED - send this output' }