# plan-run-folder.ps1 -- READ-ONLY. Measures the working Tequila install and
# finds where the game path is configured, so we can plan a separate run folder.
# Writes nothing. Does not launch anything.
$ErrorActionPreference = 'Continue'
$Install = 'C:\Users\PC1\AppData\Local\tequila-n'

function GB([double]$b) { [math]::Round($b / 1GB, 2) }

Write-Host '=== install folder sizes (GB) ==='
$total = 0
Get-ChildItem -LiteralPath $Install -Directory -Force -ErrorAction SilentlyContinue | ForEach-Object {
    $sum = (Get-ChildItem -LiteralPath $_.FullName -Recurse -File -Force -ErrorAction SilentlyContinue |
            Measure-Object -Property Length -Sum).Sum
    if (-not $sum) { $sum = 0 }
    $total += $sum
    Write-Host ("{0,-22} {1,8}" -f $_.Name, (GB $sum))
}
$rootSum = (Get-ChildItem -LiteralPath $Install -File -Force -ErrorAction SilentlyContinue |
            Measure-Object -Property Length -Sum).Sum
if (-not $rootSum) { $rootSum = 0 }
$total += $rootSum
Write-Host ("{0,-22} {1,8}" -f '(root files)', (GB $rootSum))
Write-Host ("{0,-22} {1,8}" -f 'TOTAL', (GB $total))

Write-Host ''
Write-Host '=== free space ==='
$d = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='C:'"
Write-Host ("C: free {0} GB" -f (GB $d.FreeSpace))

Write-Host ''
Write-Host '=== root files ==='
Get-ChildItem -LiteralPath $Install -File -Force -ErrorAction SilentlyContinue |
    Select-Object Name, Length | Format-Table -AutoSize | Out-String -Width 120 | Write-Host

Write-Host '=== data folder ==='
$dataDir = Join-Path $Install 'data'
if (Test-Path -LiteralPath $dataDir -PathType Container) {
    Get-ChildItem -LiteralPath $dataDir -Recurse -Depth 2 -Force -ErrorAction SilentlyContinue |
        Select-Object Mode, Length, FullName | Format-Table -AutoSize | Out-String -Width 200 | Write-Host
} else { Write-Host '(no data folder)' }

Write-Host '=== config files that mention the game path ==='
$cands = Get-ChildItem -LiteralPath $Install -Recurse -Depth 2 -File -Force -ErrorAction SilentlyContinue |
    Where-Object { $_.Extension -in @('.json','.ini','.txt','.cfg') -and
                   $_.FullName -notmatch '\\cache\\' -and $_.Length -lt 2MB }
foreach ($f in $cands) {
    $t = Get-Content -LiteralPath $f.FullName -Raw -ErrorAction SilentlyContinue
    if ($t -and ($t -match 'scarlett' -or $t -match 'GTA VI' -or $t -match 'Games')) {
        Write-Host ('--- ' + $f.FullName.Substring($Install.Length))
        ($t -split "`r?`n") |
            Where-Object { $_ -match 'scarlett|GTA VI|Games|GamePath|game_path|TitlePath|GameDir' } |
            Select-Object -First 6 | ForEach-Object { Write-Host ('    ' + $_.Trim()) }
    }
}
Write-Host ''
Write-Host 'Done. Nothing was written or launched.'