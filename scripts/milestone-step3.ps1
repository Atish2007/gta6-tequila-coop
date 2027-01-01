$ErrorActionPreference = 'Stop'
$Project = 'C:\Arshia\GTA VI Co-oP'
$Run = Join-Path $Project 'run\tequila-coop'
$Shvi = Join-Path $Run 'coop-runtime\shvi'
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$asi = Join-Path $Shvi 'plugins\gta6_coop.asi'
$h = (Get-FileHash -LiteralPath $asi -Algorithm SHA256).Hash
if ($h -ne 'BAF11D5DCEB8CBA131B7CD3EE2163B3A804E0C09DBE0503D546D6AAF86A9AD9C') { throw "asi hash changed: $h" }
$stage = Join-Path $env:TEMP "coop-m3b-$stamp"
New-Item -ItemType Directory -Force -Path $stage | Out-Null
Copy-Item -LiteralPath $asi -Destination $stage -Force
Copy-Item -LiteralPath (Join-Path $Run 'tequila-coop.exe') -Destination $stage -Force
Copy-Item -LiteralPath (Join-Path $Shvi 'shvi_core.dll') -Destination $stage -Force
$zip = Join-Path $Project "coop-step3-binaries-$stamp.zip"
Compress-Archive -Path (Join-Path $stage '*') -DestinationPath $zip -Force
Remove-Item -LiteralPath $stage -Recurse -Force
Write-Host ('[OK] ' + $zip)
Write-Host ('ZIP SHA256: ' + (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash)