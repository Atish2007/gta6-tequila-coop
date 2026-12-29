# analyze-coop-log.ps1 -- READ-ONLY: analyze shvi.log to find why menu doesn't open
$ErrorActionPreference = 'Continue'
$log = 'C:\Arshia\GTA VI Co-oP\run\tequila-coop\coop-runtime\shvi\shvi.log'

if (-not (Test-Path -LiteralPath $log)) {
    Write-Host "[ERROR] Log not found: $log"
    exit 1
}

$lines = Get-Content -LiteralPath $log
Write-Host "=== LOG ANALYSIS ==="
Write-Host "Total lines: $($lines.Count)"
Write-Host ""

Write-Host "--- PLUGIN LIFECYCLE ---"
$plugin = @($lines | Where-Object { $_ -match 'story_probe' })
if ($plugin.Count -eq 0) {
    Write-Host "[!] Plugin never mentioned in log"
} else {
    Write-Host "Plugin lines: $($plugin.Count)"
    $plugin | Select-Object -First 10 | ForEach-Object { Write-Host "  $_" }
}
Write-Host ""

Write-Host "--- TICK ACTIVITY ---"
$ticks = @($lines | Where-Object { $_ -match 'tick|Tick' -and $_ -match 'story_probe' })
if ($ticks.Count -eq 0) {
    Write-Host "[!] Plugin never ticks — may not be running"
} else {
    Write-Host "Plugin tick lines: $($ticks.Count)"
    $ticks | Select-Object -First 5 | ForEach-Object { Write-Host "  $_" }
}
Write-Host ""

Write-Host "--- OVERLAY RENDERING ---"
$perf = @($lines | Where-Object { $_ -match 'coop perf' })
if ($perf.Count -eq 0) {
    Write-Host "[!] No perf lines found"
} else {
    Write-Host "Perf lines: $($perf.Count)"
    $perf | Select-Object -Last 5 | ForEach-Object { Write-Host "  $_" }
    
    $submitted = $perf | Where-Object { $_ -match 'submitted=(\d+)' } | 
                 ForEach-Object { [regex]::Match($_, 'submitted=(\d+)').Groups[1].Value -as [int] }
    if ($submitted -and ($submitted | Measure-Object -Sum).Sum -eq 0) {
        Write-Host "[!] Overlay submitted=0 across all frames — menu would be invisible"
    } else {
        Write-Host "[OK] Overlay is rendering frames"
    }
}
Write-Host ""

Write-Host "--- F8 / INPUT CONFLICTS ---"
$f8 = @($lines | Where-Object { $_ -match 'F8|auto.center' })
if ($f8.Count -gt 0) {
    Write-Host "F8/auto-center mentions: $($f8.Count)"
    $f8 | Select-Object -First 10 | ForEach-Object { Write-Host "  $_" }
}
Write-Host ""

Write-Host "--- PAD CONNECTION ---"
$pad = @($lines | Where-Object { $_ -match 'XInput ready|WinMM pads' })
if ($pad.Count -gt 0) {
    Write-Host "Pad status:"
    $pad | Select-Object -First 5 | ForEach-Object { Write-Host "  $_" }
}
Write-Host ""

Write-Host "=== RECOMMENDATION ==="
Write-Host "Based on the analysis:"
Write-Host "1. If overlay submitted=0: the menu is rendered but invisible"
Write-Host "2. If plugin never ticks: the plugin isn't running at all"
Write-Host "3. If F8 is consumed by Tequila: key conflict"
Write-Host "4. If no pads connected: menu may require a pad"