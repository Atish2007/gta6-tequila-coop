# repro-capture.ps1 -- copy THIS session's logs aside before the next run.
# Usage: ... -File repro-capture.ps1 -Label R0   (then R1, R2)
param([Parameter(Mandatory=$true)][ValidatePattern('^R[0-2]$')][string]$Label)
$ErrorActionPreference = 'Stop'
$Project = 'C:\Arshia\GTA VI Co-oP'
$Run     = Join-Path $Project 'run\tequila-coop'
$dst     = Join-Path $Project "reports\repro-$Label"
if (Test-Path -LiteralPath $dst) { throw "$dst already exists - use the next label, do not overwrite evidence" }
New-Item -ItemType Directory -Force -Path $dst | Out-Null
foreach ($pair in @(
    @('coop-runtime\shvi\shvi.log', 'shvi.log'),
    @('data\7952987A\crashes.log', 'crashes.log'))) {
    $src = Join-Path $Run $pair[0]
    if (Test-Path -LiteralPath $src -PathType Leaf) {
        Copy-Item -LiteralPath $src -Destination (Join-Path $dst $pair[1]) -Force
    }
}
$pd = Get-ChildItem -LiteralPath (Join-Path $Project 'reports') -Directory -Filter 'probe-*' |
    Sort-Object LastWriteTime -Descending | Select-Object -First 1
if ($pd) {
    foreach ($n in @('host.err.log','host.out.log','summary.json')) {
        $p = Join-Path $pd.FullName $n
        if (Test-Path -LiteralPath $p -PathType Leaf) { Copy-Item -LiteralPath $p -Destination $dst -Force }
    }
}
$cl = Join-Path $dst 'crashes.log'
$n = if (Test-Path -LiteralPath $cl) { @(Select-String -LiteralPath $cl -Pattern 'unhandled exception').Count } else { 0 }
Write-Host "[OK] $Label captured -> $dst  (total recorded crashes so far: $n)"