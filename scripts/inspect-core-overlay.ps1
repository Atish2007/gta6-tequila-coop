# inspect-core-overlay.ps1 -- READ-ONLY. Locates the core's DXGI overlay hook code
# and the build recipe so we can write the vtable-hook patch. No writes, no launch.
$ErrorActionPreference = 'Continue'
$Core  = 'C:\Arshia\GTA VI Co-oP\upstream\source\scripthook-vi'
$Probe = 'C:\Arshia\GTA VI Co-oP\upstream\4PlayersCoop\probe'
$files = @()

function Show-File([string]$p, [int]$cap) {
    if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { Write-Host "  (missing: $p)"; return }
    $lines = @(Get-Content -LiteralPath $p -ErrorAction SilentlyContinue)
    Write-Host ("--- {0}  ({1} lines) ---" -f $p, $lines.Count)
    $n = 0
    foreach ($l in $lines) { $n++; if ($n -le $cap) { Write-Host ("{0,4}: {1}" -f $n, $l) } }
    if ($lines.Count -gt $cap) { Write-Host ("  ... [{0} more lines truncated]" -f ($lines.Count - $cap)) }
}

Write-Host '=== 1) scripthook-vi layout ==='
if (Test-Path -LiteralPath $Core -PathType Container) {
    Get-ChildItem -LiteralPath $Core -Force | ForEach-Object { Write-Host ('  ' + $_.Mode + '  ' + $_.Name) }
    $files = @(Get-ChildItem -LiteralPath $Core -Recurse -File -ErrorAction SilentlyContinue |
               Where-Object { $_.Extension -in '.cpp','.h','.hpp','.inl','.c' })
    Write-Host ("  C/C++ files: " + $files.Count)
} else { Write-Host "  (not found: $Core)" }

Write-Host ''
Write-Host '=== 2) where the DXGI hooks are installed ==='
$hits = @($files | Select-String -Pattern 'DXGI hooks in|overlay: installed|CreateSwapChainForHwnd|MH_CreateHook|Present1|ResizeBuffers' -ErrorAction SilentlyContinue)
$hits | Select-Object -First 60 | ForEach-Object {
    Write-Host ("{0}:{1}: {2}" -f $_.Path.Substring($Core.Length), $_.LineNumber, $_.Line.Trim())
}

Write-Host ''
Write-Host '=== 3) the overlay implementation file(s) ==='
$overlayFiles = @($hits | Where-Object { $_.Line -match 'DXGI hooks in|overlay: installed' } |
                  Select-Object -ExpandProperty Path -Unique)
if ($overlayFiles.Count -eq 0) {
    Write-Host '  (no file prints the overlay log lines - searching by name)'
    $overlayFiles = @($files | Where-Object { $_.Name -match 'overlay|dxgi|present|render' } |
                      Select-Object -ExpandProperty FullName)
}
foreach ($f in $overlayFiles) { Show-File $f 500 }

Write-Host ''
Write-Host '=== 4) build recipe: probe/CMakeLists.txt ==='
Show-File (Join-Path $Probe 'CMakeLists.txt') 200
Write-Host ''
Write-Host '=== 5) build recipe: probe/coop_camera_core.cmake ==='
Show-File (Join-Path $Probe 'coop_camera_core.cmake') 160
Write-Host ''
Write-Host '=== 6) core own CMakeLists (if any) ==='
Show-File (Join-Path $Core 'CMakeLists.txt') 120
Write-Host ''
Write-Host 'Done. Nothing written or launched.'