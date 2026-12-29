# find-core-source.ps1 -- READ-ONLY. Locates the co-op CORE source (separate from
# the plugin) and prints the host's present hook. Writes one report file at the
# end only (avoids the per-line file-lock error seen earlier). No launch.
$ErrorActionPreference = 'Continue'
$Project = 'C:\Arshia\GTA VI Co-oP'
$Repo    = Join-Path $Project 'upstream\4PlayersCoop'
$Rel     = Join-Path $env:TEMP '4PlayersCoop'
$Shown   = Join-Path $Project 'upstream\tequila\crates\larp-gpu\src\shown.rs'
$stamp   = Get-Date -Format 'yyyyMMdd-HHmmss'
$RepDir  = Join-Path $Project 'reports'
if (-not (Test-Path -LiteralPath $RepDir -PathType Container)) {
    New-Item -ItemType Directory -Force -Path $RepDir | Out-Null
}
$report = Join-Path $RepDir "core-source-$stamp.txt"
$buf = New-Object System.Collections.Generic.List[string]
function Emit([string]$m) { $script:buf.Add($m); Write-Host $m }

Emit "=== 1) clone layout ==="
if (Test-Path -LiteralPath $Repo -PathType Container) {
    Get-ChildItem -LiteralPath $Repo -Force | ForEach-Object { Emit ("  " + $_.Mode + "  " + $_.Name) }
    $p = Join-Path $Repo 'probe'
    if (Test-Path -LiteralPath $p -PathType Container) {
        Emit "  -- probe contents --"
        Get-ChildItem -LiteralPath $p -Force | ForEach-Object { Emit ("    " + $_.Mode + "  " + $_.Name) }
    }
} else { Emit "  (clone not found: $Repo)" }

Emit ""
Emit "=== 2) PROVENANCE.json (from the release) ==="
$pj = Join-Path $Rel 'PROVENANCE.json'
if (Test-Path -LiteralPath $pj -PathType Leaf) {
    Get-Content -LiteralPath $pj | ForEach-Object { Emit ("  " + $_) }
} else { Emit "  (not found: $pj)" }

Emit ""
Emit "=== 3) BUILD.md - source origin lines ==="
$bm = Join-Path $Rel 'BUILD.md'
if (Test-Path -LiteralPath $bm -PathType Leaf) {
    Get-Content -LiteralPath $bm |
        Where-Object { $_ -match 'git|http|zip|ource|core|shvi|clone|commit' } |
        Select-Object -First 45 | ForEach-Object { Emit ("  " + $_) }
} else { Emit "  (not found: $bm)" }

Emit ""
Emit "=== 4) host present hook: shown.rs ==="
if (Test-Path -LiteralPath $Shown -PathType Leaf) {
    $n = 0
    Get-Content -LiteralPath $Shown | ForEach-Object { $n++; Emit ("{0,4}: {1}" -f $n, $_) }
} else { Emit "  (not found: $Shown)" }

Set-Content -LiteralPath $report -Value $buf -Encoding UTF8
Write-Host ""
Write-Host "REPORT: $report"