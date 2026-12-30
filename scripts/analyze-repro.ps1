# analyze-repro.ps1 -- READ-ONLY. Compare the three captured repro sessions.
# R1 = crash on P1 death/respawn; R2 = healthy respawns. Find the difference.
$ErrorActionPreference = 'Continue'
$Project = 'C:\Arshia\GTA VI Co-oP'
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$rep = Join-Path $Project "reports\repro-analysis-$stamp.txt"
$buf = New-Object System.Collections.Generic.List[string]
function Emit([string]$m) { $buf.Add($m); Write-Host $m }

foreach ($label in @('R0','R1','R2')) {
    $d = Join-Path $Project "reports\repro-$label"
    Emit ''
    Emit ('================ ' + $label + ' ================')
    if (-not (Test-Path -LiteralPath $d -PathType Container)) { Emit '  (missing capture)'; continue }

    $cl = Join-Path $d 'crashes.log'
    if (Test-Path -LiteralPath $cl -PathType Leaf) {
        $blocks = @(Select-String -LiteralPath $cl -Pattern 'unhandled exception')
        Emit ("  crashes recorded: " + $blocks.Count)
        if ($blocks.Count -gt 0) {
            $lines = @(Get-Content -LiteralPath $cl)
            $start = $blocks[-1].LineNumber - 1
            Emit '  --- last crash block ---'
            $lines[$start..([Math]::Min($start+6, $lines.Count-1))] | ForEach-Object { Emit ('    ' + $_) }
        }
    } else { Emit '  crashes.log: none' }

    $core = Join-Path $d 'shvi.log'
    if (Test-Path -LiteralPath $core -PathType Leaf) {
        $l = @(Get-Content -LiteralPath $core)
        Emit ("  core log lines: " + $l.Count)
        Emit '  --- lifecycle lines (death/respawn/clone/camera), last 30 ---'
        $k = @($l | Where-Object { $_ -match 'death|died|respawn|revive|health|clone|P2 |P3 |camera|teleport|bring|READY|removed|destroyed' })
        if ($k.Count -eq 0) { Emit '    (none)' } else { $k | Select-Object -Last 30 | ForEach-Object { Emit ('    ' + $_) } }
        Emit '  --- last 15 lines before session end ---'
        $l | Select-Object -Last 15 | ForEach-Object { Emit ('    ' + $_) }
    } else { Emit '  shvi.log: none' }

    $he = Join-Path $d 'host.err.log'
    if (Test-Path -LiteralPath $he -PathType Leaf) {
        $l = @(Get-Content -LiteralPath $he)
        $k = @($l | Where-Object { $_ -match 'first-chance|unhandled|exception|panic' })
        Emit '  --- host exception lines ---'
        if ($k.Count -eq 0) { Emit '    (none)' } else { $k | Select-Object -First 8 | ForEach-Object { Emit ('    ' + $_) } }
    }
}
Set-Content -LiteralPath $rep -Value $buf -Encoding UTF8
Write-Host ''
Write-Host "REPORT: $rep"