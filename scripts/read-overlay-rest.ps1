# read-overlay-rest.ps1 -- READ-ONLY. Dumps the truncated decision-making parts:
# overlay_d3d12.cpp lines 494..end (Install, OnPresent, creation detours),
# overlay_d3d12.h (contract), and the core's own CMakeLists (build recipe).
$ErrorActionPreference = 'Continue'
$Core = 'C:\Arshia\GTA VI Co-oP\upstream\source\scripthook-vi'

Write-Host '=== A) overlay_d3d12.cpp : lines 494 to end ==='
$ov = Join-Path $Core 'src\core\overlay_d3d12.cpp'
$lines = @(Get-Content -LiteralPath $ov -ErrorAction SilentlyContinue)
for ($i = 493; $i -lt $lines.Count; $i++) { Write-Host ('{0,4}: {1}' -f ($i + 1), $lines[$i]) }

Write-Host ''
Write-Host '=== B) overlay_d3d12.h (full) ==='
$h = Join-Path $Core 'src\core\overlay_d3d12.h'
$n = 0
Get-Content -LiteralPath $h -ErrorAction SilentlyContinue | ForEach-Object { $n++; Write-Host ('{0,4}: {1}' -f $n, $_) }

Write-Host ''
Write-Host '=== C) core CMakeLists.txt (full, cap 260) ==='
$c = Join-Path $Core 'CMakeLists.txt'
$n = 0
Get-Content -LiteralPath $c -ErrorAction SilentlyContinue | ForEach-Object {
    $n++; if ($n -le 260) { Write-Host ('{0,4}: {1}' -f $n, $_) }
}

Write-Host ''
Write-Host '=== D) cmake gates present? ==='
foreach ($p in @('sdk\include\shvi\shvi.h', 'samples\trainer\trainer.hpp')) {
    $full = Join-Path $Core $p
    if (Test-Path -LiteralPath $full -PathType Leaf) { Write-Host "[PASS] $p" } else { Write-Host "[MISS] $p" }
}
Write-Host ''
Write-Host 'Done. Nothing written or launched.'