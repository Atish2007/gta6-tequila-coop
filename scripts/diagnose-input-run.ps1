# diagnose-input-run.ps1 -- READ-ONLY. Which binary ran? Did the build succeed?
# Where did the crash happen? No writes except one report file.
$ErrorActionPreference = 'Continue'
$Project = 'C:\Arshia\GTA VI Co-oP'
$Run  = Join-Path $Project 'run\tequila-coop'
$Work = Join-Path $Project 'work\tequila-coop'
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$rep = Join-Path $Project "reports\input-diag-$stamp.txt"
$buf = New-Object System.Collections.Generic.List[string]
function Emit([string]$m) { $buf.Add($m); Write-Host $m }

Emit '=== 1) which host binary is deployed ==='
$dep = Join-Path $Run 'tequila-coop.exe'
Emit ("deployed : " + (Get-FileHash -LiteralPath $dep -Algorithm SHA256).Hash + "  " + (Get-Item -LiteralPath $dep).LastWriteTime)
$built = Join-Path $Work 'target\release\tequila.exe'
if (Test-Path -LiteralPath $built -PathType Leaf) {
    Emit ("built    : " + (Get-FileHash -LiteralPath $built -Algorithm SHA256).Hash + "  " + (Get-Item -LiteralPath $built).LastWriteTime)
} else { Emit 'built    : (missing)' }
Select-String -LiteralPath (Join-Path $Project 'scripts\Play-Coop-Probe.ps1') -Pattern "tequila-coop\.exe'\s*=" |
    ForEach-Object { Emit ("probe expects: " + $_.Line.Trim()) }

Emit ''
Emit '=== 2) did the input build run / succeed ==='
foreach ($f in @('build-m1c.log','test-m1c.log')) {
    $p = Join-Path $Project $f
    if (Test-Path -LiteralPath $p -PathType Leaf) {
        $l = @(Get-Content -LiteralPath $p -ErrorAction SilentlyContinue)
        Emit ("--- $f ($($l.Count) lines) tail ---")
        $l | Select-Object -Last 20 | ForEach-Object { Emit ("  " + $_) }
    } else { Emit "$f : NOT FOUND (build script likely never ran)" }
}
$patch = Join-Path $Project 'patches\tequila-0.8.2-coop.patch'
if (Test-Path -LiteralPath $patch) { Emit ("patch bytes: " + (Get-Item -LiteralPath $patch).Length) }
git -C $Work status --short | ForEach-Object { Emit ("  " + $_) }

Emit ''
Emit '=== 3) host log: bridge lines + crash tail ==='
$pd = Get-ChildItem -LiteralPath (Join-Path $Project 'reports') -Directory -Filter 'probe-*' -ErrorAction SilentlyContinue |
    Sort-Object LastWriteTime -Descending | Select-Object -First 1
if ($pd) {
    foreach ($n in @('host.err.log','host.out.log')) {
        $p = Join-Path $pd.FullName $n
        if (Test-Path -LiteralPath $p -PathType Leaf) {
            $l = @(Get-Content -LiteralPath $p -ErrorAction SilentlyContinue)
            Emit ("--- $n ($($l.Count) lines) ---")
            $k = @($l | Where-Object { $_ -match 'COOP input|COOP slots|shared page|coop_input|panic|panicked' })
            if ($k.Count -gt 0) { $k | Select-Object -First 25 | ForEach-Object { Emit ("  " + $_) } }
            else { Emit '  (no COOP/panic lines)' }
            Emit '  last 15:'
            $l | Select-Object -Last 15 | ForEach-Object { Emit ("  " + $_) }
        }
    }
}
$cl = Join-Path $Run 'data\7952987A\crashes.log'
if (Test-Path -LiteralPath $cl -PathType Leaf) {
    Emit ("crashes.log bytes: " + (Get-Item -LiteralPath $cl).Length)
    Get-Content -LiteralPath $cl -ErrorAction SilentlyContinue | Select-Object -Last 20 | ForEach-Object { Emit ("  " + $_) }
}

Emit ''
Emit '=== 4) Windows Error Reporting: faulting module ==='
try {
    Get-WinEvent -FilterHashtable @{LogName='Application'; Id=1000; StartTime=(Get-Date).AddHours(-4)} -MaxEvents 3 -ErrorAction Stop |
        ForEach-Object {
            Emit ("--- " + $_.TimeCreated + " ---")
            ($_.Message -split "`n") | Select-Object -First 14 | ForEach-Object { Emit ("  " + $_.Trim()) }
        }
} catch { Emit ("  WER read failed: " + $_.Exception.Message) }

Set-Content -LiteralPath $rep -Value $buf -Encoding UTF8
Write-Host ''
Write-Host "REPORT: $rep"