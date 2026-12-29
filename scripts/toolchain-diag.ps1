# toolchain-diag.ps1 -- READ-ONLY: report installed MSVC toolsets, SDKs, MASM
$vsRoot = 'C:\Program Files (x86)\Microsoft Visual Studio'
Write-Host '=== Visual Studio installs ==='
Get-ChildItem $vsRoot -Directory -ErrorAction SilentlyContinue | ForEach-Object { Write-Host $_.FullName }

Write-Host ''
Write-Host '=== MSVC toolset versions (14.3x=v143/VS2022, 14.4x=v144) ==='
Get-ChildItem "$vsRoot\*\*\VC\Tools\MSVC" -Directory -ErrorAction SilentlyContinue | ForEach-Object {
    Get-ChildItem $_.FullName -Directory -ErrorAction SilentlyContinue | ForEach-Object { Write-Host $_.Name }
}

Write-Host ''
Write-Host '=== Windows 10/11 SDK versions ==='
Get-ChildItem 'C:\Program Files (x86)\Windows Kits\10\Include' -Directory -ErrorAction SilentlyContinue | ForEach-Object { Write-Host $_.Name }

Write-Host ''
Write-Host '=== MASM (ml64.exe) ==='
$ml = Get-ChildItem "$vsRoot\*\*\VC\Tools\MSVC\*\bin\Hostx64\x64\ml64.exe" -ErrorAction SilentlyContinue
if ($ml) { $ml | ForEach-Object { Write-Host $_.FullName } } else { Write-Host 'NOT FOUND' }

Write-Host ''
Write-Host '=== CMake / clang / dxc (on PATH) ==='
(cmake --version 2>$null) | Select-Object -First 1
(clang --version 2>$null) | Select-Object -First 1
(dxc --version 2>$null)