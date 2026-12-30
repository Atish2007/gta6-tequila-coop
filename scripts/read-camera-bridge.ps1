# read-camera-bridge.ps1 -- READ-ONLY. Dump the co-op camera bridge source:
# the heading override, publish path and guards, so the fix targets real bytes.
$ErrorActionPreference = 'Continue'
$Probe = 'C:\Arshia\GTA VI Co-oP\upstream\4PlayersCoop\probe'
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$rep = "C:\Arshia\GTA VI Co-oP\reports\camera-bridge-$stamp.txt"
$buf = New-Object System.Collections.Generic.List[string]
function Emit([string]$m) { $buf.Add($m); Write-Host $m }
function Dump([string]$name, [int]$cap) {
    $p = Join-Path $Probe $name
    if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { Emit "  (missing: $name)"; return }
    $l = @(Get-Content -LiteralPath $p -ErrorAction SilentlyContinue)
    Emit ("--- $name ($($l.Count) lines) ---")
    $n = 0
    foreach ($x in $l) { $n++; if ($n -le $cap) { Emit ('{0,4}: {1}' -f $n, $x) } }
    if ($l.Count -gt $cap) { Emit ("  ... [$($l.Count - $cap) more truncated]" ) }
}
Dump 'coop_camera_bridge.inl' 700
Emit ''
Dump 'coop_camera_view.h' 150
Set-Content -LiteralPath $rep -Value $buf -Encoding UTF8
Write-Host ''
Write-Host "REPORT: $rep"